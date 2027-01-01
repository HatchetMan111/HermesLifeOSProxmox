// Metrik-Definitionen, Formatierung und kleine Ableitungen fürs Dashboard.

export const METRIC_ORDER = ['mood', 'energy', 'stress', 'sleep', 'hydration']

export const METRICS = {
  mood: {
    key: 'mood',
    label: 'Stimmung',
    unit: '/10',
    color: '#38bdf8',
    icon: 'mood',
    decimals: 1,
    higherIsBetter: true,
    description: 'Täglicher Durchschnitt deiner Stimmungs-Check-ins (1–10).',
    domain: [1, 10],
  },
  energy: {
    key: 'energy',
    label: 'Energie',
    unit: ' / 3',
    color: '#f59e0b',
    icon: 'energy',
    decimals: 1,
    higherIsBetter: true,
    description: 'Energie-Level des Tages: niedrig (1), mittel (2), hoch (3).',
    domain: [1, 3],
    tickLabels: { 1: 'niedrig', 2: 'mittel', 3: 'hoch' },
  },
  stress: {
    key: 'stress',
    label: 'Stress',
    unit: '/10',
    color: '#fb7185',
    icon: 'stress',
    decimals: 1,
    higherIsBetter: false,
    description: 'Tägliches Stress-Level (1 = ruhig, 10 = sehr gestresst).',
    domain: [1, 10],
  },
  sleep: {
    key: 'sleep',
    label: 'Schlaf',
    unit: ' h',
    color: '#a78bfa',
    icon: 'sleep',
    decimals: 1,
    higherIsBetter: true,
    description: 'Geloggte Schlafdauer pro Nacht in Stunden.',
    domain: [0, 12],
  },
  hydration: {
    key: 'hydration',
    label: 'Wasser',
    unit: ' Gläser',
    color: '#2dd4bf',
    icon: 'hydration',
    decimals: 0,
    higherIsBetter: true,
    description: 'Getrunkene Gläser Wasser pro Tag (1 Glas = 250 ml).',
    domain: [0, 16],
  },
}

export const RANGES = [7, 14, 30, 60, 90]

export const EXTRA_METRIC_LABELS = {
  nutrition: 'Ernährung',
  spending: 'Ausgaben',
  meeting_hours: 'Meeting-Stunden',
  readiness: 'Readiness',
  social_quality: 'Sozialkontakte',
  caffeine: 'Koffein',
  reading_min: 'Lesezeit',
}

export function metricName(key) {
  return METRICS[key]?.label || EXTRA_METRIC_LABELS[key] || String(key || '').replace(/_/g, ' ')
}

export function metricColor(key) {
  return METRICS[key]?.color || 'var(--accent)'
}

export function metricDecimals(key) {
  return METRICS[key]?.decimals ?? 1
}

// ── Zahlen & Datum (de-DE) ──────────────────────────────────────────────────
const nfCache = new Map()
export function formatNumber(value, decimals = 1) {
  if (value == null || value === '' || !Number.isFinite(Number(value))) return '–'
  const d = Math.max(0, Math.min(3, decimals))
  if (!nfCache.has(d)) {
    nfCache.set(d, new Intl.NumberFormat('de-DE', { minimumFractionDigits: d, maximumFractionDigits: d }))
  }
  return nfCache.get(d).format(Number(value))
}

export function formatSigned(value, decimals = 1) {
  if (value == null || !Number.isFinite(Number(value))) return '–'
  const n = Number(value)
  const abs = formatNumber(Math.abs(n), decimals)
  if (n > 0) return `+${abs}`
  if (n < 0) return `−${abs}`
  return abs
}

export function formatValue(key, value) {
  if (value == null || !Number.isFinite(Number(value))) return '–'
  const meta = METRICS[key]
  if (!meta) return formatNumber(value, 1)
  return `${formatNumber(value, meta.decimals)}${meta.unit}`
}

export function parseISODate(iso) {
  const [y, m, d] = String(iso || '').split('-').map(Number)
  return new Date(y || 1970, (m || 1) - 1, d || 1)
}

const shortFmt = new Intl.DateTimeFormat('de-DE', { day: '2-digit', month: 'short' })
const longFmt = new Intl.DateTimeFormat('de-DE', { weekday: 'short', day: '2-digit', month: 'short', year: 'numeric' })

export function formatDateShort(iso) {
  const d = parseISODate(iso)
  return shortFmt.format(d).replace(/\./g, '')
}

export function formatDateLong(iso) {
  return longFmt.format(parseISODate(iso))
}

// ── Statistik ───────────────────────────────────────────────────────────────
export function computeStats(values) {
  const nums = (values || [])
    .filter((v) => v != null && v !== '' && Number.isFinite(Number(v)))
    .map(Number)
  if (!nums.length) return { avg: null, min: null, max: null, count: 0 }
  return {
    avg: nums.reduce((a, b) => a + b, 0) / nums.length,
    min: Math.min(...nums),
    max: Math.max(...nums),
    count: nums.length,
  }
}

// Die Aligned-Serie kommt vom Backend (gleiche Quelle, korrekt an dates
// ausgerichtet). Falls sie fehlt, wird nur übernommen, was längenmäßig passt.
export function buildAligned(data) {
  if (!data) return null
  const a = data.aligned
  if (a && Array.isArray(a.dates) && a.series) {
    return { dates: a.dates, series: a.series }
  }
  const dates = Array.isArray(data.dates) ? data.dates : []
  const series = {}
  for (const m of METRIC_ORDER) {
    const vals = data.per_metric?.[m]
    series[m] = Array.isArray(vals) && vals.length === dates.length ? vals : []
  }
  return { dates, series }
}

