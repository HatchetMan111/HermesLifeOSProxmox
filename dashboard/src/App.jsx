import { useCallback, useEffect, useRef, useState } from 'react'
import {
  deleteEntry,
  deleteHabit,
  fetchDashboard,
  fetchDay,
  fetchRecent,
  logEntry,
} from './api'
import { flushOutbox, pendingCount, queueLog } from './offline'
import {
  METRICS,
  METRIC_ORDER,
  RANGES,
  buildAligned,
  computeStats,
  formatDateLong,
  formatNumber,
  formatValue,
  hasAnyData,
} from './format'
import {
  IconInfo,
  IconMoon,
  IconRefresh,
  IconSun,
  IconWifiOff,
  LogoMark,
} from './components/Icons'
import QuickCheckin from './components/QuickCheckin'
import Welcome from './components/Welcome'
import RecentEntries from './components/RecentEntries'
import StatCard from './components/StatCard'
import LineChart from './components/LineChart'
import RetrospectiveCard from './components/RetrospectiveCard'
import HabitsCard from './components/HabitsCard'
import Correlations from './components/Correlations'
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

  const [dayDate, setDayDate] = useState('')
  const [serverToday, setServerToday] = useState('')
  const [day, setDay] = useState(null)
  const [dayBusy, setDayBusy] = useState(false)
  const [dayError, setDayError] = useState('')
  const [recent, setRecent] = useState([])
  const [saving, setSaving] = useState('')
  const [toast, setToast] = useState(null)
  const [offline, setOffline] = useState(
    typeof navigator !== 'undefined' && navigator.onLine === false
  )
  const [pending, setPending] = useState(0)

  const dashboardAbort = useRef(null)
  const dayAbort = useRef(null)
  const toastTimer = useRef(null)
  const savingRef = useRef('')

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

  useEffect(
    () => () => {
      if (toastTimer.current) clearTimeout(toastTimer.current)
    },
    []
  )

  const showToast = useCallback((message, tone = 'success') => {
    if (!message) return
    setToast({ message, tone, id: Date.now() })
    if (toastTimer.current) clearTimeout(toastTimer.current)
    toastTimer.current = setTimeout(() => setToast(null), tone === 'error' ? 5500 : 4000)
  }, [])

  const loadDashboard = useCallback(async (range, { silent = false } = {}) => {
    if (dashboardAbort.current) dashboardAbort.current.abort()
    const ctrl = new AbortController()
    dashboardAbort.current = ctrl
    setBusy(true)
    setError('')
    try {
      const json = await fetchDashboard(range, ctrl.signal)
      if (ctrl.signal.aborted) return
      setData(json)
      setUpdatedAt(new Date())
    } catch (e) {
      if (e?.name === 'AbortError') return
      setError(e?.message || 'Unbekannter Fehler')
      if (silent) showToast(e?.message || 'Aktualisierung fehlgeschlagen.', 'error')
    } finally {
      if (!ctrl.signal.aborted) setBusy(false)
    }
  }, [showToast])

  const loadDay = useCallback(async (dateStr, { silent = false } = {}) => {
    if (dayAbort.current) dayAbort.current.abort()
    const ctrl = new AbortController()
    dayAbort.current = ctrl
    if (!silent) setDayBusy(true)
    setDayError('')
    try {
      const res = await fetchDay(dateStr, ctrl.signal)
      if (ctrl.signal.aborted) return
      setDay(res)
      if (!dateStr) {
        setServerToday(res.today)
        setDayDate(res.today)
      }
    } catch (e) {
      if (e?.name === 'AbortError') return
      setDayError(e?.message || 'Tagesdaten konnten nicht geladen werden.')
    } finally {
      if (!ctrl.signal.aborted) setDayBusy(false)
    }
  }, [])

  const loadRecent = useCallback(async () => {
    try {
      const res = await fetchRecent(30, 15)
      setRecent(Array.isArray(res?.items) ? res.items : [])
    } catch {
      /* Der Verlauf ist ergänzend; Fehler zeigt bereits das Dashboard-Banner. */
    }
  }, [])

  const refreshAll = useCallback(() => {
    loadDashboard(days, { silent: Boolean(data) })
    loadDay(dayDate, { silent: true })
    loadRecent()
  }, [days, dayDate, data, loadDashboard, loadDay, loadRecent])

  useEffect(() => {
    loadDashboard(days)
  }, [days, loadDashboard])

  useEffect(() => {
    loadDay('')
    loadRecent()
    setPending(pendingCount())
  }, [loadDay, loadRecent])

  const flushQueue = useCallback(async () => {
    if (!pendingCount() || savingRef.current) return
    savingRef.current = 'outbox'
    setSaving('outbox')
    try {
      const result = await flushOutbox((payload) => logEntry(payload))
      setPending(result.remaining)
      if (result.sent > 0) {
        showToast(
          `${result.sent} ${result.sent === 1 ? 'Eintrag' : 'Einträge'} nachgesendet.`,
          'success'
        )
        await Promise.all([
          loadDashboard(days, { silent: true }),
          loadDay(dayDate || '', { silent: true }),
          loadRecent(),
        ])
      }
      if (result.failed > 0) {
        showToast(
          `${result.failed} ${result.failed === 1 ? 'Eintrag konnte' : 'Einträge konnten'} nicht gesendet werden.`,
          'error'
        )
      }
    } finally {
      savingRef.current = ''
      setSaving('')
    }
  }, [days, dayDate, loadDashboard, loadDay, loadRecent, showToast])

  useEffect(() => {
    const goOnline = () => {
      setOffline(false)
      flushQueue()
    }
    const goOffline = () => setOffline(true)
    window.addEventListener('online', goOnline)
    window.addEventListener('offline', goOffline)
    if (typeof navigator !== 'undefined' && navigator.onLine && pendingCount()) {
      flushQueue()
    }
    return () => {
      window.removeEventListener('online', goOnline)
      window.removeEventListener('offline', goOffline)
    }
  }, [flushQueue])

  useEffect(() => {
    if (!data) return
    const s = buildAligned(data)?.series || {}
    if ((s[selected] || []).some((v) => v != null)) return
    const next = METRIC_ORDER.find((m) => (s[m] || []).some((v) => v != null))
    if (next) setSelected(next)
  }, [data, selected])

  const handleDateChange = useCallback(
    (nextDate) => {
      if (!nextDate || nextDate === dayDate) return
      setDayDate(nextDate)
      setDay(null)
      setDayError('')
      loadDay(nextDate)
    },
    [dayDate, loadDay]
  )

  const handleLog = useCallback(
    async (metric, payload) => {
      if (savingRef.current) return false
      const fullPayload = { ...payload, date: payload.date || dayDate }
      const key = metric === 'habit' ? `habit:${fullPayload.habit_name}` : metric
      savingRef.current = key
      setSaving(key)
      try {
        const res = await logEntry(fullPayload)
        if (res.day) setDay(res.day)
        if (res.recent) setRecent(res.recent)
        setDayError('')
        setOffline(false)
        showToast(res.message || 'Gespeichert.', 'success')
        loadDashboard(days, { silent: true })
        return true
      } catch (e) {
        if (e?.networkError) {
          const count = queueLog(fullPayload)
          setPending(count)
          setOffline(true)
          showToast(
            'Offline gespeichert – der Eintrag wird automatisch nachgesendet, sobald du wieder online bist.',
            'warn'
          )
          return true
        }
        showToast(e?.message || 'Speichern fehlgeschlagen.', 'error')
        return false
      } finally {
        savingRef.current = ''
        setSaving('')
      }
    },
    [dayDate, days, loadDashboard, showToast]
  )

  const handleDelete = useCallback(
    async (id) => {
      if (savingRef.current) return false
      savingRef.current = `delete:${id}`
      setSaving(`delete:${id}`)
      try {
        await deleteEntry(id)
        showToast('Eintrag gelöscht.', 'success')
        await Promise.all([
          loadDay(dayDate, { silent: true }),
          loadRecent(),
          loadDashboard(days, { silent: true }),
        ])
        return true
      } catch (e) {
        showToast(
          e?.networkError ? 'Keine Verbindung – Löschen gerade nicht möglich.' : e?.message || 'Löschen fehlgeschlagen.',
          'error'
        )
        return false
      } finally {
        savingRef.current = ''
        setSaving('')
      }
    },
    [dayDate, days, loadDashboard, loadDay, loadRecent, showToast]
  )

  const handleHabitDelete = useCallback(
    async (name) => {
      if (savingRef.current) return false
      savingRef.current = `habit:${name}`
      setSaving(`habit:${name}`)
      try {
        await deleteHabit(name)
        showToast('Gewohnheit entfernt.', 'success')
        await Promise.all([
          loadDay(dayDate, { silent: true }),
          loadDashboard(days, { silent: true }),
        ])
        return true
      } catch (e) {
        showToast(e?.message || 'Gewohnheit konnte nicht entfernt werden.', 'error')
        return false
      } finally {
        savingRef.current = ''
        setSaving('')
      }
    },
    [dayDate, days, loadDashboard, loadDay, showToast]
  )

  const aligned = buildAligned(data)
  const dates = aligned?.dates || []
  const series = aligned?.series || {}
  const hasData = hasAnyData(dates, series)
  const meta = METRICS[selected] || METRICS.mood
  const selectedValues = series[selected] || []
  const selectedStats = computeStats(selectedValues)
  const entryCount = aligned?.entry_count ?? data?.entry_count ?? 0
  const profile = data?.profile || 'default'
  const updatedLabel = updatedAt ? ` · Stand ${timeFmt.format(updatedAt)} Uhr` : ''
  const showSkeleton = busy && !data
  const heroDate = day?.date || dayDate
  const heroIsToday = !serverToday || heroDate === serverToday
  const eyebrowText = heroDate
    ? heroIsToday
      ? formatDateLong(heroDate)
      : `Rückblick · ${formatDateLong(heroDate)}`
    : 'Dein Überblick'
  const totalEntries = day?.total_entries
  const habits = day?.habits || data?.habits || []

  return (
    <div className="app">
      <header className="topbar">
        <div className="topbar-inner container">
          <div className="brand">
            <LogoMark />
            <div className="brand-text">
              <span className="brand-name">Hermes Life OS</span>
              <span className="brand-sub">Dein Wohlfühl-Cockpit</span>
            </div>
          </div>
          <div className="topbar-actions">
            <span
              className="pill-local"
              title="Alle Einträge bleiben lokal in deinem Container – kein Konto, keine Cloud."
            >
              <span className="pulse-dot" aria-hidden="true" />
              Lokal · privat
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
              onClick={refreshAll}
              disabled={busy || dayBusy}
              aria-label="Daten aktualisieren"
            >
              <IconRefresh size={18} className={busy || dayBusy ? 'spin' : ''} />
              <span className="btn-refresh-label">{busy || dayBusy ? 'Lädt …' : 'Aktualisieren'}</span>
            </button>
          </div>
        </div>
      </header>

      <main className="container main" aria-busy={busy || dayBusy}>
        {offline || pending > 0 ? (
          <div className="offline-banner" role="status">
            <IconWifiOff size={18} />
            <span>
              {offline
                ? 'Du bist offline. Zuletzt geladene Daten bleiben sichtbar; neue Einträge werden lokal vorgemerkt und automatisch nachgesendet.'
                : `${pending} ${pending === 1 ? 'Eintrag wartet' : 'Einträge warten'} auf das Nachsenden.`}
            </span>
            {offline && pending > 0 ? (
              <strong>
                {pending} {pending === 1 ? 'Eintrag vorgemerkt' : 'Einträge vorgemerkt'}
              </strong>
            ) : null}
            {!offline && pending > 0 ? (
              <button type="button" onClick={flushQueue} disabled={saving === 'outbox'}>
                {saving === 'outbox' ? 'Sendet …' : 'Jetzt senden'}
              </button>
            ) : null}
          </div>
        ) : null}

        <section className="hero">
          <div className="hero-copy">
            <p className="eyebrow">{eyebrowText}</p>
            <h1>
              {heroIsToday ? (
                <>
                  Wie geht&apos;s dir <em>heute?</em>
                </>
              ) : (
                <>
                  Dein Tag <em>im Rückblick.</em>
                </>
              )}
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
            <span className="range-label" id="range-label">Zeitraum der Auswertung</span>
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
            <button type="button" onClick={() => loadDashboard(days, { silent: true })}>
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
            <button type="button" className="btn-refresh btn-primary" onClick={() => loadDashboard(days)}>
              <IconRefresh size={18} /> Erneut versuchen
            </button>
          </section>
        ) : null}

        {data ? (
          <>
            <QuickCheckin
              day={day}
              date={dayDate}
              today={serverToday}
              loading={dayBusy}
              dayError={dayError}
              saving={saving}
              onDateChange={handleDateChange}
              onLog={handleLog}
              onRetry={() => loadDay(dayDate)}
            />

            {!hasData && day ? (
              <Welcome totalEntries={totalEntries ?? 0} days={days} onRange={setDays} />
            ) : null}

            {hasData ? (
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
                  <HabitsCard
                    habits={habits}
                    today={serverToday}
                    date={dayDate}
                    saving={saving}
                    onCheckin={(name) => handleLog('habit', { metric: 'habit', habit_name: name, date: dayDate })}
                    onDelete={handleHabitDelete}
                  />
                </div>

                <Correlations
                  correlations={data.correlations || []}
                  laggedCorrelations={data.lagged_correlations || []}
                  patterns={data.patterns || {}}
                />
              </>
            ) : (
              <HabitsCard
                habits={habits}
                today={serverToday}
                date={dayDate}
                saving={saving}
                onCheckin={(name) => handleLog('habit', { metric: 'habit', habit_name: name, date: dayDate })}
                onDelete={handleHabitDelete}
              />
            )}

            <RecentEntries
              items={recent}
              today={serverToday}
              onDelete={handleDelete}
              deleting={saving.startsWith('delete:') ? saving.slice('delete:'.length) : ''}
            />
          </>
        ) : null}

        <footer className="footer">
          <span>Deine Daten bleiben in deinem Container</span>
          <span className="footer-dot" aria-hidden="true">·</span>
          <span>Kein Konto, keine Cloud</span>
          <span className="footer-dot" aria-hidden="true">·</span>
          <span>Hermes Life OS</span>
        </footer>
      </main>

      {toast ? (
        <div className={`toast is-${toast.tone}`} role="status" aria-live="polite" key={toast.id}>
          <span className="toast-dot" aria-hidden="true" />
          <span>{toast.message}</span>
        </div>
      ) : null}
    </div>
  )
}
