import { DatabaseSync } from 'node:sqlite'
import { randomBytes, createHash, timingSafeEqual } from 'node:crypto'
import { mkdirSync } from 'node:fs'
import { resolve } from 'node:path'

export const dir = resolve(process.env.NOVA_DATA || 'data')
mkdirSync(dir, { recursive: true, mode: 0o700 })
export const db = new DatabaseSync(resolve(dir, 'nova.db'))
db.exec(`
PRAGMA journal_mode=WAL;
PRAGMA synchronous=FULL;
PRAGMA busy_timeout=4000;
PRAGMA foreign_keys=ON;
CREATE TABLE IF NOT EXISTS invites(code TEXT PRIMARY KEY,device TEXT,expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS units(id TEXT PRIMARY KEY,owner TEXT NOT NULL,secret TEXT NOT NULL,
 registered INTEGER, active INTEGER DEFAULT 0, token TEXT, muted TEXT, version TEXT, board TEXT);
CREATE TABLE IF NOT EXISTS records(id INTEGER PRIMARY KEY,unit TEXT REFERENCES units ON DELETE CASCADE,
 kind TEXT NOT NULL,uid TEXT NOT NULL,received INTEGER NOT NULL,body TEXT NOT NULL,UNIQUE(unit,kind,uid));
CREATE INDEX IF NOT EXISTS expiry ON records(received);
CREATE INDEX IF NOT EXISTS feed ON records(unit,kind,received);
CREATE INDEX IF NOT EXISTS route ON records(unit,json_extract(body,'$.trip'),json_extract(body,'$.time')) WHERE kind='location';
CREATE TABLE IF NOT EXISTS zones(id INTEGER PRIMARY KEY AUTOINCREMENT,unit TEXT REFERENCES units ON DELETE CASCADE,
 name TEXT NOT NULL,lat REAL NOT NULL,lon REAL NOT NULL,radius INTEGER NOT NULL,inside INTEGER,stamp INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS pending(id TEXT PRIMARY KEY,unit TEXT REFERENCES units ON DELETE CASCADE,
 sent INTEGER NOT NULL,status TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS metrics(unit TEXT REFERENCES units ON DELETE CASCADE,slot INTEGER,lo REAL,hi REAL,total REAL,n INTEGER,at INTEGER,body TEXT,PRIMARY KEY(unit,slot));
CREATE INDEX IF NOT EXISTS metrics_expiry ON metrics(slot);
CREATE TABLE IF NOT EXISTS command_log(seq INTEGER PRIMARY KEY,unit TEXT REFERENCES units ON DELETE CASCADE,id TEXT UNIQUE,sent INTEGER,status TEXT,steps TEXT);
CREATE INDEX IF NOT EXISTS command_feed ON command_log(unit,seq);
CREATE INDEX IF NOT EXISTS pending_expiry ON pending(sent);
CREATE TABLE IF NOT EXISTS alerts(id INTEGER PRIMARY KEY,unit TEXT REFERENCES units ON DELETE CASCADE,
 code TEXT NOT NULL,created INTEGER NOT NULL,next INTEGER DEFAULT 0,tries INTEGER DEFAULT 0);
`)
export const now = () => Math.floor(Date.now() / 1000)
export const hash = (s) => createHash('sha256').update(s).digest('hex')
export const random = () => randomBytes(32).toString('base64url')
export const check = (s, d) =>
  typeof s === 'string' &&
  s.length === 43 &&
  !!d &&
  timingSafeEqual(Buffer.from(hash(s)), Buffer.from(d))
export const validId = (s) =>
  typeof s === 'string' && /^nova-[a-f0-9]{12}$/.test(s)