export function hasAnyData(dates, series) {
  if (!dates?.length) return false
  return METRIC_ORDER.some((m) => (series?.[m] || []).some((v) => v != null))
}

// ── Muster-Trends (Upstream liefert englische Prefix-Strings) ──────────────
const TREND_MAP = {
  mood: { strong: 'Stark', steady: 'Stabil', challenging: 'Herausfordernd' },
  sleep: { 'well-rested': 'Gut erholt', 'slightly short': 'Etwas kurz', 'sleep-deprived': 'Schlafdefizit' },
  hydration: { 'well hydrated': 'Gut hydriert', 'slightly low': 'Etwas wenig', dehydrated: 'Zu wenig' },
  stress: { 'low stress': 'Niedrig', 'moderate stress': 'Mittel', 'high stress': 'Hoch' },
  energy: { 'mostly high': 'Meist hoch', 'running low lately': 'Zuletzt niedrig', mixed: 'Wechselhaft' },
}

export function translateTrend(metric, raw) {
  if (!raw) return ''
  const text = String(raw).trim()
  const m = text.match(/^(.*?)\s*\(avg\s+([0-9.,]+)\s*([^)]*)\)\s*$/)
  const prefix = (m ? m[1] : text).trim()
  const avg = m ? m[2].replace('.', ',') : null
  const map = TREND_MAP[metric] || {}
  const de = map[prefix] || prefix
  if (avg == null) return de
  if (metric === 'sleep') return `${de} · Ø ${avg} h`
  if (metric === 'hydration') return `${de} · Ø ${avg} Gläser`
  return `${de} · Ø ${avg}/10`
}

// ── Korrelationen ───────────────────────────────────────────────────────────
export function strengthDE(strength) {
  return { strong: 'stark', moderate: 'moderat', weak: 'schwach' }[strength] || 'schwach'
}

export function correlationSentence(c, lagged = false) {
  const a = metricName(c.metric_a)
  const b = metricName(c.metric_b)
  const dir = c.direction === 'negative' ? 'negativ' : 'positiv'
  const strength = strengthDE(c.strength)
  if (lagged && c.lag_days) {
    return `${a} und ${b} (${c.lag_days} ${c.lag_days === 1 ? 'Tag' : 'Tage'} versetzt) hängen ${strength} ${dir} zusammen.`
  }
  return `${a} und ${b} hängen ${strength} ${dir} zusammen.`
}

// Dedupliziert spiegelsymmetrische Lagged-Paare (A→B / B→A mit gleichem r).
export function dedupeLagged(list) {
  const out = []
  const seen = new Set()
  for (const c of list || []) {
    const pair = [c.metric_a, c.metric_b].sort().join('|')
    const key = `${pair}|${c.lag_days}|${Number(c.r).toFixed(3)}`
    if (seen.has(key)) continue
    seen.add(key)
    out.push(c)
  }
  return out
}


// ── Datum & Tageshelfer ─────────────────────────────────────────────────────
export function todayISO() {
  const d = new Date()
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

export function shiftDateISO(iso, days) {
  const d = parseISODate(iso)
  d.setDate(d.getDate() + days)
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

export function formatDateNumeric(iso) {
  const [y, m, d] = String(iso || '').split('-')
  if (!y || !m || !d) return String(iso || '')
  return `${d}.${m}.${y}`
}

export function formatTime(ts) {
  if (!ts) return ''
  const d = new Date(ts)
  if (Number.isNaN(d.getTime())) return ''
  return new Intl.DateTimeFormat('de-DE', { hour: '2-digit', minute: '2-digit' }).format(d)
}

export function dayLabel(iso, today) {
  if (!iso) return ''
  if (iso === today) return 'Heute'
  const yesterday = today ? shiftDateISO(today, -1) : ''
  if (iso === yesterday) return 'Gestern'
  return formatDateLong(iso)
}

// ── Skalen-Texte für den Check-in ───────────────────────────────────────────
export function moodWord(value) {
  const n = Number(value)
  if (n <= 2) return 'sehr schlecht'
  if (n <= 4) return 'eher schlecht'
  if (n <= 6) return 'geht so'
  if (n <= 8) return 'gut'
  return 'super'
}

export function moodFaceLevel(value) {
  const n = Number(value)
  if (n <= 2) return 1
  if (n <= 4) return 2
  if (n <= 6) return 3
  if (n <= 8) return 4
  return 5
}

export function stressWord(value) {
  const n = Number(value)
  if (n <= 2) return 'entspannt'
  if (n <= 4) return 'ruhig'
  if (n <= 6) return 'mittel'
  if (n <= 8) return 'angespannt'
  return 'sehr gestresst'
}

export function sleepQualityWord(value) {
  const n = Number(value)
  if (n <= 3) return 'schlecht erholt'
  if (n <= 6) return 'mittel erholt'
  if (n <= 8) return 'gut erholt'
  return 'top erholt'
}

export const ENERGY_LEVEL_LABELS = {
  low: 'Niedrig',
  medium: 'Mittel',
  high: 'Hoch',
}
