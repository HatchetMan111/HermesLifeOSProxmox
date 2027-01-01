async function readJson(res) {
  let body = null
  try {
    body = await res.json()
  } catch {
    body = null
  }
  if (!res.ok) {
    const error = new Error(
      body?.detail || body?.error || `Der Server antwortet mit Fehler ${res.status}.`
    )
    error.status = res.status
    error.body = body
    throw error
  }
  return body
}

async function requestJson(url, options = {}) {
  let res
  const { body, ...rest } = options
  try {
    res = await fetch(url, {
      cache: 'no-store',
      headers: {
        Accept: 'application/json',
        ...(body ? { 'Content-Type': 'application/json' } : {}),
        ...(rest.headers || {}),
      },
      ...rest,
      ...(body ? { body } : {}),
    })
  } catch (e) {
    if (e?.name === 'AbortError') throw e
    const error = new Error('Keine Verbindung zum Dashboard. Läuft der Container und bist du im Heimnetz?')
    error.networkError = true
    error.cause = e
    throw error
  }
  return readJson(res)
}

export async function fetchDashboard(days, signal) {
  return requestJson(`/api/dashboard-data?days=${encodeURIComponent(days)}&compare_days=7`, { signal })
}

export async function fetchDay(date, signal) {
  const query = date ? `?date=${encodeURIComponent(date)}` : ''
  return requestJson(`/api/day${query}`, { signal })
}

export async function fetchRecent(days = 30, limit = 15, signal) {
  return requestJson(`/api/recent?days=${encodeURIComponent(days)}&limit=${encodeURIComponent(limit)}`, {
    signal,
  })
}

export async function logEntry(payload, signal) {
  return requestJson('/api/log', { method: 'POST', body: JSON.stringify(payload), signal })
}

export async function deleteEntry(id, signal) {
  return requestJson('/api/delete', { method: 'POST', body: JSON.stringify({ id }), signal })
}

export async function deleteHabit(name, signal) {
  return requestJson('/api/habit/delete', {
    method: 'POST',
    body: JSON.stringify({ name }),
    signal,
  })
}
