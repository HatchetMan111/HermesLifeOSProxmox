import { useCallback, useEffect, useRef, useState } from 'react'
import { fetchDashboard } from './api'
import {
  METRICS,
  METRIC_ORDER,
  RANGES,
  buildAligned,
  computeStats,
  formatNumber,
  formatValue,
  hasAnyData,
} from './format'
import {
  IconInfo,
  IconMoon,
  IconRefresh,
  IconSun,
  LogoMark,
} from './components/Icons'
import StatCard from './components/StatCard'
import LineChart from './components/LineChart'
import RetrospectiveCard from './components/RetrospectiveCard'
import HabitsCard from './components/HabitsCard'
import Correlations from './components/Correlations'
import EmptyState from './components/EmptyState'
import Skeleton from './components/Skeleton'

const timeFmt = new Intl.DateTimeFormat('de-DE', { hour: '2-digit', minute: '2-digit' })

function initialTheme() {
  try {
    const saved = window.localStorage.getItem('hermes-theme')
    if (saved === 'light' || saved === 'dark') return saved
  } catch {
    /* localStorage kann blockiert sein */
  }
  if (typeof window.matchMedia === 'function' && window.matchMedia('(prefers-color-scheme: light)').matches) {
    return 'light'
  }
  return 'dark'
}

