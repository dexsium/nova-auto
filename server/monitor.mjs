import { db, now, one, run, save } from './store.mjs'
import { alert } from './push.mjs'

const running = (v) =>
  ['running', 'warming'].includes(v) ? true : v === 'off' ? false : null
const fuel = (t) => {
  const x =
    t.fuelPercentage ??
    (Number.isFinite(t.fuelLevelLiters) && t.fuelTankCapacity > 0
      ? (100 * t.fuelLevelLiters) / t.fuelTankCapacity
      : null)
  return Number.isFinite(x) && x >= 0 && x <= 100 ? x : null
}
export function transitions(last, b) {
  if (!last) return []
  const codes = []
  if (
    last.securityState !== b.securityState &&
    ['armed', 'open', 'alarm'].includes(last.securityState)
  ) {
    if (b.securityState === 'armed') codes.push('armed')
    if (b.securityState === 'open') codes.push('disarmed')
  }
  const prev = running(last.engineState),
    next = running(b.engineState)
  if (prev !== null && next !== null && prev !== next)
    codes.push(next ? 'engine_start' : 'engine_stop')
  if (
    ['starting', 'sending'].includes(last.engineState) &&
    b.engineState === 'error'
  )
    codes.push('start_failed')
  if (fuel(last) >= 15 && fuel(b) !== null && fuel(b) < 15)
    codes.push('low_fuel')
  return codes
}

// Five-minute voltage envelopes. Never store location, modem credentials or identifiers in the body.
export function monitor(id, last, b) {
  const at = Date.parse(b.timestamp) / 1000,
    slot = Math.floor(at / 300) * 300
  const fields = [
    'rpm',
    'engineTemperature',
    'transmissionTemperature',
    'engineLoad',
    'intakeTemperature',
    'throttle',
    'fuelRate',
    'currentGear',
    'batteryVoltage',
    'signalStrength',
    'satellites',
    'gpsAccuracy',
  ]
  const d = Object.fromEntries(
    fields.filter((k) => Number.isFinite(b[k])).map((k) => [k, b[k]]),
  )
  if (['P', 'R', 'N', 'D', '2', '1'].includes(b.gearPosition))
    d.gearPosition = b.gearPosition
  if (typeof b.gpsFix === 'boolean') d.gpsFix = b.gpsFix
  if (
    typeof b.diagnosticErrors === 'string' &&
    /^(?:[PCBU][0-3][A-F0-9]{3}(?:,[PCBU][0-3][A-F0-9]{3}){0,31})?$/.test(
      b.diagnosticErrors,
    )
  ) {
    d.diagnosticErrors = b.diagnosticErrors
    const prior = one(
      "SELECT body FROM records WHERE unit=? AND kind='faults' ORDER BY received DESC,id DESC LIMIT 1",
      id,
    )
    if (!prior || JSON.parse(prior.body).codes !== b.diagnosticErrors)
      save(id, 'faults', String(at), { at, codes: b.diagnosticErrors })
  }
  const v =
    d.batteryVoltage >= 0 &&
    d.batteryVoltage <= 60 &&
    b.metadata?.batteryVoltage?.fresh !== false
      ? d.batteryVoltage
      : null
  run(
    `INSERT INTO metrics(unit,slot,lo,hi,total,n,at,body) VALUES(?,?,?,?,?,?,?,?)
     ON CONFLICT(unit,slot) DO UPDATE SET
     lo=coalesce(min(lo,excluded.lo),lo,excluded.lo),hi=coalesce(max(hi,excluded.hi),hi,excluded.hi),
     total=total+excluded.total,n=n+excluded.n,at=excluded.at,body=excluded.body`,
    id,
    slot,
    v,
    v,
    v ?? 0,
    v === null ? 0 : 1,
    at,
    JSON.stringify(d),
  )
  if (Math.abs(at - now()) > 115) return
  const prev = one("SELECT body FROM records WHERE unit=? AND kind='edges'", id)
  const known = prev ? JSON.parse(prev.body) : {}
  if (last && last.received >= now() - 115) {
    const baseline = { ...last }
    for (const [k, p] of Object.entries(known))
      if (at - p.t <= 115) baseline[k] = p.v
    for (const code of transitions(baseline, b)) {
      if (
        save(id, 'events', 'edge:' + at + ':' + code, {
          timestamp: b.timestamp,
          component: 'telemetry',
          level: 'info',
          code,
        })
      )
        alert(id, code)
    }
  }
  if (['armed', 'open', 'alarm'].includes(b.securityState))
    known.securityState = { v: b.securityState, t: at }
  if (running(b.engineState) !== null)
    known.engineState = { v: b.engineState, t: at }
  if (fuel(b) !== null) known.fuelPercentage = { v: fuel(b), t: at }
  run(
    "INSERT OR REPLACE INTO records(unit,kind,uid,received,body) VALUES(?,'edges','latest',?,?)",
    id,
    now(),
    JSON.stringify(known),
  )
}

export function metrics(id, days, before) {
  const start = now() - days * 86400,
    width = days === 1 ? 300 : days === 7 ? 1800 : 7200
  const samples = db
    .prepare(
      `SELECT (slot/?)*? AS time,min(lo) AS lo,max(hi) AS hi,sum(total)/sum(n) AS avg,sum(n) AS n
   FROM metrics WHERE unit=? AND at>=? AND n>0 GROUP BY 1 ORDER BY 1`,
    )
    .all(width, width, id, start)
  const diagnostics = db
    .prepare(
      'SELECT slot,at,body FROM metrics WHERE unit=? AND at>=? AND slot<? ORDER BY slot DESC LIMIT 101',
    )
    .all(id, start, before)
  const faults = db
    .prepare(
      "SELECT body FROM records WHERE unit=? AND kind='faults' AND received>=? ORDER BY received DESC,id DESC LIMIT 500",
    )
    .all(id, start)
  return {
    samples,
    diagnostics: diagnostics
      .slice(0, 100)
      .map((row) => ({ at: row.at, ...JSON.parse(row.body) })),
    faults: faults.map((r) => JSON.parse(r.body)),
    next: diagnostics.length > 100 ? diagnostics[99].slot : null,
  }
}
