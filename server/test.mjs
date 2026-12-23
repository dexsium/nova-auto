import test from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { once, EventEmitter } from 'node:events'
import { generateKeyPairSync, verify } from 'node:crypto'
import { writeFileSync } from 'node:fs'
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
    assert.deepEqual(sync.trips[0].preview, [[50, 73]])
    assert.equal(sync.session.board, reg.hardwareVersion)
    assert.equal(sync.trips[0].litres, null)
    await send('location', {
      trip: 3,
      time: '2020-01-01T10:00:00Z',
      lat: 20,
      lon: 30,
    })
    assert.equal(
      (await call(root + 'track', owner, { trip: 3, start: stamp, end: stamp }))
        .points.length,
      1,
    )
    assert.deepEqual((await call(root + 'sync', owner)).trips[0].preview, [
      [50, 73],
    ])
    const zone = { name: 'Гараж', lat: 50, lon: 73, radius: 300 }
    await call(root + 'zones', device, zone, 401)
    await call(root + 'zones', owner, { ...zone, lat: 99 }, 400)
    await call(root + 'zones', owner, { ...zone, radius: 20 }, 400)
    const zoned = await call(root + 'zones', owner, zone)
    assert.equal(zoned.zones[0].inside, null)
    const at = (i) =>
      new Date(Date.parse(stamp) + 1000 * i).toISOString().replace('.000Z', 'Z')
    const fix = (n, lat, o = {}) =>
      send('telemetry', {
        ...sample,
        ...reg,
        simulation: false,
        deviceId: id,
        timestamp: at(n),
        gpsTimestamp: at(n),
        latitude: lat,
        longitude: 73,
        gpsFix: true,
        gpsAccuracy: 8,
        ...o,
      })
    await fix(1, 50)
    await fix(2, 50.0027)
    await fix(3, 50.02, { gpsFix: false })
    await fix(4, 50.02, { gpsAccuracy: 200 })
    await fix(5, 50.02, { gpsTimestamp: at(-150) })
    let state = await call(root + 'sync', owner)
    assert.equal(state.zones[0].inside, 1)
    assert.equal(state.events.length, 1)
    await fix(6, 50.02)
    await fix(7, 50.02)
    await fix(8, 50, { gpsAccuracy: null })
    state = await call(root + 'sync', owner)
    assert.equal(state.zones[0].inside, 0)
    await fix(13, 50, { gpsAccuracy: null })
    state = await call(root + 'sync', owner)
    assert.deepEqual(
      state.events.map((e) => e.code),
      ['zone_enter', 'zone_exit', 'impact'],
    )
    assert.equal(state.events[0].zone, zone.name)
    assert.equal(state.zones[0].inside, 1)
    await call(root + 'zones', owner, { remove: zoned.zones[0].id })
    assert.deepEqual((await call(root + 'sync', owner)).zones, [])
    await fix(14, 50, {
      securityState: 'armed',
      engineState: 'off',
      fuelPercentage: 20,
      batteryVoltage: 12.3,
      diagnosticErrors: 'P0300',
    })
    await fix(15, 50, {
      securityState: 'open',
      engineState: 'starting',
      fuelPercentage: 14,
      batteryVoltage: 11.2,
      diagnosticErrors: 'P0300',
    })
    await fix(16, 50, {
      securityState: 'armed',
      engineState: 'running',
      fuelPercentage: 14,
      batteryVoltage: 14.5,
      diagnosticErrors: '',
    })
    await fix(17, 50, {
      securityState: 'armed',
      engineState: 'stopping',
      fuelPercentage: 14,
    })
    await fix(18, 50, {
      securityState: 'armed',
      engineState: 'off',
      fuelPercentage: 14,
    })
    const codes = (await call(root + 'sync', owner)).events.map((e) => e.code)
    for (const k of [
      'armed',
      'disarmed',
      'low_fuel',
      'engine_start',
      'engine_stop',
    ])
      assert.ok(codes.includes(k), k)
    assert.equal(codes.filter((k) => k === 'low_fuel').length, 1)
    await call(root + 'metrics', device, { days: 1 }, 401)
    await call(root + 'metrics', owner, { days: 2 }, 400)
    for (const days of [1, 7, 30]) {
      const m = await call(root + 'metrics', owner, { days })
      assert.ok(m.samples.some((s) => s.lo <= 11.2))
      assert.ok(m.samples.some((s) => s.hi >= 14.5))
      assert.deepEqual(
        m.faults.slice(0, 2).map((f) => f.codes),
        ['', 'P0300'],
      )
      assert.ok(m.diagnostics.length && !JSON.stringify(m).includes('latitude'))
    }
    for (let i = 4; i <= 103; i++)
      await send('trips', {
        trip: i,
        start: stamp,
        end: stamp,
        seconds: 0,
        km: 0,
        stopped: 0,
        peak: 0,
        avg: 0,
        litres: 0.1,
      })
    state = await call(root + 'sync', owner)
    assert.equal(state.trips.length, 100)
    assert.equal(state.trips[0].litres, 0.1)
    const older = await call(root + 'history', owner, { before: state.next })
    assert.equal(older.next, null)
    assert.equal(older.trips.length, 1)
    assert.equal(older.trips[0].trip, 3)
    const received = once(c, 'message')
    const cmd = await call(root + 'status', owner, {}, 202)
    const [topic, payload] = await received
    assert.equal(topic, prefix + 'commands')
    assert.equal(JSON.parse(payload).operation, 'status')
    assert.equal(JSON.parse(payload).requestId, cmd.requestId)
    for (const status of [
      'RECEIVED',
      'VALIDATING',
      'ACCEPTED',
      'RECEIVED',
      'EXECUTING',
      'COMPLETED',
      'FAILED',
    ])
      await send('responses', { schemaVersion: 1, ...cmd, status })
    await call(root + 'commands', device, {}, 401)
    const cs = await call(root + 'commands', owner, {})
    assert.deepEqual(
      cs.commands[0].steps.map((s) => s.status),
      [
        'CREATED',
        'SENT',
        'RECEIVED',
        'VALIDATING',
        'ACCEPTED',
        'EXECUTING',
        'COMPLETED',
      ],
    )
    assert.equal(
      (await call(root + 'commands', owner, { before: cs.commands[0].seq }))
        .commands.length,
      0,
    )
    assert.equal((await call(root + 'sync', owner)).command.status, 'COMPLETED')
    await call(root + 'status', owner, {}, 409)
    const closed = once(c, 'close')
    c.publish('nova/v1/devices/nova-aaaaaaaaaaaa/events', '{}', { qos: 1 })
    await closed
    const admin = (op) =>
      execFileSync(process.execPath, ['admin.mjs', op, id], { env })
        .toString()
        .trim()
    c = await mqtt.connectAsync(url, io)
    await call(root + 'revoke', owner, {}, 400)
    await call(root + 'revoke', device, { confirm: id }, 401)
    const disconnected = once(c, 'close')
    await call(root + 'revoke', owner, { confirm: id })
    await disconnected
    await call(root + 'sync', owner, null, 401)
    await call(root + 'register', device, reg, 401)
    const replacement = await call(
      '/v1/claim',
      null,
      { id, code: admin('reissue') },
      201,
    )
    assert.notEqual(replacement.owner, owner)
    assert.equal(
      (await call(root + 'sync', replacement.owner)).trips.length,
      100,
    )
    await call(root + 'register', replacement.device, reg)
    await call(root + 'sync', owner, null, 401)
    admin('revoke')
    admin('erase-revoked')
    await call(root + 'sync', replacement.owner, null, 401)
  },
)