export const run = (q, ...p) => db.prepare(q).run(...p)
export const one = (q, ...p) => db.prepare(q).get(...p)
export const unit = (id) => one('SELECT * FROM units WHERE id=?', id)
export function invite(id) {
  if (!validId(id)) throw Error('Use a Nova board ID')
  const code = randomBytes(16).toString('hex')
  run('DELETE FROM invites WHERE device=?', id)
  run('INSERT INTO invites VALUES(?,?,?)', hash(code), id, now() + 1800)
  return code
}
export function claim(id, code) {
  if (!validId(id) || typeof code !== 'string' || !/^[0-9a-f]{32}$/.test(code))
    return
  db.exec('BEGIN IMMEDIATE')
  try {
    const ticket = one(
      'SELECT * FROM invites WHERE code=? AND expires>?',
      hash(code),
      now(),
    )
    const existing = unit(id)
    if (!ticket || ticket.device !== id || existing?.owner) {
      db.exec('ROLLBACK')
      return
    }
    const owner = random(),
      device = random()
    if (existing)
      run(
        'UPDATE units SET owner=?,secret=?,registered=NULL,token=NULL,active=0,muted=NULL WHERE id=?',
        hash(owner),
        hash(device),
        id,
      )
    else
      run(
        'INSERT INTO units(id,owner,secret) VALUES(?,?,?)',
        id,
        hash(owner),
        hash(device),
      )
    run('DELETE FROM invites WHERE code=?', ticket.code)
    db.exec('COMMIT')
    return { id, owner, device }
  } catch (e) {
    db.exec('ROLLBACK')
    throw e
  }
}
export function revoke(id) {
  db.exec('BEGIN IMMEDIATE')
  try {
    run('DELETE FROM invites WHERE device=?', id)
    run('DELETE FROM alerts WHERE unit=?', id)
    run('DELETE FROM pending WHERE unit=?', id)
    run(
      "UPDATE units SET owner='',secret='',active=0,registered=NULL,token=NULL,muted=NULL WHERE id=?",
      id,
    )
    db.exec('COMMIT')
  } catch (e) {
    db.exec('ROLLBACK')
    throw e
  }
}
const stages = [
  'CREATED',
  'SENT',
  'RECEIVED',
  'VALIDATING',
  'ACCEPTED',
  'EXECUTING',
]
export const responses = [
  ...stages.slice(2),
  'COMPLETED',
  'EXPIRED',
  'REJECTED',
  'FAILED',
  'UNKNOWN',
]
export function startCommand(unit, id, sent) {
  const steps = [
    { status: 'CREATED', at: Date.now() },
    { status: 'SENT', at: Date.now() },
  ]
  run("INSERT INTO pending VALUES(?,?,?,'SENT')", id, unit, sent)
  run(
    "INSERT INTO command_log(unit,id,sent,status,steps) VALUES(?,?,?,'SENT',?)",
    unit,
    id,
    sent,
    JSON.stringify(steps),
  )
}
export function advance(unit, id, status) {
  const p = one(
    'SELECT status,sent FROM pending WHERE unit=? AND id=?',
    unit,
    id,
  )
  if (!p || !responses.includes(status) || !stages.includes(p.status))
    return false
  if (p.sent < now() - 15) status = 'UNKNOWN'
  if (
    stages.includes(status) &&
    stages.indexOf(p.status) >= stages.indexOf(status)
  )
    return false
  run('UPDATE pending SET status=? WHERE id=? AND unit=?', status, id, unit)
  run(
    "UPDATE command_log SET status=?,steps=json_insert(steps,'$[#]',json_object('status',?,'at',?)) WHERE id=? AND unit=?",
    status,
    status,
    Date.now(),
    id,
    unit,
  )
  return true
}
export function commands(id, before = Number.MAX_SAFE_INTEGER, limit = 50) {
  return db
    .prepare(
      'SELECT seq,id,sent,status,steps FROM command_log WHERE unit=? AND seq<? ORDER BY seq DESC LIMIT ?',
    )
    .all(id, before, limit)
    .map((r) => ({ ...r, steps: JSON.parse(r.steps) }))
}
export function purge() {
  run('DELETE FROM metrics WHERE slot<?', now() - 90 * 86400)
  run('DELETE FROM command_log WHERE sent<?', now() - 90 * 86400)
  for (const p of db
    .prepare(
      "SELECT unit,id FROM pending WHERE sent<? AND status IN ('SENT','RECEIVED','VALIDATING','ACCEPTED','EXECUTING')",
    )
    .all(now() - 15))
    advance(p.unit, p.id, 'UNKNOWN')
  run('DELETE FROM records WHERE received<?', now() - 90 * 86400)
  run('DELETE FROM invites WHERE expires<?', now())
  run('DELETE FROM alerts WHERE created<?', now() - 3600)
  run('DELETE FROM pending WHERE sent<?', now() - 86400)
}
export function rows(id, kind, count) {
  return db
    .prepare(
      'SELECT received,body FROM records WHERE unit=? AND kind=? ORDER BY received DESC,id DESC LIMIT ?',
    )
    .all(id, kind, count)
    .map((r) => ({ ...JSON.parse(r.body), received: r.received }))
}
export function save(id, kind, uid, data) {
  const insert = run(
    'INSERT OR IGNORE INTO records(unit,kind,uid,received,body) VALUES(?,?,?,?,?)',
    id,
    kind,
    uid,
    now(),
    JSON.stringify(data),
  )
  return insert.changes === 1
}