export default function App() {
  const [theme, setTheme] = useState(initialTheme)
  const [days, setDays] = useState(30)
  const [data, setData] = useState(null)
  const [busy, setBusy] = useState(true)
  const [error, setError] = useState('')
  const [updatedAt, setUpdatedAt] = useState(null)
  const [selected, setSelected] = useState('mood')
  const abortRef = useRef(null)

  useEffect(() => {
    document.documentElement.dataset.theme = theme
    const meta = document.querySelector('meta[name="theme-color"]')
    if (meta) meta.setAttribute('content', theme === 'light' ? '#f6f4ef' : '#0a0e13')
    try {
      window.localStorage.setItem('hermes-theme', theme)
    } catch {
      /* ignore */
    }
  }, [theme])

  const load = useCallback(async (range, { silent = false } = {}) => {
    if (abortRef.current) abortRef.current.abort()
    const ctrl = new AbortController()
    abortRef.current = ctrl
    if (!silent) setBusy(true)
    setError('')
    try {
      const json = await fetchDashboard(range, ctrl.signal)
      if (ctrl.signal.aborted) return
      setData(json)
      setUpdatedAt(new Date())
    } catch (e) {
      if (e?.name === 'AbortError') return
      setError(e?.message || 'Unbekannter Fehler')
    } finally {
      if (!ctrl.signal.aborted) setBusy(false)
    }
  }, [])

  useEffect(() => {
    load(days)
    return () => abortRef.current?.abort()
  }, [days, load])

  const aligned = buildAligned(data)
  const dates = aligned?.dates || []
  const series = aligned?.series || {}
  const hasData = hasAnyData(dates, series)

  // Wenn die aktuell gewählte Metrik leer ist, auf die erste mit Daten wechseln.
  useEffect(() => {
    if (!data) return
    const s = buildAligned(data)?.series || {}
    if ((s[selected] || []).some((v) => v != null)) return
    const next = METRIC_ORDER.find((m) => (s[m] || []).some((v) => v != null))
    if (next) setSelected(next)
  }, [data, selected])

  const meta = METRICS[selected] || METRICS.mood
  const selectedValues = series[selected] || []
  const selectedStats = computeStats(selectedValues)
  const entryCount = aligned?.entry_count ?? data?.entry_count ?? 0
  const profile = data?.profile || 'default'
  const updatedLabel = updatedAt ? ` · Stand ${timeFmt.format(updatedAt)} Uhr` : ''
  const showSkeleton = busy && !data

  return (
    <div className="app">
      <header className="topbar">
        <div className="topbar-inner container">
          <div className="brand">
            <LogoMark />
            <div className="brand-text">
              <span className="brand-name">Hermes Life OS</span>
              <span className="brand-sub">Persönliches Betriebssystem</span>
            </div>
          </div>
          <div className="topbar-actions">
            <span className="pill-local" title="Alle Daten bleiben lokal in deinem Container">
              <span className="pulse-dot" aria-hidden="true" />
              Lokal · read-only
            </span>
            <button
              type="button"
              className="icon-btn"
              aria-label={theme === 'dark' ? 'Zu hellem Design wechseln' : 'Zu dunklem Design wechseln'}
              title={theme === 'dark' ? 'Helles Design' : 'Dunkles Design'}
              onClick={() => setTheme((t) => (t === 'dark' ? 'light' : 'dark'))}
            >
              {theme === 'dark' ? <IconSun size={19} /> : <IconMoon size={19} />}
            </button>
            <button
              type="button"
              className="btn-refresh"
              onClick={() => load(days, { silent: true })}
              disabled={busy}
              aria-label="Daten aktualisieren"
            >
              <IconRefresh size={18} className={busy ? 'spin' : ''} />
              <span className="btn-refresh-label">{busy ? 'Lädt …' : 'Aktualisieren'}</span>
            </button>
          </div>
        </div>
      </header>

      <main className="container main" aria-busy={busy}>
        <section className="hero">
          <div className="hero-copy">
            <p className="eyebrow">Dein Überblick</p>
            <h1>
              Dein Leben, <em>auf einen Blick.</em>
            </h1>
            <p className="hero-sub">
              Profil <strong>{profile}</strong>
              {data ? (
                <>
                  {' '}· {entryCount} {entryCount === 1 ? 'Eintrag' : 'Einträge'} in den letzten {days === 1 ? 'Tag' : `${days} Tagen`}
                  {updatedLabel}
                </>
              ) : null}
            </p>
          </div>
          <div className="range-wrap">
            <span className="range-label" id="range-label">Zeitraum</span>
            <div className="segmented" role="group" aria-labelledby="range-label">
              {RANGES.map((r) => (
                <button
                  key={r}
                  type="button"
                  className={r === days ? 'is-active' : ''}
                  aria-pressed={r === days}
                  aria-label={`${r} Tage`}
                  onClick={() => setDays(r)}
                >
                  {r} T
                </button>
              ))}
            </div>
          </div>
        </section>

        {error && data ? (
          <div className="error-banner" role="alert">
            <IconInfo size={18} />
            <span>Aktualisierung fehlgeschlagen: {error}</span>
            <button type="button" onClick={() => load(days, { silent: true })}>
              Erneut versuchen
            </button>
          </div>
        ) : null}

        {showSkeleton ? <Skeleton /> : null}

        {!showSkeleton && !data && error ? (
          <section className="card error-state" role="alert">
            <span className="error-icon">
              <IconInfo size={26} />
            </span>
            <h2>Dashboard nicht erreichbar</h2>
            <p>{error}</p>
            <p className="error-hint">
              Prüfe im Container, ob <code>hermes-life-os-dashboard</code> und <code>hermes-life-os-web</code> laufen.
            </p>
            <button type="button" className="btn-refresh btn-primary" onClick={() => load(days)}>
              <IconRefresh size={18} /> Erneut versuchen
            </button>
          </section>
        ) : null}

        {data && !hasData ? <EmptyState onRefresh={() => load(days, { silent: true })} refreshing={busy} /> : null}

        {data && hasData ? (
          <>
            <section className="metrics-grid" aria-label="Kennzahlen im Zeitraum">
              {METRIC_ORDER.map((key) => (
                <StatCard
                  key={key}
                  metricKey={key}
                  meta={METRICS[key]}
                  values={series[key] || []}
                  selected={selected === key}
                  onSelect={setSelected}
                  days={days}
                />
              ))}
            </section>

            <section className="card chart-card" aria-labelledby="chart-title">
              <div className="card-head chart-head">
                <div>
                  <h2 id="chart-title">
                    Verlauf <span className="h2-accent" style={{ color: meta.color }}>{meta.label}</span>
                  </h2>
                  <p className="card-sub">{meta.description}</p>
                </div>
                <div className="chart-stats" aria-label="Kennzahlen der gewählten Metrik">
                  <span><em>Ø</em> {selectedStats.count ? `${formatNumber(selectedStats.avg, meta.decimals)}${meta.unit}` : '–'}</span>
                  <span><em>Min</em> {selectedStats.count ? formatValue(selected, selectedStats.min) : '–'}</span>
                  <span><em>Max</em> {selectedStats.count ? formatValue(selected, selectedStats.max) : '–'}</span>
                </div>
              </div>
              <LineChart
                key={`${selected}-${days}`}
                dates={dates}
                values={selectedValues}
                meta={{ ...meta, key: selected }}
              />
              <p className="chart-hint">
                Karte oben antippen, um die Metrik zu wechseln · Zeiger über das Diagramm für Tageswerte.
              </p>
            </section>

            <div className="two-col">
              <RetrospectiveCard retrospective={data.retrospective || {}} compareDays={data.compare_days || 7} />
              <HabitsCard habits={data.habits || []} />
            </div>

            <Correlations
              correlations={data.correlations || []}
              laggedCorrelations={data.lagged_correlations || []}
              patterns={data.patterns || {}}
            />
          </>
        ) : null}

        <footer className="footer">
          <span>Alle Daten bleiben lokal in deinem Container</span>
          <span className="footer-dot" aria-hidden="true">·</span>
          <span>Read-only Dashboard</span>
          <span className="footer-dot" aria-hidden="true">·</span>
          <span>Hermes Life OS</span>
        </footer>
      </main>
    </div>
  )
}
