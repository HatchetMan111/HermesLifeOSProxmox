// Kleine Offline-Warteschlange für Check-ins: Wenn der Server vorübergehend
// nicht erreichbar ist, bleiben Einträge lokal im Browser und werden beim
// nächsten Online-Signal automatisch nachgesendet (nur Check-in-POSTs).

const OUTBOX_KEY = 'hermes-outbox-v1'

export function readOutbox() {
  try {
    const raw = window.localStorage.getItem(OUTBOX_KEY)
    const parsed = raw ? JSON.parse(raw) : []
    return Array.isArray(parsed) ? parsed.filter((x) => x && typeof x === 'object') : []
  } catch {
    return []
  }
}

function writeOutbox(items) {
  try {
    if (items.length) window.localStorage.setItem(OUTBOX_KEY, JSON.stringify(items))
    else window.localStorage.removeItem(OUTBOX_KEY)
  } catch {
    /* localStorage kann blockiert/voll sein */
  }
}

export function queueLog(payload) {
  const items = readOutbox()
  items.push({ ...payload, _queued_at: Date.now() })
  writeOutbox(items)
  return items.length
}

export function pendingCount() {
  return readOutbox().length
}

export async function flushOutbox(sendFn) {
  const items = readOutbox()
  if (!items.length) return { sent: 0, failed: 0, remaining: 0, last: null }
  let sent = 0
  let failed = 0
  let last = null
  const remaining = []
  for (let i = 0; i < items.length; i += 1) {
    const item = items[i]
    const payload = { ...item }
    delete payload._queued_at
    try {
      last = await sendFn(payload)
      sent += 1
    } catch (e) {
      if (e?.networkError) {
        remaining.push(item, ...items.slice(i + 1))
        break
      }
      // Fachlicher Fehler (z. B. ungültiger Wert): nicht endlos erneut senden.
      failed += 1
    }
  }
  writeOutbox(remaining)
  return { sent, failed, remaining: remaining.length, last }
}
