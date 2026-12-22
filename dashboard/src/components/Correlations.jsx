import {
  METRIC_ORDER,
  correlationSentence,
  dedupeLagged,
  formatNumber,
  formatSigned,
  metricColor,
  metricName,
  strengthDE,
  translateTrend,
} from '../format'
import { IconLink, IconSpark, IconTrend } from './Icons'

function PairLabel({ a, b, lag }) {
  return (
    <span className="corr-pair">
      <span className="corr-metric">
        <i className="m-dot" style={{ background: metricColor(a) }} />
        {metricName(a)}
      </span>
      <span className="corr-arrow" aria-hidden="true">{lag ? '→' : '↔'}</span>
      <span className="corr-metric">
        <i className="m-dot" style={{ background: metricColor(b) }} />
        {metricName(b)}
      </span>
      {lag ? <span className="corr-lag">{lag} {lag === 1 ? 'Tag' : 'Tage'} später</span> : null}
    </span>
  )
}

function CorrelationCard({ c, lagged = false }) {
  const r = Number(c.r || 0)
  const positive = r >= 0
  const abs = Math.min(1, Math.abs(r))
  const width = abs * 50
  const left = positive ? 50 : 50 - width
  const color = positive ? 'var(--good)' : 'var(--bad)'
  const strength = strengthDE(c.strength)

  return (
    <article className={`corr-card corr-${positive ? 'pos' : 'neg'}`}>
      <div className="corr-top">
        <PairLabel a={c.metric_a} b={c.metric_b} lag={lagged ? c.lag_days : 0} />
        <span className={`strength-badge tone-${positive ? 'good' : 'bad'}`}>
          {positive ? 'positiv' : 'negativ'} · {strength}
        </span>
      </div>

      <div className="corr-r-row">
        <span className="corr-r" style={{ color }}>
          r = {formatSigned(r, 2)}
        </span>
        <span className="corr-n">{c.n_days} gemeinsame {c.n_days === 1 ? 'Tag' : 'Tage'}</span>
      </div>

      <div
        className="corr-bar"
        role="img"
        aria-label={`Korrelationsstärke ${formatNumber(r, 2)} von 1`}
      >
        <span className="corr-bar-mid" aria-hidden="true" />
        <span
          className="corr-bar-fill"
          style={{ left: `${left}%`, width: `${width}%`, background: color }}
          aria-hidden="true"
        />
      </div>
      <div className="corr-scale" aria-hidden="true">
        <span>−1</span>
        <span>0</span>
        <span>+1</span>
      </div>

      <p className="corr-note">{correlationSentence(c, lagged)}</p>
    </article>
  )
}

export default function Correlations({ correlations, laggedCorrelations, patterns }) {
  const sameDay = (Array.isArray(correlations) ? correlations : []).filter((c) => c && c.r != null)
  const lagged = dedupeLagged((Array.isArray(laggedCorrelations) ? laggedCorrelations : []).filter((c) => c && c.r != null))
  const all = [...sameDay.map((c) => ({ ...c, _lag: false })), ...lagged.map((c) => ({ ...c, _lag: true }))].sort(
    (a, b) => Math.abs(Number(b.r)) - Math.abs(Number(a.r))
  )

  const trends = METRIC_ORDER.map((m) => ({ key: m, raw: patterns?.[`${m}_trend`] })).filter(
    (t) => typeof t.raw === 'string' && t.raw.trim()
  )
  const nutrition = patterns?.nutrition_trend
  if (typeof nutrition === 'string' && nutrition.trim()) trends.push({ key: 'nutrition', raw: nutrition })

  const hasContent = trends.length > 0 || all.length > 0

  return (
    <section className="card insights-card" aria-labelledby="insights-title">
      <div className="card-head">
        <div>
          <h2 id="insights-title">Muster &amp; Zusammenhänge</h2>
          <p className="card-sub">
            Erkannte Trends und Pearson-Korrelationen über deine täglichen Durchschnitte (|r| ≥ 0,4)
          </p>
        </div>
        <span className="card-badge">
          <IconLink size={16} /> {all.length}
        </span>
      </div>

      {!hasContent ? (
        <p className="inline-empty">
          Noch keine auffälligen Muster. Dafür braucht es mindestens ein paar überlappende Tage mit Werten –
          logge einfach weiter.
        </p>
      ) : (
        <>
          {trends.length > 0 ? (
            <div className="trend-block">
              <h3 className="sub-title">
                <IconTrend size={16} /> Muster der letzten 14 Tage
              </h3>
              <ul className="trend-list">
                {trends.map((t) => (
                  <li key={t.key}>
                    <i className="m-dot" style={{ background: metricColor(t.key) }} />
                    <span className="trend-metric">{metricName(t.key)}</span>
                    <span className="trend-text">{translateTrend(t.key, t.raw)}</span>
                  </li>
                ))}
              </ul>
            </div>
          ) : null}

          {all.length > 0 ? (
            <div className="corr-grid">
              {all.map((c, idx) => (
                <CorrelationCard key={`${c.metric_a}-${c.metric_b}-${c._lag ? c.lag_days : 0}-${idx}`} c={c} lagged={c._lag} />
              ))}
            </div>
          ) : (
            <p className="inline-empty">
              <IconSpark size={16} /> Noch keine starken Zusammenhänge gefunden – dafür braucht es mehr
              überlappende Tage mit Werten.
            </p>
          )}
        </>
      )}
    </section>
  )
}
