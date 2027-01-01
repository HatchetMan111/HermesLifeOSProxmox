import { useEffect, useState } from 'react'
import {
  BatteryIcon,
  IconCheck,
  IconEnergy,
  IconHydration,
  IconMinus,
  IconMood,
  IconPlus,
  IconRefresh,
  IconSleep,
  IconStress,
  MoodFace,
} from './Icons'
import {
  ENERGY_LEVEL_LABELS,
  formatDateNumeric,
  formatNumber,
  moodFaceLevel,
  moodWord,
  shiftDateISO,
  sleepQualityWord,
  stressWord,
} from '../format'

const ENERGY_OPTIONS = [
  { value: 'low', label: 'Niedrig', hint: 'wenig Energie' },
  { value: 'medium', label: 'Mittel', hint: 'geht so' },
  { value: 'high', label: 'Hoch', hint: 'voller Energie' },
]

export default function QuickCheckin({
  day,
  date,
  today,
  loading = false,
  dayError = '',
  saving = '',
  onDateChange,
  onLog,
  onRetry,
}) {
  const [mood, setMood] = useState(7)
  const [stress, setStress] = useState(5)
  const [sleepHours, setSleepHours] = useState('7,5')
  const [sleepQuality, setSleepQuality] = useState(7)
  const [sleepError, setSleepError] = useState('')

  useEffect(() => {
    if (!day) return
    const m = day.metrics || {}
    setMood(m.mood?.last != null ? Math.min(10, Math.max(1, Math.round(Number(m.mood.last)))) : 7)
    setStress(
      m.stress?.last != null ? Math.min(10, Math.max(1, Math.round(Number(m.stress.last)))) : 5
    )
    setSleepHours(
      m.sleep?.last_hours != null ? formatNumber(Number(m.sleep.last_hours), 1) : '7,5'
    )
    setSleepQuality(
      m.sleep?.last_quality != null
        ? Math.min(10, Math.max(1, Math.round(Number(m.sleep.last_quality))))
        : 7
    )
    setSleepError('')
  }, [day])

  if (!today) {
    return (
      <section className="card checkin-card" aria-labelledby="checkin-title">
        <div className="card-head checkin-head">
          <div>
            <h2 id="checkin-title">Heute festhalten</h2>
            <p className="card-sub">Eintragen, was gerade ansteht – der Rest kommt von allein.</p>
          </div>
        </div>
        <div className="checkin-loading" role="status" aria-live="polite">
          <span className="sk sk-line sk-lg" />
          <span className="sk sk-line sk-md" />
          <span className="sk sk-line sk-sm" />
          <span className="sk sk-block sk-short" />
          <span className="sr-only">Tagesdaten werden geladen …</span>
        </div>
      </section>
    )
  }

  const isToday = date === today
  const isYesterday = date === shiftDateISO(today, -1)
  const minDate = shiftDateISO(today, -365)
  const yesterday = shiftDateISO(today, -1)

  if (!day) {
    return (
      <section className="card checkin-card" aria-labelledby="checkin-title">
        <div className="card-head checkin-head">
          <div>
            <h2 id="checkin-title">{isToday ? 'Heute festhalten' : `Nachtrag für ${formatDateNumeric(date)}`}</h2>
            <p className="card-sub">Ein Tippen genügt – deine Übersicht aktualisiert sich sofort.</p>
          </div>
          <DaySwitch
            date={date}
            today={today}
            yesterday={yesterday}
            minDate={minDate}
            isToday={isToday}
            isYesterday={isYesterday}
            onDateChange={onDateChange}
          />
        </div>
        {dayError ? (
          <div className="day-error" role="alert">
            <p>{dayError}</p>
            <button type="button" className="btn-log" onClick={onRetry} disabled={loading}>
              <IconRefresh size={16} /> Erneut laden
            </button>
          </div>
        ) : (
          <div className="checkin-loading" role="status" aria-live="polite">
            <span className="sk sk-line sk-lg" />
            <span className="sk sk-line sk-md" />
            <span className="sk sk-block sk-short" />
            <span className="sr-only">Tagesdaten werden geladen …</span>
          </div>
        )}
      </section>
    )
  }

  const metrics = day.metrics || {}
  const moodMeta = metrics.mood || { count: 0, value: null }
  const stressMeta = metrics.stress || { count: 0, value: null }
  const energyMeta = metrics.energy || { count: 0, level: null }
  const sleepMeta = metrics.sleep || { count: 0, hours: null, quality: null }
  const hydration = metrics.hydration || { total: 0, goal: 8, count: 0 }
  const waterPct = hydration.goal > 0 ? Math.min(100, Math.round((hydration.total / hydration.goal) * 100)) : 0
  const dayWord = isToday ? 'Heute' : 'An diesem Tag'
  const busy = loading || saving !== ''
  const energySelectedLabel = ENERGY_LEVEL_LABELS[energyMeta.level] || ''

  const adjustHours = (delta) => {
    const current = parseFloat(String(sleepHours).replace(',', '.'))
    const base = Number.isFinite(current) ? current : 7.5
    const next = Math.min(16, Math.max(0.5, Math.round((base + delta) * 2) / 2))
    setSleepHours(formatNumber(next, 1))
    setSleepError('')
  }

  const submitSleep = () => {
    const parsed = parseFloat(String(sleepHours).replace(',', '.'))
    if (!Number.isFinite(parsed) || parsed < 0.5 || parsed > 16) {
      setSleepError('Bitte eine Schlafdauer zwischen 0,5 und 16 Stunden eintragen.')
      return
    }
    setSleepError('')
    onLog('sleep', { metric: 'sleep', hours: parsed, quality: sleepQuality, date })
  }

  return (
    <section className="card checkin-card" aria-labelledby="checkin-title" aria-busy={loading}>
      <div className="card-head checkin-head">
        <div>
          <h2 id="checkin-title">{isToday ? 'Heute festhalten' : `Nachtrag für ${formatDateNumeric(date)}`}</h2>
          <p className="card-sub">
            {isToday
              ? 'Ein Tippen genügt – deine Übersicht aktualisiert sich sofort.'
              : 'Trag ein, was du an diesem Tag erlebt hast. Die Auswertung ordnet es dem Tag zu.'}
          </p>
        </div>
        <DaySwitch
          date={date}
          today={today}
          yesterday={yesterday}
          minDate={minDate}
          isToday={isToday}
          isYesterday={isYesterday}
          onDateChange={onDateChange}
        />
      </div>

      <div className="checkin-grid">
        <article
          className={`checkin-tile tile-mood${moodMeta.count ? ' has-value' : ''}`}
          style={{ '--tile-color': '#38bdf8' }}
        >
          <div className="tile-head">
            <span className="tile-icon">
              <IconMood size={19} />
            </span>
            <div className="tile-title">
              <h3>Stimmung</h3>
              <p>
                {moodMeta.count
                  ? `${dayWord} erfasst: Ø ${formatNumber(moodMeta.value, 1)}/10`
                  : 'Noch nicht erfasst'}
              </p>
            </div>
          </div>
          <div className="mood-display">
            <MoodFace level={moodFaceLevel(mood)} size={46} className="mood-face" />
            <div className="mood-readout">
              <strong>{mood}</strong>
              <span>/ 10 · {moodWord(mood)}</span>
            </div>
          </div>
          <label className="sr-only" htmlFor="mood-range">
            Stimmung von 1 bis 10
          </label>
          <input
            id="mood-range"
            className="range-input"
            type="range"
            min="1"
            max="10"
            step="1"
            value={mood}
            disabled={busy}
            onChange={(e) => setMood(Number(e.target.value))}
            style={{ '--pct': `${((mood - 1) / 9) * 100}%`, '--range-color': '#38bdf8' }}
          />
          <div className="range-ends" aria-hidden="true">
            <span>1 · schlecht</span>
            <span>10 · super</span>
          </div>
          <button
            type="button"
            className="btn-log"
            disabled={busy}
            onClick={() => onLog('mood', { metric: 'mood', score: mood, date })}
          >
            {saving === 'mood' ? (
              'Speichert …'
            ) : (
              <>
                <IconCheck size={16} /> Stimmung speichern
              </>
            )}
          </button>
        </article>

        <article
          className={`checkin-tile tile-energy${energyMeta.level ? ' has-value' : ''}`}
          style={{ '--tile-color': '#f59e0b' }}
        >
          <div className="tile-head">
            <span className="tile-icon">
              <IconEnergy size={19} />
            </span>
            <div className="tile-title">
              <h3>Energie</h3>
              <p>{energyMeta.level ? `Gespeichert: ${energySelectedLabel}` : 'Noch nicht erfasst'}</p>
            </div>
          </div>
          <div className="energy-options" role="group" aria-label="Energie-Stufe wählen">
            {ENERGY_OPTIONS.map((opt) => (
              <button
                key={opt.value}
                type="button"
                className={`energy-btn${energyMeta.level === opt.value ? ' is-active' : ''}`}
                aria-pressed={energyMeta.level === opt.value}
                aria-label={`Energie ${opt.label}: ${opt.hint}`}
                disabled={busy}
                onClick={() => onLog('energy', { metric: 'energy', level: opt.value, date })}
              >
                <BatteryIcon level={opt.value} size={22} />
                <span className="energy-label">{opt.label}</span>
                <span className="energy-hint">{opt.hint}</span>
              </button>
            ))}
          </div>
          <p className="tile-hint">
            {saving === 'energy'
              ? 'Speichert …'
              : energyMeta.level
                ? 'Antippen, um die Stufe zu ändern.'
                : 'Tippe auf die Stufe, die am besten passt.'}
          </p>
        </article>

        <article
          className={`checkin-tile tile-hydration${hydration.total > 0 ? ' has-value' : ''}`}
          style={{ '--tile-color': '#2dd4bf' }}
        >
          <div className="tile-head">
            <span className="tile-icon">
              <IconHydration size={19} />
            </span>
            <div className="tile-title">
              <h3>Wasser</h3>
              <p>
                {hydration.total > 0
                  ? `${hydration.total} von ${hydration.goal} Gläsern`
                  : `Tagesziel: ${hydration.goal} Gläser`}
              </p>
            </div>
          </div>
          <div className="water-display">
            <span className="water-count">
              <strong>{hydration.total}</strong>
              <span> / {hydration.goal} Gläser</span>
            </span>
            <span className="water-pct">{waterPct}%</span>
          </div>
          <div
            className="habit-bar water-bar"
            role="progressbar"
            aria-label="Wasserfortschritt"
            aria-valuemin="0"
            aria-valuemax={hydration.goal}
            aria-valuenow={Math.min(hydration.total, hydration.goal)}
          >
            <span style={{ width: `${waterPct}%` }} />
          </div>
          <div className="water-actions">
            <button
              type="button"
              className="btn-log"
              disabled={busy}
              onClick={() => onLog('hydration', { metric: 'hydration', glasses: 1, date })}
            >
              {saving === 'hydration' ? (
                'Speichert …'
              ) : (
                <>
                  <IconPlus size={16} /> 1 Glas
                </>
              )}
            </button>
            <button
              type="button"
              className="btn-log btn-soft"
              disabled={busy}
              onClick={() => onLog('hydration', { metric: 'hydration', glasses: 2, date })}
            >
              <IconPlus size={16} /> 2 Gläser
            </button>
          </div>
          <p className="tile-hint">
            {hydration.total >= hydration.goal && hydration.total > 0
              ? 'Tagesziel erreicht – stark.'
              : hydration.total > 0
                ? `Noch ${hydration.goal - hydration.total} ${hydration.goal - hydration.total === 1 ? 'Glas' : 'Gläser'} bis zum Ziel.`
                : '1 Glas = 250 ml. Einfach bei jedem Glas antippen.'}
          </p>
        </article>

        <article
          className={`checkin-tile tile-stress${stressMeta.count ? ' has-value' : ''}`}
          style={{ '--tile-color': '#fb7185' }}
        >
          <div className="tile-head">
            <span className="tile-icon">
              <IconStress size={19} />
            </span>
            <div className="tile-title">
              <h3>Stress</h3>
              <p>
                {stressMeta.count
                  ? `${dayWord} erfasst: Ø ${formatNumber(stressMeta.value, 1)}/10`
                  : 'Noch nicht erfasst'}
              </p>
            </div>
          </div>
          <div className="range-readout">
            <strong>{stress}</strong>
            <span>/ 10 · {stressWord(stress)}</span>
          </div>
          <label className="sr-only" htmlFor="stress-range">
            Stress-Level von 1 bis 10
          </label>
          <input
            id="stress-range"
            className="range-input"
            type="range"
            min="1"
            max="10"
            step="1"
            value={stress}
            disabled={busy}
            onChange={(e) => setStress(Number(e.target.value))}
            style={{ '--pct': `${((stress - 1) / 9) * 100}%`, '--range-color': '#fb7185' }}
          />
          <div className="range-ends" aria-hidden="true">
            <span>1 · entspannt</span>
            <span>10 · sehr gestresst</span>
          </div>
          <button
            type="button"
            className="btn-log"
            disabled={busy}
            onClick={() => onLog('stress', { metric: 'stress', score: stress, date })}
          >
            {saving === 'stress' ? (
              'Speichert …'
            ) : (
              <>
                <IconCheck size={16} /> Stress speichern
              </>
            )}
          </button>
        </article>

        <article
          className={`checkin-tile tile-sleep${sleepMeta.count ? ' has-value' : ''}`}
          style={{ '--tile-color': '#a78bfa' }}
        >
          <div className="tile-head">
            <span className="tile-icon">
              <IconSleep size={19} />
            </span>
            <div className="tile-title">
              <h3>Schlaf</h3>
              <p>
                {sleepMeta.count
                  ? `${dayWord} erfasst: Ø ${formatNumber(sleepMeta.hours, 1)} h · Erholung ${formatNumber(sleepMeta.quality, 0)}/10`
                  : 'Noch nicht erfasst'}
              </p>
            </div>
          </div>
          <div className="sleep-grid">
            <div className="sleep-field">
              <label className="field-label" htmlFor="sleep-hours">
                Schlafdauer in Stunden
              </label>
              <div className="stepper">
                <button
                  type="button"
                  className="stepper-btn"
                  aria-label="Halbe Stunde weniger Schlaf"
                  disabled={busy}
                  onClick={() => adjustHours(-0.5)}
                >
                  <IconMinus size={17} />
                </button>
                <input
                  id="sleep-hours"
                  className="text-input sleep-hours"
                  type="text"
                  inputMode="decimal"
                  autoComplete="off"
                  value={sleepHours}
                  disabled={busy}
                  aria-invalid={sleepError ? 'true' : 'false'}
                  aria-describedby={sleepError ? 'sleep-hours-error' : undefined}
                  onChange={(e) => {
                    setSleepHours(e.target.value)
                    setSleepError('')
                  }}
                />
                <button
                  type="button"
                  className="stepper-btn"
                  aria-label="Halbe Stunde mehr Schlaf"
                  disabled={busy}
                  onClick={() => adjustHours(0.5)}
                >
                  <IconPlus size={17} />
                </button>
              </div>
              {sleepError ? (
                <p className="field-error" id="sleep-hours-error" role="alert">
                  {sleepError}
                </p>
              ) : null}
            </div>
            <div className="sleep-field">
              <label className="field-label" htmlFor="sleep-quality">
                Erholung: <strong>{sleepQuality}/10 · {sleepQualityWord(sleepQuality)}</strong>
              </label>
              <input
                id="sleep-quality"
                className="range-input"
                type="range"
                min="1"
                max="10"
                step="1"
                value={sleepQuality}
                disabled={busy}
                onChange={(e) => setSleepQuality(Number(e.target.value))}
                style={{ '--pct': `${((sleepQuality - 1) / 9) * 100}%`, '--range-color': '#a78bfa' }}
              />
              <div className="range-ends" aria-hidden="true">
                <span>schlecht</span>
                <span>top</span>
              </div>
            </div>
          </div>
          <button type="button" className="btn-log" disabled={busy} onClick={submitSleep}>
            {saving === 'sleep' ? (
              'Speichert …'
            ) : (
              <>
                <IconCheck size={16} /> Schlaf speichern
              </>
            )}
          </button>
        </article>
      </div>
    </section>
  )
}

function DaySwitch({ date, today, yesterday, minDate, isToday, isYesterday, onDateChange }) {
  return (
    <div className="day-switch" aria-label="Tag für den Eintrag wählen">
      <div className="day-chips" role="group" aria-label="Schnellauswahl Tag">
        <button
          type="button"
          className={isToday ? 'is-active' : ''}
          aria-pressed={isToday}
          onClick={() => onDateChange(today)}
        >
          Heute
        </button>
        <button
          type="button"
          className={isYesterday ? 'is-active' : ''}
          aria-pressed={isYesterday}
          onClick={() => onDateChange(yesterday)}
        >
          Gestern
        </button>
      </div>
      <label className="date-field" htmlFor="checkin-date">
        <span>Anderer Tag</span>
        <input
          id="checkin-date"
          type="date"
          value={date}
          max={today}
          min={minDate}
          onChange={(e) => onDateChange(e.target.value || today)}
        />
      </label>
    </div>
  )
}
