import { useState } from 'react'
import { IconCheck, IconChat, IconCopy, IconLink, IconRefresh, IconScale, IconSpark, IconTerminal, IconTrend } from './Icons'

async function copyText(text) {
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text)
      return true
    }
  } catch {
    /* fall through to legacy path */
  }
  try {
    const ta = document.createElement('textarea')
    ta.value = text
    ta.setAttribute('readonly', '')
    ta.style.position = 'fixed'
    ta.style.top = '-1000px'
    ta.style.opacity = '0'
    document.body.appendChild(ta)
    ta.select()
    const ok = document.execCommand('copy')
    document.body.removeChild(ta)
    return ok
  } catch {
    return false
  }
}

function CopyButton({ text, label = 'Befehl kopieren' }) {
  const [copied, setCopied] = useState(false)
  return (
    <button
      type="button"
      className={`copy-btn${copied ? ' is-copied' : ''}`}
      aria-label={copied ? 'Kopiert' : label}
      title={copied ? 'Kopiert!' : label}
      onClick={async () => {
        const ok = await copyText(text)
        if (ok) {
          setCopied(true)
          window.setTimeout(() => setCopied(false), 1800)
        }
      }}
    >
      {copied ? <IconCheck size={16} /> : <IconCopy size={16} />}
      <span>{copied ? 'Kopiert' : 'Kopieren'}</span>
    </button>
  )
}

function CommandRow({ command }) {
  return (
    <div className="cmd-row">
      <code>{command}</code>
      <CopyButton text={command} />
    </div>
  )
}

function OrbitArt() {
  return (
    <svg className="orbit-art" viewBox="0 0 260 260" role="img" aria-label="Fünf Lebensdimensionen kreisen um dein Zentrum">
      <defs>
        <radialGradient id="orbit-core" cx="50%" cy="50%" r="50%">
          <stop offset="0%" stopColor="#34d399" stopOpacity="0.95" />
          <stop offset="100%" stopColor="#38bdf8" stopOpacity="0.15" />
        </radialGradient>
      </defs>
      <circle cx="130" cy="130" r="104" className="orbit-ring" />
      <circle cx="130" cy="130" r="76" className="orbit-ring" opacity="0.7" />
      <circle cx="130" cy="130" r="48" className="orbit-ring" opacity="0.5" />
      <circle cx="130" cy="130" r="18" fill="url(#orbit-core)" />
      <circle cx="130" cy="130" r="6" fill="#0b1118" opacity="0.7" />

      <g className="orbit-dot">
        <circle cx="130" cy="26" r="8" fill="#38bdf8" />
      </g>
      <g className="orbit-dot" style={{ animationDelay: '-3s' }}>
        <circle cx="214" cy="186" r="8" fill="#2dd4bf" />
      </g>
      <g className="orbit-dot" style={{ animationDelay: '-6s' }}>
        <circle cx="46" cy="186" r="8" fill="#a78bfa" />
      </g>
      <circle cx="62" cy="84" r="6.5" fill="#fb7185" />
      <circle cx="204" cy="76" r="6.5" fill="#f59e0b" />
    </svg>
  )
}

const FEATURES = [
  {
    icon: IconTrend,
    color: '#38bdf8',
    title: 'Verlauf',
    text: 'Interaktive Kurven für Stimmung, Energie, Stress, Schlaf und Hydration – Tag für Tag.',
  },
  {
    icon: IconScale,
    color: '#a78bfa',
    title: 'Woche im Vergleich',
    text: 'Sieh auf einen Blick, ob Schlaf, Stress & Co. besser oder schlechter wurden.',
  },
  {
    icon: IconLink,
    color: '#34d399',
    title: 'Zusammenhänge',
    text: 'Erkannte Korrelationen zwischen deinen Messwerten – auch mit zeitlichem Versatz.',
  },
  {
    icon: IconSpark,
    color: '#fbbf24',
    title: 'Gewohnheiten',
    text: 'Aktuelle Serien, Bestwerte und Muster der letzten zwei Wochen.',
  },
]

export default function EmptyState({ onRefresh, refreshing }) {
  return (
    <div className="empty-wrap">
      <section className="empty-hero card">
        <div className="empty-art">
          <OrbitArt />
        </div>
        <div className="empty-copy">
          <span className="eyebrow">Noch keine Einträge</span>
          <h2>Dein Tag beginnt mit dem ersten Wert.</h2>
          <p>
            Hermes Life OS speichert alles lokal in deinem Container. Sobald du Stimmung, Schlaf, Stress oder
            Hydration loggst, erscheinen hier Verlauf, Wochenvergleich und Zusammenhänge.
          </p>

          <div className="empty-steps">
            <div className="empty-step">
              <h3>
                <span className="step-icon"><IconTerminal size={17} /></span>
                Schnell loggen
              </h3>
              <CommandRow command='hermes-life-os-tool run log_hydration glasses=8' />
              <CommandRow command='hermes-life-os-tool run log_sleep hours=7 quality=8' />
            </div>
            <div className="empty-step">
              <h3>
                <span className="step-icon"><IconChat size={17} /></span>
                Chat starten
              </h3>
              <CommandRow command='hermes-life-os --mode chat' />
            </div>
          </div>

          <div className="empty-actions">
            <button type="button" className="btn-refresh btn-primary" onClick={onRefresh} disabled={refreshing}>
              <IconRefresh size={18} className={refreshing ? 'spin' : ''} />
              <span>{refreshing ? 'Lade …' : 'Dashboard aktualisieren'}</span>
            </button>
            <p className="empty-hint">
              Befehle laufen im Container oder von außen per{' '}
              <code>pct exec &lt;CTID&gt; -- /usr/local/bin/hermes-life-os-shell -c '&lt;Befehl&gt;'</code>.
              Dieses Dashboard ist read-only.
            </p>
          </div>
        </div>
      </section>

      <section className="preview-grid" aria-label="Was dich erwartet">
        {FEATURES.map((f) => {
          const Icon = f.icon
          return (
            <article className="preview-card card" key={f.title}>
              <span className="preview-icon" style={{ color: f.color, background: `${f.color}1c` }}>
                <Icon size={20} />
              </span>
              <h3>{f.title}</h3>
              <p>{f.text}</p>
            </article>
          )
        })}
      </section>
    </div>
  )
}
