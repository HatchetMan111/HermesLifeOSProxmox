export async function fetchDashboard(days, signal) {
  const res = await fetch(`/api/dashboard-data?days=${encodeURIComponent(days)}&compare_days=7`, {
    signal,
    cache: 'no-store',
    headers: { Accept: 'application/json' },
  })
  if (!res.ok) {
    let detail = ''
    try {
      const body = await res.json()
      detail = body?.detail || body?.error || ''
    } catch {
      /* ignore */
    }
    throw new Error(detail || `HTTP ${res.status}`)
  }
  return res.json()
}
