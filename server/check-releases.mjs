import { readFileSync, readdirSync } from 'node:fs'
import { createHash, verify } from 'node:crypto'
import { join } from 'node:path'
import assert from 'node:assert/strict'
const dir = process.argv[2]
const publicKey = readFileSync(
  new URL('../Nova-Auto-Firmware/main/update-public.pem', import.meta.url),
)
const boards = readdirSync(dir, { withFileTypes: true })
assert(boards.length > 0)
for (const entry of boards) {
  const board = entry.name,
    root = join(dir, board)
  assert(
    entry.isDirectory() &&
      /^(?:ESP32-S3-DevKitC-1-N16R8|ESP32-WROOM-32E-N(?:16|8|4))$/.test(board),
  )
  const files = readdirSync(root, { withFileTypes: true })
  assert(files.length === 2 && files.every((x) => x.isFile()))
  const m = JSON.parse(readFileSync(join(root, 'manifest.json')))
  assert.equal(board, m.board)
  assert(/^\d+\.\d+\.\d+$/.test(m.version))
  const bin = readFileSync(join(root, m.version + '.bin'))
  assert.equal(bin[0], 0xe9)
  assert.equal(bin.readUInt16LE(12), board.includes('ESP32-S3') ? 9 : 0)
  assert.equal(m.size, bin.length)
  assert.equal(createHash('sha256').update(bin).digest('hex'), m.sha256)
  const signed = [board, m.version, m.size, m.sha256, ''].join('\n')
  assert(
    verify(
      'sha256',
      Buffer.from(signed),
      publicKey,
      Buffer.from(m.signature, 'base64'),
    ),
  )
  console.log('Verified', board, m.version)
}
