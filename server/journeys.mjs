import { db, run, now, save } from './store.mjs'
import { alert } from './push.mjs'

export function zones(id) {
  return db
    .prepare(
      'SELECT id,name,lat,lon,radius,inside,stamp FROM zones WHERE unit=? ORDER BY id',
    )
    .all(id)
}
export function editZone(id, b) {
  if (Number.isSafeInteger(b.remove) && Object.keys(b).length === 1) {
    return (
      run('DELETE FROM zones WHERE unit=? AND id=?', id, b.remove).changes === 1
    )
  }
  if (
    typeof b.name !== 'string' ||
    !b.name.trim() ||
    b.name.length > 32 ||
    /[\p{C}]/u.test(b.name) ||
    !Number.isFinite(b.lat) ||
    Math.abs(b.lat) > 90 ||
    !Number.isFinite(b.lon) ||
    Math.abs(b.lon) > 180 ||
    !Number.isInteger(b.radius) ||
    b.radius < 100 ||
    b.radius > 5000 ||
    zones(id).length >= 8
  )
    return false
  run(
    'INSERT INTO zones(unit,name,lat,lon,radius,stamp) VALUES(?,?,?,?,?,?)',
    id,
    b.name.trim(),
    b.lat,
    b.lon,
    b.radius,
    now() - 1,
  )
  return true
}
function distance(a, b) {
  const rad = Math.PI / 180
  const h =
    Math.sin(((a.lat - b.latitude) * rad) / 2) ** 2 +
    Math.cos(a.lat * rad) *
      Math.cos(b.latitude * rad) *
      Math.sin(((a.lon - b.longitude) * rad) / 2) ** 2
  return 12742000 * Math.asin(Math.sqrt(Math.min(1, h)))
}
// Some SIM7600 firmware reports HDOP only, never infer a metre accuracy from it.
const candidates = new Map()
export function geofence(id, t) {
  const time = Date.parse(t.gpsTimestamp) / 1000
  if (
    t.simulation !== false ||
    t.gpsFix !== true ||
    !Number.isFinite(t.latitude) ||
    !Number.isFinite(t.longitude) ||
    Math.abs(t.latitude) > 90 ||
    Math.abs(t.longitude) > 180 ||
    !Number.isInteger(time) ||
    time < now() - 75 ||
    time > now() + 15 ||
    (t.gpsAccuracy != null &&
      (!Number.isFinite(t.gpsAccuracy) ||
        t.gpsAccuracy <= 0 ||
        t.gpsAccuracy > 100))
  )
    return
  for (const z of zones(id)) {
    if (z.stamp >= time || t.gpsAccuracy > z.radius / 3) continue
    const delta = distance(z, t) - z.radius
    const margin = t.gpsAccuracy == null ? 50 : Math.max(15, t.gpsAccuracy)
    if (Math.abs(delta) <= margin) {
      candidates.delete(z.id)
      continue
    }
    const inside = Number(delta < 0)
    if (t.gpsAccuracy == null) {
      const last = candidates.get(z.id)
      if (!last || last.inside !== inside || time - last.time > 150) {
        if (candidates.size > 4096) candidates.clear()
        candidates.set(z.id, { inside, time })
        continue
      }
      if (time - last.time < 5) continue
    }
    candidates.delete(z.id)
    const code = inside ? 'zone_enter' : 'zone_exit'
    db.exec('BEGIN IMMEDIATE')
    try {
      run(
        'UPDATE zones SET inside=?,stamp=? WHERE id=? AND unit=?',
        inside,
        time,
        z.id,
        id,
      )
      if (z.inside !== null && inside !== z.inside) {
        const event = {
          id: z.id,
          code,
          component: 'geofence',
          zone: z.name,
          level: 'INFO',
          timestamp: t.gpsTimestamp,
        }
        if (save(id, 'events', ['zone', z.id, time].join(':'), event))
          alert(id, code)
      }
      db.exec('COMMIT')
    } catch (e) {
      db.exec('ROLLBACK')
      throw e
    }
  }
}

const points =
  db.prepare(`SELECT body FROM records WHERE unit=? AND kind='location'
  AND json_extract(body,'$.trip')=? AND json_extract(body,'$.time') BETWEEN ? AND ?
  ORDER BY json_extract(body,'$.time') LIMIT 10000`)
export function track(id, trip, start = '', end = 'Z') {
  return points.all(id, trip, start, end).map((p) => JSON.parse(p.body))
}
const cache = new Map()
export function invalidate(id, trip) {
  cache.delete(id + ':' + trip)
}
function preview(id, row) {
  const key = id + ':' + row.trip
  const version = [row.start, row.end, Math.floor(now() / 300)].join('/')
  if (cache.get(key)?.version === version) return cache.get(key).value
  const all = track(id, row.trip, row.start, row.end)
  const n = Math.min(24, all.length)
  const value = Array.from({ length: n }, (_, i) => {
    const p = all[Math.round(((all.length - 1) * i) / Math.max(1, n - 1))]
    return [p.lat, p.lon]
  })
  if (cache.size >= 1000) cache.clear()
  cache.set(key, { value, version })
  return value
}
export function history(id, before = Number.MAX_SAFE_INTEGER) {
  const data = db
    .prepare(
      "SELECT id,received,body FROM records WHERE unit=? AND kind='trips' AND id<? ORDER BY id DESC LIMIT 101",
    )
    .all(id, before)
  const next = data.length > 100 ? data[99].id : null
  return {
    next,
    trips: data.slice(0, 100).map((r) => {
      const row = JSON.parse(r.body)
      return { ...row, received: r.received, preview: preview(id, row) }
    }),
  }
}
