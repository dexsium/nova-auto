import { Aedes } from 'aedes'
import { createServer as https } from 'node:https'
import { createServer as tls } from 'node:tls'
import { readFileSync, existsSync } from 'node:fs'
import { resolve } from 'node:path'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import Ajv from 'ajv/dist/2020.js'
import {
  db,
  dir,
  check,
  validId,
  claim,
  revoke,
  now,
  rows,
  one,
  run,
  unit,
  save,
  purge,
  commands,
  advance,
  startCommand,
  responses,
} from './store.mjs'
import { monitor, metrics } from './monitor.mjs'
import { alert, enabled, flush } from './push.mjs'

import {
  zones,
  editZone,
  geofence,
  history,
  invalidate,
  track,
} from './journeys.mjs'

const schema = JSON.parse(
  readFileSync(
    new URL('../Nova-Auto-Firmware/schema/state.json', import.meta.url),
  ),
)
const validate = new Ajv({ strict: false, ownProperties: true }).compile(schema)
const base = (id) => 'nova/v1/devices/' + id + '/'
const permitted = (id, topic) =>
  topic === base(id) + 'commands' || topic === base(id) + 'config'
const board = /^(?:ESP32-S3-DevKitC-1-N16R8|ESP32-WROOM-32E-N(?:16|8|4))$/
const iso = (v) =>
  typeof v === 'string' &&
  /^20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(v) &&
  Number.isFinite(Date.parse(v))
const int = (v) => Number.isSafeInteger(v) && v >= 0
const geo = (p) =>
  Number.isFinite(p.lat) &&
  Number.isFinite(p.lon) &&
  Math.abs(p.lat) <= 90 &&
  Math.abs(p.lon) <= 180
const code = (v) => typeof v === 'string' && /^[a-zA-Z0-9._-]{1,64}$/.test(v)
const record = (x) => x !== null && typeof x === 'object' && !Array.isArray(x)
const via = (id) =>
  one(
    'SELECT id,sent,status FROM pending WHERE unit=? ORDER BY rowid DESC LIMIT 1',
    id,
  )
