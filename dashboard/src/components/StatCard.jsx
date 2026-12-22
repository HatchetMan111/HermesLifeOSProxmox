import { METRIC_ICONS } from './Icons'
import { computeStats, formatNumber, formatValue } from '../format'

export function Sparkline({ values, color, width = 120, height = 34 }) {
  const nums = (values || []).map((v) => (v == null || !Number.isFinite(Number(v)) ? null : Number(v)))
  const known = []
  nums.forEach((v, i) => {
    if (v != null) known.push({ i, v })
  })
  if (known.length < 2) {
    return <div className="spark spark-empty" style={{ width, height }} aria-hidden="true" />
  }
  const n = nums.length
  const lo = Math.min(...known.map((p) => p.v))
  const hi = Math.max(...known.map((p) => p.v))
  const span = hi - lo || 1
  const padY = 4
  const x = (i) => (n <= 1 ? width / 2 : (i / (n - 1)) * width)
  const y = (v) => padY + (1 - (v - lo) / span) * (height - padY * 2)
  const d = known.map((p, k) => `${k === 0 ? 'M' : 'L'}${x(p.i).toFixed(1)},${y(p.v).toFixed(1)}`).join(' ')
  const areaD = `${d} L${x(known[known.length - 1].i).toFixed(1)},${height} L${x(known[0].i).toFixed(1)},${height} Z`
  const gid = `spark-${color.replace(/[^a-z0-9]/gi, '')}`
  return (
    <svg className="spark" width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden="true" focusable="false">
      <defs>
        <linearGradient id={gid} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={color} stopOpacity="0.35" />
          <stop offset="100%" stopColor={color} stopOpacity="0" />
        </linearGradient>
      </defs>
      <path d={areaD} fill={`url(#${gid})`} />
      <path d={d} fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
      <circle cx={x(known[known.length - 1].i)} cy={y(known[known.length - 1].v)} r="2.6" fill={color} />
    </svg>
  )
}

export default function StatCard({ metricKey, meta, values, selected, onSelect, days }) {
  const stats = computeStats(values)
  const Icon = METRIC_ICONS[metricKey] || METRIC_ICONS.mood
  const hasData = stats.count > 0
  const bigValue = hasData ? formatNumber(stats.avg, meta.decimals) : '–'
  const unit = hasData ? meta.unit.trim() : ''
  const sub = hasData
    ? `Ø ${days} Tage · ${stats.count} ${stats.count === 1 ? 'Tag' : 'Tage'} mit Daten`
    : 'Noch keine Daten'

  return (
    <button
      type="button"
      className={`stat-card${selected ? ' is-selected' : ''}${hasData ? '' : ' is-empty'}`}
      style={{ '--metric-color': meta.color }}
      aria-pressed={selected}
      aria-label={`${meta.label}: ${hasData ? `${bigValue}${meta.unit}` : 'keine Daten'}. Im Verlauf anzeigen.`}
      onClick={() => onSelect(metricKey)}
    >
      <span className="stat-top">
        <span className="stat-icon">
          <Icon size={18} />
        </span>
        <span className="stat-label">{meta.label}</span>
        <span className="stat-select-dot" aria-hidden="true" />
      </span>
      <span className="stat-value-row">
        <span className="stat-value">{bigValue}</span>
        {unit ? <span className="stat-unit">{unit}</span> : null}
      </span>
      <span className="stat-footer">
        <span className="stat-sub">{sub}</span>
        {hasData ? <Sparkline values={values} color={meta.color} width={104} height={32} /> : null}
      </span>
      {hasData ? (
        <span className="stat-range" aria-hidden="true">
          Min {formatValue(metricKey, stats.min)} · Max {formatValue(metricKey, stats.max)}
        </span>
      ) : null}
    </button>
  )
}
