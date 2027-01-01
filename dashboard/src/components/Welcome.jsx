import { IconFlag, IconLink, IconScale, IconSpark, IconTrend } from './Icons'

const FEATURES = [
  {
    icon: IconTrend,
    color: '#38bdf8',
    title: 'Dein Verlauf',
    text: 'Stimmung, Energie, Stress, Schlaf und Wasser als klare Kurven – Tag für Tag.',
  },
  {
    icon: IconScale,
    color: '#a78bfa',
    title: 'Woche im Vergleich',
    text: 'Auf einen Blick sehen, ob es dir diese Woche besser oder schlechter geht als zuvor.',
  },
  {
    icon: IconLink,
    color: '#34d399',
    title: 'Zusammenhänge',
    text: 'Erkannte Muster zwischen deinen Werten – auch mit zeitlichem Abstand.',
  },
  {
    icon: IconFlag,
    color: '#fbbf24',
    title: 'Gewohnheiten',
    text: 'Täglich abhaken, Serien aufbauen und Bestwerte im Blick behalten.',
  },
]

export default function Welcome({ totalEntries = 0, days = 30, onRange }) {
  if (totalEntries === 0) {
    return (
      <div className="welcome-wrap">
        <section className="card welcome-card" aria-labelledby="welcome-title">
          <div className="welcome-copy">
            <span className="eyebrow">Willkommen</span>
            <h2 id="welcome-title">Schön, dass du da bist.</h2>
            <p>
              Halte oben fest, wie es dir heute geht – Stimmung, Energie, Stress, Schlaf und Wasser.
              Ein Tippen genügt. Sobald ein paar Einträge da sind, erscheinen hier dein Verlauf,
              Vergleiche und Zusammenhänge.
            </p>
            <div className="welcome-points">
              <span>
                <IconSpark size={16} /> Kein Konto, keine Cloud
              </span>
              <span>
                <IconTrend size={16} /> Deine Daten bleiben in deinem Container
              </span>
              <span>
                <IconFlag size={16} /> Gewohnheiten kannst du direkt unten anlegen
              </span>
            </div>
            <button
              type="button"
              className="btn-log welcome-btn"
              onClick={() => {
                const el = document.getElementById('mood-range')
                if (el?.scrollIntoView) el.scrollIntoView({ behavior: 'smooth', block: 'center' })
                if (el?.focus) el.focus({ preventScroll: true })
              }}
            >
              Ersten Eintrag machen
            </button>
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

  return (
    <section className="card range-empty" aria-labelledby="range-empty-title">
      <span className="preview-icon" style={{ color: '#38bdf8', background: '#38bdf81c' }}>
        <IconTrend size={20} />
      </span>
      <div>
        <h2 id="range-empty-title">Keine Einträge in den letzten {days} Tagen</h2>
        <p>
          Deine gespeicherten Einträge liegen weiter zurück. Wähle einen größeren Zeitraum oder trag
          oben etwas für heute ein.
        </p>
        <div className="range-empty-actions">
          {[14, 30, 60, 90]
            .filter((r) => r > days)
            .slice(0, 3)
            .map((r) => (
              <button key={r} type="button" className="btn-log btn-soft" onClick={() => onRange(r)}>
                Letzte {r} Tage
              </button>
            ))}
        </div>
      </div>
    </section>
  )
}