const rates = new Map()
function admit(key, max) {
  if (rates.size > 4096) rates.clear()
  const t = Math.floor(now() / 60)
  const slot = rates.get(key)
  if (slot?.t === t) return ++slot.count <= max
  rates.set(key, { t, count: 1 })
  return true
}
function ingest(id, kind, b) {
  if (!record(b)) return false
  switch (kind) {
    case 'telemetry': {
      if (
        !validate(b) ||
        b.hardwareVersion !== unit(id)?.board ||
        b.deviceId !== id ||
        b.simulation !== false ||
        !iso(b.timestamp) ||
        !board.test(b.hardwareVersion)
      )
        return false
      if (Math.abs(Date.parse(b.timestamp) / 1000 - now()) > 300) return true
      const last = rows(id, kind, 1)[0]
      if (last && Date.parse(last.timestamp) >= Date.parse(b.timestamp))
        return true
      monitor(id, last, b)
      geofence(id, b)
      if (last) {
        for (const [field, k] of [
          ['alarmState', 'alarm'],
          ['driverDoor', 'door'],
          ['frontPassengerDoor', 'door'],
          ['rearLeftDoor', 'door'],
          ['rearRightDoor', 'door'],
          ['trunk', 'trunk'],
          ['hood', 'hood'],
        ])
          if (last[field] === false && b[field] === true) alert(id, k)
        if (last.externalPower === true && b.externalPower === false)
          alert(id, 'power_lost')
      }
      run(
        "INSERT OR REPLACE INTO records(unit,kind,uid,received,body) VALUES(?,?,'latest',?,?)",
        id,
        kind,
        now(),
        JSON.stringify(b),
      )
      break
    }
    case 'health':
      if (b.schemaVersion !== 1 || !int(b.heap)) return false
      const fields = [
        'schemaVersion',
        'boots',
        'reset',
        'heap',
        'minHeap',
        'stack',
        'ota',
        'eventsLost',
        'pointsLost',
        'tripsLost',
        'modemAge',
        'flash',
        'psram',
        'hdop',
        'signalDbm',
        'mqtt',
        'ip',
        'otaSafe',
        'canFrames',
        'storageMounted',
      ]
      b = Object.fromEntries(
        fields
          .filter((k) => typeof b[k] === 'boolean' || Number.isFinite(b[k]))
          .map((k) => [k, b[k]]),
      )
      run(
        "INSERT OR REPLACE INTO records(unit,kind,uid,received,body) VALUES(?,?,'latest',?,?)",
        id,
        kind,
        now(),
        JSON.stringify(b),
      )
      break
    case 'state':
      if (b.schemaVersion !== 1 || typeof b.online !== 'boolean') return false
      run('UPDATE units SET active=? WHERE id=?', Number(b.online), id)
      break
    case 'location':
      if (!geo(b)) return false
      if (b.trip === undefined) return iso(b.timestamp)
      if (!int(b.trip) || !iso(b.time)) return false
      invalidate(id, b.trip)
      save(id, kind, b.trip + ':' + b.time, {
        trip: b.trip,
        time: b.time,
        lat: b.lat,
        lon: b.lon,
      })
      break
    case 'events': {
      if (
        !int(b.id) ||
        !code(b.code) ||
        !code(b.component) ||
        !code(b.level) ||
        !(b.timestamp === null || iso(b.timestamp))
      )
        return false
      const uid = [b.boot, b.id, b.timestamp, b.code].join(':')
      if (
        save(id, kind, uid, {
          id: b.id,
          code: b.code,
          component: b.component,
          level: b.level,
          timestamp: b.timestamp,
          result: code(b.result) ? b.result : null,
          recovered: b.recovered === true,
          durationMs: int(b.durationMs) ? b.durationMs : null,
        }) &&
        iso(b.timestamp) &&
        Math.abs(Date.parse(b.timestamp) - Date.now()) < 300000
      )
        alert(id, b.code)
      break
    }
    case 'trips':
      if (
        !int(b.trip) ||
        !iso(b.start) ||
        !iso(b.end) ||
        b.end < b.start ||
        !int(b.seconds) ||
        (b.litres != null && (!Number.isFinite(b.litres) || b.litres < 0)) ||
        ![b.km, b.avg, b.peak, b.stopped].every(
          (v) => Number.isFinite(v) && v >= 0,
        )
      )
        return false
      save(id, kind, b.trip + ':' + b.start, {
        trip: b.trip,
        start: b.start,
        end: b.end,
        seconds: b.seconds,
        km: b.km,
        avg: b.avg,
        peak: b.peak,
        stopped: b.stopped,
        litres: b.litres ?? null,
      })
      break
    case 'responses':
      if (
        !code(b.requestId) ||
        b.schemaVersion !== 1 ||
        !responses.includes(b.status)
      )
        return false
      advance(id, b.requestId, b.status)
      break
    default:
      return false
  }
  return true
}
const broker = await Aedes.createBroker({
  maximumPacketSize: 32768,
  maxSubscriptions: 2,
  maxTopicLevels: 6,
  connectTimeout: 10000,
  keepaliveLimit: 180,
  preConnect(c, p, done) {
    done(
      null,
      p.clean === true &&
        p.protocolVersion === 4 &&
        validId(p.clientId) &&
        (!p.will || p.will.topic === base(p.clientId) + 'state'),
    )
  },
  authenticate(c, user, pass, done) {
    const u = validId(user) && unit(user)
    const ok =
      !!u?.registered && c.id === user && check(pass?.toString(), u.secret)
    if (ok) c.secretHash = u.secret
    done(null, ok)
  },
  authorizeSubscribe(c, s, done) {
    done(null, permitted(c.id, s.topic) ? s : null)
  },
  authorizeForward(c, p) {
    return c.secretHash &&
      unit(c.id)?.secret === c.secretHash &&
      permitted(c.id, p.topic) &&
      !p.retain
      ? p
      : null
  },
  authorizePublish(c, p, done) {
    let ok = false
    try {
      const kind = p.topic.slice(base(c.id).length)
      if (
        p.topic.startsWith(base(c.id)) &&
        p.payload.length <= 24576 &&
        p.qos === 1 &&
        (!p.retain || kind === 'state') &&
        c.secretHash &&
        c.secretHash === unit(c.id)?.secret &&
        admit('mqtt:' + c.id, 600)
      )
        ok = ingest(c.id, kind, JSON.parse(p.payload.toString()))
    } catch {
      ok = false
    }
    done(ok ? null : Error('Rejected packet'))
  },
})
run('UPDATE units SET active=0')
broker.on('clientDisconnect', (c) => {
  if (validId(c.id) && c.secretHash && unit(c.id)?.secret === c.secretHash) {
    run('UPDATE units SET active=0 WHERE id=?', c.id)
    alert(c.id, 'offline')
  }
})
broker.on('clientReady', (c) => alert(c.id, 'online'))
function reply(res, status, data = {}) {
  const b = Buffer.from(JSON.stringify(data))
  res.writeHead(status, {
    'content-type': 'application/json',
    'content-length': b.length,
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  })
  res.end(b)
}
async function request(req, res) {
  const post = req.method === 'POST'
  if (!post && req.method !== 'GET') return reply(res, 405)
  if (!admit(req.socket.remoteAddress, 300)) return reply(res, 429)
  if (req.url === '/health' && !post)
    return reply(res, 200, {
      service: 'Nova Auto',
      version: '0.4.0',
      online: true,
    })
  const file =
    /^\/v1\/firmware\/(ESP32-S3-DevKitC-1-N16R8|ESP32-WROOM-32E-N(?:16|8|4))\/(manifest\.json|\d+\.\d+\.\d+\.bin)$/.exec(
      req.url,
    )
  if (!post && file) {
    const f = resolve(dir, 'releases', file[1], file[2])
    if (!existsSync(f)) return reply(res, 404)
    const b = readFileSync(f)
    res.writeHead(200, {
      'content-type': f.endsWith('.json')
        ? 'application/json'
        : 'application/octet-stream',
      'content-length': b.length,
      'cache-control': 'no-store',
    })
    return res.end(b)
  }
  let body = {}
  if (post) {
    let raw = ''
    for await (const chunk of req) {
      raw += chunk
      if (raw.length > 2048) return reply(res, 413)
    }
    try {
      body = JSON.parse(raw || '{}')
    } catch {
      return reply(res, 400)
    }
    if (!record(body)) return reply(res, 400)
  }
  if (req.url === '/v1/claim' && post) {
    if (!admit('claim:' + req.socket.remoteAddress, 12)) return reply(res, 429)
    const auth = claim(body.id, body.code)
    return auth ? reply(res, 201, auth) : reply(res, 403)
  }
  const route =
    /^\/v1\/devices\/(nova-[a-f0-9]{12})\/(register|sync|metrics|commands|events|push|status|zones|revoke|history|track|trips\/\d{1,10})$/.exec(
      req.url,
    )
  if (!route) return reply(res, 404)
  const [, id, op] = route
  const u = unit(id)
  const token = /^Bearer ([\w-]{43})$/.exec(
    req.headers.authorization || '',
  )?.[1]
  if (!check(token, op === 'register' ? u?.secret : u?.owner))
    return reply(res, 401)
  if (op === 'register' && post) {
    if (
      (u.board && u.board !== body.hardwareVersion) ||
      body.schemaVersion !== 1 ||
      !board.test(body.hardwareVersion) ||
      !code(body.firmwareVersion)
    )
      return reply(res, 400)
    run(
      'UPDATE units SET registered=?,board=?,version=? WHERE id=?',
      now(),
      body.hardwareVersion,
      body.firmwareVersion,
      id,
    )
    return reply(res, 200, { id, registered: true })
  }
  if (op === 'zones' && post) {
    if (!editZone(id, body)) return reply(res, 400)
    return reply(res, 200, { zones: zones(id) })
  }
  if (op === 'revoke' && post) {
    if (body.confirm !== id) return reply(res, 400)
    revoke(id)
    broker.clients[id]?.close()
    return reply(res, 200, { revoked: id })
  }
  if ((op === 'metrics' || op === 'commands') && post) {
    const before = body.before ?? Number.MAX_SAFE_INTEGER
    if (!int(before) || before === 0) return reply(res, 400)
    if (op === 'commands')
      return reply(res, 200, { commands: commands(id, before) })
    if (![1, 7, 30].includes(body.days)) return reply(res, 400)
    return reply(res, 200, metrics(id, body.days, before))
  }
  if (op === 'history' && post) {
    if (!int(body.before) || body.before < 1) return reply(res, 400)
    return reply(res, 200, history(id, body.before))
  }
  if (op === 'track' && post) {
    if (
      !int(body.trip) ||
      !iso(body.start) ||
      !iso(body.end) ||
      body.start > body.end
    )
      return reply(res, 400)
    return reply(res, 200, {
      points: track(id, body.trip, body.start, body.end),
    })
  }
  if (op === 'sync' && !post) {
    const telemetry = rows(id, 'telemetry', 1)[0] ?? null
    const online = !!(
      u.active &&
      telemetry &&
      now() - telemetry.received <= 115 &&
      Math.abs(now() - Date.parse(telemetry.timestamp) / 1000) <= 115
    )
    return reply(res, 200, {
      id,
      online,
      serverTime: now(),
      registered: !!u.registered,
      telemetry,
      health: rows(id, 'health', 1)[0] ?? null,
      events: rows(id, 'events', 48),
      ...history(id),
      zones: zones(id),
      session: {
        registered: u.registered,
        board: u.board,
        version: u.version,
        push: !!u.token,
      },
      command: commands(id, undefined, 1)[0] ?? via(id) ?? null,
      pushAvailable: enabled,
    })
  }
  if (op === 'push' && post) {
    if (body.token !== null && !enabled) return reply(res, 503)
    if (
      body.token !== null &&
      !(typeof body.token === 'string' && /^[a-f0-9]{64,200}$/.test(body.token))
    )
      return reply(res, 400)
    if (
      !Array.isArray(body.muted) ||
      body.muted.length > 32 ||
      !body.muted.every(code)
    )
      return reply(res, 400)
    run(
      'UPDATE units SET token=?,muted=? WHERE id=?',
      body.token,
      JSON.stringify(body.muted),
      id,
    )
    return reply(res, 200, { enabled: !!body.token })
  }
  if (op === 'events' && !post)
    return reply(res, 200, { events: rows(id, 'events', 500) })
  if (op.startsWith('trips/') && !post) {
    const trip = Number(op.slice(6))
    return reply(res, 200, { points: track(id, trip) })
  }
  if (op === 'status' && post) {
    if (!u.active || now() - (via(id)?.sent || 0) < 10) return reply(res, 409)
    const requestId = randomUUID(),
      stamp = (t) => new Date(t * 1000).toISOString().replace('.000Z', 'Z'),
      ts = now()
    const cmd = {
      schemaVersion: 1,
      requestId,
      deviceId: id,
      createdAt: stamp(ts),
      expiresAt: stamp(ts + 10),
      params: {},
      operation: 'status',
      authorization: 'broker-acl',
    }
    startCommand(id, requestId, ts)
    broker.publish(
      {
        topic: base(id) + 'commands',
        qos: 1,
        retain: false,
        payload: Buffer.from(JSON.stringify(cmd)),
      },
      (err) => {
        if (err) advance(id, requestId, 'UNKNOWN')
      },
    )
    return reply(res, 202, { requestId })
  }
  return reply(res, 405)
}
const loadTLS = () => ({
  cert: readFileSync(process.env.TLS_CERT),
  key: readFileSync(process.env.TLS_KEY),
  minVersion: 'TLSv1.2',
  handshakeTimeout: 10000,
})
const web = https(loadTLS(), (req, res) =>
  request(req, res).catch(() => {
    if (!res.headersSent) reply(res, 500)
    else res.destroy()
  }),
)
const mq = tls(loadTLS(), broker.handle)
web.requestTimeout = 15000
web.headersTimeout = 10000
web.maxConnections = 128
mq.maxConnections = 128
const host = process.env.BIND || '127.0.0.1'
web.listen(Number(process.env.PORT ?? 8443), host)
mq.listen(Number(process.env.MQTT_PORT ?? 8883), host)
await Promise.all([once(web, 'listening'), once(mq, 'listening')])
console.log('READY', web.address().port, mq.address().port)
purge()
setInterval(purge, 10000).unref()
setInterval(
  () => flush().catch(() => console.error('Push delivery failed')),
  3000,
).unref()
process.on('SIGHUP', () => {
  try {
    const opts = loadTLS()
    web.setSecureContext(opts)
    mq.setSecureContext(opts)
  } catch {
    console.error('Certificate reload failed')
  }
})
