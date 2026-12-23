import { db, invite, validId, run, unit } from './store.mjs'
const [op, id] = process.argv.slice(2)
if (!validId(id))
  throw Error('Expected nova- followed by the 12 hex digits shown by USB state')
if (op === 'invite' && !unit(id)) {
  console.log(invite(id))
} else if (op === 'reissue' && unit(id)?.owner === '') {
  console.log(invite(id))
} else if (op === 'revoke' && unit(id)) {
  run('DELETE FROM invites WHERE device=?', id)
  run('DELETE FROM alerts WHERE unit=?', id)
  run('DELETE FROM pending WHERE unit=?', id)
  run("UPDATE units SET owner='',secret='',active=0,token=NULL WHERE id=?", id)
  console.log('Revoked. Restart service to disconnect the old session.')
} else if (op === 'erase-revoked' && unit(id)?.owner === '') {
  run('DELETE FROM invites WHERE device=?', id)
  run("DELETE FROM units WHERE id=? AND owner=''", id)
  console.log('Removed previously revoked device and history')
} else
  throw Error(
    'Use invite for a new ID, revoke for existing ID, reissue for the same owner, erase-revoked for confirmed data deletion',
  )
db.close()
