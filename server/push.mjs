import { readFileSync } from 'node:fs'
import { sign, createPrivateKey } from 'node:crypto'
import { connect } from 'node:http2'
import { one, run, now, unit } from './store.mjs'
const env = process.env
const key = env.APNS_KEY_FILE
  ? createPrivateKey(readFileSync(env.APNS_KEY_FILE))
  : null
export const enabled = !!(key && env.APNS_TEAM && env.APNS_KID)
const messages = {
  armed: 'Автомобиль поставлен под охрану',
  disarmed: 'Автомобиль снят с охраны',
  engine_start: 'Двигатель запущен',
  engine_stop: 'Двигатель остановлен',
  start_failed: 'Не удалось запустить двигатель',
  low_fuel: 'В баке осталось менее 15 % топлива',
  zone_enter: 'Автомобиль въехал в геозону',
  zone_exit: 'Автомобиль выехал из геозоны',
  impact: 'Обнаружен удар',
  tilt: 'Изменился наклон автомобиля',
  motion: 'Обнаружено движение',
  low_voltage: 'Низкое напряжение аккумулятора',
  alarm: 'Сработала сигнализация',
  power_lost: 'Пропало внешнее питание',
  trip_finished: 'Поездка завершена',
  hood: 'Открыт капот',
  trunk: 'Открыт багажник',
  door: 'Открыта дверь',
  offline: 'Модуль потерял связь',
  online: 'Связь с модулем восстановлена',
}
export function alert(id, code) {
  if (!enabled || !Object.hasOwn(messages, code)) return
  const row = unit(id)
  if (!row?.token || JSON.parse(row.muted || '[]').includes(code)) return
  if (
    !one(
      'SELECT id FROM alerts WHERE unit=? AND code=? AND created>?',
      id,
      code,
      now() - 60,
    )
  )
    run('INSERT INTO alerts(unit,code,created) VALUES(?,?,?)', id, code, now())
}
let jwt,
  issued = 0,
  working = false
function bearer() {
  if (!jwt || now() - issued > 2500) {
    issued = now()
    const b = (o) => Buffer.from(JSON.stringify(o)).toString('base64url')
    const s =
      b({ alg: 'ES256', kid: env.APNS_KID }) +
      '.' +
      b({ iss: env.APNS_TEAM, iat: issued })
    jwt =
      s +
      '.' +
      sign('sha256', Buffer.from(s), {
        key,
        dsaEncoding: 'ieee-p1363',
      }).toString('base64url')
  }
  return jwt
}
function send(token, code, open) {
  return new Promise((resolve, reject) => {
    const client = open('https://api.push.apple.com')
    const stop = (err) => {
      client.destroy()
      reject(err)
    }
    client.on('error', stop)
    client.setTimeout(8000, () => stop(Error('timeout')))
    const stream = client.request({
      ':method': 'POST',
      ':path': '/3/device/' + token,
      authorization: 'bearer ' + bearer(),
      'apns-topic': 'com.nova.auto',
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-expiration': String(now() + 300),
      'apns-collapse-id': code,
    })
    stream.on('error', stop)
    stream.on('response', (headers) => {
      resolve(headers[':status'])
      client.close()
    })
    stream.resume()
    stream.end(
      JSON.stringify({
        aps: {
          alert: { title: 'Nova Auto', body: messages[code] },
          sound: 'default',
        },
      }),
    )
  })
}
export async function flush(open = connect) {
  if (!enabled || working) return
  working = true
  try {
    const row = one(
      'SELECT * FROM alerts WHERE next<=? AND created>? ORDER BY id LIMIT 1',
      now(),
      now() - 3600,
    )
    if (!row) return
    const u = unit(row.unit)
    let status = 0
    if (u?.token && !JSON.parse(u.muted || '[]').includes(row.code))
      status = await send(u.token, row.code, open).catch(() => 503)
    if (status === 410)
      run(
        'UPDATE units SET token=NULL WHERE id=? AND token=?',
        row.unit,
        u.token,
      )
    if ([429, 500, 502, 503, 504].includes(status) && row.tries < 5)
      run(
        'UPDATE alerts SET next=?,tries=tries+1 WHERE id=?',
        now() + 15 * 2 ** row.tries,
        row.id,
      )
    else run('DELETE FROM alerts WHERE id=?', row.id)
  } finally {
    working = false
  }
}