test('APNs request format, offline queue, retry, mute and expired device without Apple traffic', async (t) => {
  const temp = mkdtempSync(join(tmpdir(), 'nova-apns-'))
  const env = {
    NOVA_DATA: temp,
    APNS_KEY_FILE: join(temp, 'local.pem'),
    APNS_TEAM: 'TEST_TEAM',
    APNS_KID: 'TEST_KID',
  }
  const previous = Object.fromEntries(
    Object.keys(env).map((k) => [k, process.env[k]]),
  )
  Object.assign(process.env, env)
  const { privateKey, publicKey } = generateKeyPairSync('ec', {
    namedCurve: 'prime256v1',
  })
  writeFileSync(
    env.APNS_KEY_FILE,
    privateKey.export({ type: 'pkcs8', format: 'pem' }),
    { mode: 0o600 },
  )
  const { db, run, one, unit } = await import('./store.mjs')
  t.after(() => {
    db.close()
    for (const [k, v] of Object.entries(previous))
      if (v === undefined) delete process.env[k]
      else process.env[k] = v
    rmSync(temp, { recursive: true, force: true })
  })
  const { alert, flush } = await import('./push.mjs')
  const id = 'nova-0123456789ab',
    token = 'd'.repeat(64)
  run(
    'INSERT INTO units(id,owner,secret,token,muted) VALUES(?,?,?,?,?)',
    id,
    'unused',
    'unused',
    token,
    JSON.stringify(['motion']),
  )
  alert(id, 'motion')
  alert(id, 'unknown')
  assert.equal(one('SELECT COUNT(*) AS n FROM alerts').n, 0)
  alert(id, 'impact')
  alert(id, 'impact')
  assert.equal(one('SELECT COUNT(*) AS n FROM alerts').n, 1)
  let status = 503
  const requests = []
  function localOnly(url) {
    const c = new EventEmitter()
    c.close = c.destroy = c.setTimeout = () => {}
    c.request = (headers) => {
      const stream = new EventEmitter()
      stream.resume = () => {}
      stream.end = (body) => {
        requests.push({ url, headers, body })
        stream.emit('response', { ':status': status })
      }
      return stream
    }
    return c
  }
  await flush(localOnly)
  assert.equal(one('SELECT tries FROM alerts').tries, 1)
  const { url, headers, body } = requests[0]
  assert.equal(url, 'https://api.push.apple.com')
  assert.equal(headers[':path'], '/3/device/' + token)
  assert.equal(headers['apns-topic'], 'com.nova.auto')
  assert.equal(headers['apns-push-type'], 'alert')
  assert.deepEqual(JSON.parse(body), {
    aps: {
      alert: { title: 'Nova Auto', body: 'Обнаружен удар' },
      sound: 'default',
    },
  })
  const [h, p, s] = headers.authorization.slice('bearer '.length).split('.')
  assert.equal(JSON.parse(Buffer.from(h, 'base64url')).kid, env.APNS_KID)
  assert.equal(JSON.parse(Buffer.from(p, 'base64url')).iss, env.APNS_TEAM)
  assert.equal(
    verify(
      'sha256',
      Buffer.from(h + '.' + p),
      { key: publicKey, dsaEncoding: 'ieee-p1363' },
      Buffer.from(s, 'base64url'),
    ),
    true,
  )
  run('UPDATE alerts SET next=0')
  status = 200
  await flush(localOnly)
  assert.equal(one('SELECT COUNT(*) AS n FROM alerts').n, 0)
  alert(id, 'zone_enter')
  alert(id, 'zone_exit')
  await flush(localOnly)
  await flush(localOnly)
  assert.equal(requests.length, 4)
  assert.match(JSON.parse(requests[2].body).aps.alert.body, /геозон/)
  for (const name of [
    'armed',
    'disarmed',
    'engine_start',
    'engine_stop',
    'start_failed',
    'low_fuel',
  ]) {
    alert(id, name)
    assert.equal(one('SELECT COUNT(*) AS n FROM alerts').n, 1)
    await flush(localOnly)
  }
  status = 410
  alert(id, 'door')
  await flush(localOnly)
  assert.equal(unit(id).token, null)
  assert.equal(requests.length, 11)
})
