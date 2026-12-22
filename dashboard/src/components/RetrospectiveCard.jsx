import { METRICS, METRIC_ORDER, metricName, formatNumber, formatValue } from '../format'
import { IconArrowUp, IconArrowDown, IconMinus, IconScale } from './Icons'

function higherIsBetter(key) {
  if (METRICS[key]) return METRICS[key].higherIsBetter
  return true
}

export default function RetrospectiveCard({ retrospective, compareDays = 7 }) {
  const keys = Object.keys(retrospective || {})
  const ordered = [
    ...METRIC_ORDER.filter((k) => keys.includes(k)),
    ...keys.filter((k) => !METRIC_ORDER.includes(k)),
  ]

  return (
    <section className="card retro-card" aria-labelledby="retro-title">
      <div className="card-head">
        <div>
          <h2 id="retro-title">Woche im Vergleich</h2>
          <p className="card-sub">
            Letzte {compareDays} Tage vs. die {compareDays} Tage davor
          </p>
        </div>
        <span className="card-badge">
          <IconScale size={16} /> Vergleich
        </span>
      </div>

      {!ordered.length ? (
        <p className="inline-empty">Noch zu wenig Daten für einen Vorher/Nachher-Vergleich.</p>
      ) : (
        <ul className="retro-list">
          {ordered.map((key) => {
            const r = retrospective[key]
            const delta = Number(r.delta ?? 0)
            const pct = Number(r.pct_change ?? 0)
            const goodDirection = higherIsBetter(key) ? delta > 0 : delta < 0
            const isFlat = Math.abs(delta) < 0.005
            const tone = isFlat ? 'flat' : goodDirection ? 'good' : 'bad'
            const Arrow = isFlat ? IconMinus : delta > 0 ? IconArrowUp : IconArrowDown
            const meta = METRICS[key]
            const decimals = meta?.decimals ?? (key === 'hydration' ? 1 : 1)
            return (
              <li className="retro-row" key={key}>
                <span className="retro-metric">
                  <i className="m-dot" style={{ background: meta?.color || 'var(--accent)' }} />
                  {metricName(key)}
                </span>
                <span className="retro-values">
                  <span className="retro-prev">{formatNumber(r.previous, decimals)}</span>
                  <span className="retro-arrow" aria-hidden="true">→</span>
                  <span className="retro-now">{formatValue(key, r.current)}</span>
                  <span className={`delta-pill tone-${tone}`}>
                    <Arrow size={13} />
                    {Math.abs(pct) < 0.05 ? '0 %' : `${formatNumber(Math.abs(pct), 1)} %`}
                  </span>
                </span>
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}
