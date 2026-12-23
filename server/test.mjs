import test from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { once } from 'node:events'
import https from 'node:https'
import mqtt from 'mqtt'

test(
  'First owner, real TLS, scoped MQTT, storage, route, acknowledgments and isolation',
  { timeout: 30000 },
  async (t) => {
    const temp = mkdtempSync(join(tmpdir(), 'nova-api-'))
    const crt = join(temp, 'local.pem'),
      key = join(temp, 'local.key')
    const ssl =
      process.platform === 'win32'
        ? 'C:/Program Files/Git/usr/bin/openssl.exe'
        : 'openssl'
    execFileSync(
      ssl,
      [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-keyout',
        key,
        '-out',
        crt,
        '-days',
        '1',
        '-nodes',
        '-subj',
        '/CN=localhost',
        '-addext',
        'subjectAltName=IP:127.0.0.1,DNS:localhost',
      ],
      { stdio: 'pipe' },
    )
    const env = {
      ...process.env,
      NOVA_DATA: temp,
      PORT: '0',
      MQTT_PORT: '0',
      TLS_CERT: crt,
      TLS_KEY: key,
      APNS_KEY_FILE: '',
      BIND: '127.0.0.1',
    }
    const server = spawn(process.execPath, ['api.mjs'], {
      env,
      stdio: ['ignore', 'pipe', 'inherit'],
    })
    let c
    t.after(async () => {
      c?.end(true)
      if (server.exitCode === null) {
        server.kill()
        await once(server, 'exit')
      }
      rmSync(temp, { recursive: true, force: true })
    })
    const line = await Promise.race([
      once(server.stdout, 'data'),
      once(server, 'exit').then(() => {
        throw Error('closed')
      }),
    ])
    const [, port, mq] = line[0].toString().trim().split(' ')
    const ca = readFileSync(crt),
      id = 'nova-0123456789ab',
      root = '/v1/devices/' + id + '/',
      prefix = 'nova/v1/devices/' + id + '/'
    const call = (path, token, body, status = 200) =>
      new Promise((res, rej) => {
        const r = https.request(
          {
            hostname: '127.0.0.1',
            port,
            ca,
            path,
            method: body ? 'POST' : 'GET',
            headers: token ? { authorization: 'Bearer ' + token } : {},
          },
          (reply) => {
            let text = ''
            reply.on('data', (d) => (text += d))
            reply.on('end', () => {
              try {
                assert.equal(reply.statusCode, status, path)
                res(JSON.parse(text))
              } catch (e) {
                rej(e)
              }
            })
          },
        )
        r.on('error', rej)
        r.end(body ? JSON.stringify(body) : undefined)
      })
    const code = execFileSync(process.execPath, ['admin.mjs', 'invite', id], {
      env,
    })
      .toString()
      .trim()
    await call('/v1/claim', null, { code, id: 'nova-123456789abc' }, 403)
    const { owner, device } = await call('/v1/claim', null, { code, id }, 201)
    await call('/v1/claim', null, { code, id }, 403)
    await call(root + 'sync', device, null, 401)
    const reg = {
      schemaVersion: 1,
      hardwareVersion: 'ESP32-S3-DevKitC-1-N16R8',
      firmwareVersion: '0.2.0',
    }
    await call(root + 'register', owner, reg, 401)
    await call(root + 'register', device, reg)
    await call(
      root + 'register',
      device,
      { ...reg, hardwareVersion: 'ESP32-WROOM-32E-N16' },
      400,
    )
    await call(root + 'register', device, reg)
    await call(root + 'push', owner, { token: 'a'.repeat(64), muted: [] }, 503)
    await call(root + 'start', owner, {}, 404)
    const io = {
      clientId: id,
      username: id,
      password: device,
      ca,
      reconnectPeriod: 0,
      connectTimeout: 3000,
      protocolVersion: 4,
    }
    const url = 'mqtts://127.0.0.1:' + mq
    await assert.rejects(mqtt.connectAsync(url, { ...io, password: owner }))
    c = await mqtt.connectAsync(url, io)
    const send = (kind, b, retain = false) =>
      c.publishAsync(prefix + kind, JSON.stringify(b), { qos: 1, retain })
    const sub = await c.subscribeAsync(prefix + 'commands', { qos: 1 })
    assert.equal(sub[0].qos, 1)
    await assert.rejects(
      c.subscribeAsync('nova/v1/devices/+/commands', { qos: 1 }),
    )
    await send('state', { schemaVersion: 1, online: true }, true)
    const stamp = new Date().toISOString().replace(/\.\d+Z/, 'Z')
    const sample = JSON.parse(
      readFileSync('../Nova-Auto-Firmware/schema/example-state.json'),
    )
    await send('telemetry', {
      ...sample,
      ...reg,
      simulation: false,
      deviceId: id,
      timestamp: stamp,
    })
    for (let i = 0; i < 2; i++) {
      await send('events', {
        id: 4,
        component: 'SYSTEM',
        level: 'WARN',
        code: 'impact',
        timestamp: stamp,
      })
      await send('location', { trip: 3, time: stamp, lat: 50, lon: 73 })
      await send('trips', {
        trip: 3,
        start: stamp,
        end: stamp,
        km: 0,
        seconds: 0,
        stopped: 0,
        avg: 0,
        peak: 0,
      })
    }
    await send('health', {
      schemaVersion: 1,
      heap: 54321,
      psram: 8388608,
      flash: 16777216,
      extraneous: 'redact',
    })
    const sync = await call(root + 'sync', owner)
    assert.equal(sync.health.psram, 8388608)
    assert.equal(sync.health.extraneous, undefined)
    assert.equal(sync.online, true)
    assert.equal(sync.events.length, 1)
    assert.equal(sync.trips.length, 1)
    assert.equal((await call(root + 'trips/3', owner)).points.length, 1)
    const received = once(c, 'message')
    const cmd = await call(root + 'status', owner, {}, 202)
    const [topic, payload] = await received
    assert.equal(topic, prefix + 'commands')
    assert.equal(JSON.parse(payload).operation, 'status')
    assert.equal(JSON.parse(payload).requestId, cmd.requestId)
    await send('responses', { schemaVersion: 1, ...cmd, status: 'COMPLETED' })
    assert.equal((await call(root + 'sync', owner)).command.status, 'COMPLETED')
    await call(root + 'status', owner, {}, 409)
    const closed = once(c, 'close')
    c.publish('nova/v1/devices/nova-aaaaaaaaaaaa/events', '{}', { qos: 1 })
    await closed
    const admin = (op) =>
      execFileSync(process.execPath, ['admin.mjs', op, id], { env })
        .toString()
        .trim()
    admin('revoke')
    await call(root + 'sync', owner, null, 401)
    await call(root + 'register', device, reg, 401)
    const replacement = await call(
      '/v1/claim',
      null,
      { id, code: admin('reissue') },
      201,
    )
    assert.notEqual(replacement.owner, owner)
    assert.equal((await call(root + 'sync', replacement.owner)).trips.length, 1)
    await call(root + 'register', replacement.device, reg)
    await call(root + 'sync', owner, null, 401)
    admin('revoke')
    admin('erase-revoked')
    await call(root + 'sync', replacement.owner, null, 401)
  },
)
