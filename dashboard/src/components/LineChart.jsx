import { useEffect, useRef, useState } from 'react'
import { formatDateLong, formatDateShort, formatNumber } from '../format'

function useWidth(ref) {
  const [width, setWidth] = useState(640)
  useEffect(() => {
    const el = ref.current
    if (!el) return undefined
    const measure = () => {
      const w = Math.round(el.getBoundingClientRect().width)
      if (w > 0) setWidth(Math.max(240, w))
    }
    measure()
    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', measure)
      return () => window.removeEventListener('resize', measure)
    }
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [ref])
  return width
}

function buildTicks(dlo, dhi, meta) {
  if (meta.tickLabels) return [1, 2, 3]
  if (meta.key === 'sleep' || meta.key === 'hydration') return [dlo, (dlo + dhi) / 2, dhi]
  const span = dhi - dlo
  const step = Math.max(1, Math.ceil(span / 3))
  const out = []
  for (let v = dlo; v <= dhi + 1e-9; v += step) out.push(v)
  if (out[out.length - 1] < dhi - 1e-9) out.push(dhi)
  return out
}

export default function LineChart({ dates, values, meta }) {
  const wrapRef = useRef(null)
  const width = useWidth(wrapRef)
  const [hover, setHover] = useState(null)

  const days = Array.isArray(dates) ? dates : []
  const n = days.length
  const vals = (values || []).map((v) => (v == null || !Number.isFinite(Number(v)) ? null : Number(v)))
  const known = []
  for (let i = 0; i < n; i++) {
    if (vals[i] != null) known.push({ i, v: vals[i] })
  }
  const hasData = known.length > 0

  const height = width < 440 ? 224 : 268
  const pad = { top: 16, right: 14, bottom: 32, left: width < 380 ? 36 : 44 }
  const plotW = Math.max(10, width - pad.left - pad.right)
  const plotH = height - pad.top - pad.bottom

  // Wertebereich (Y-Achse) sinnvoll um die Daten legen
  let dlo = meta.domain?.[0] ?? 0
  let dhi = meta.domain?.[1] ?? 10
  if (meta.tickLabels) {
    dlo = 1
    dhi = 3
  } else if (hasData) {
    const nums = known.map((p) => p.v)
    const lo = Math.min(...nums)
    const hi = Math.max(...nums)
    if (meta.key === 'sleep' || meta.key === 'hydration') {
      dlo = 0
      dhi = Math.max(8, Math.ceil(hi))
    } else {
      const padY = Math.max((hi - lo) * 0.25, 0.8)
      dlo = Math.max(meta.domain[0], Math.floor(lo - padY))
      dhi = Math.min(meta.domain[1], Math.ceil(hi + padY))
    }
    if (dhi <= dlo) dhi = dlo + 1
  }
  const ticks = buildTicks(dlo, dhi, meta)

  const xAt = (i) => (n <= 1 ? pad.left + plotW / 2 : pad.left + (i / (n - 1)) * plotW)
  const yAt = (v) => pad.top + (1 - (v - dlo) / (dhi - dlo)) * plotH
  const pts = known.map((p) => ({ ...p, x: xAt(p.i), y: yAt(p.v) }))

  const linePath = pts.map((p, k) => `${k === 0 ? 'M' : 'L'}${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' ')
  const baseY = (pad.top + plotH).toFixed(1)
  const areaPath =
    pts.length >= 2
      ? `${linePath} L${pts[pts.length - 1].x.toFixed(1)},${baseY} L${pts[0].x.toFixed(1)},${baseY} Z`
      : ''

  const wantLabels = width < 440 ? 3 : n > 45 ? 5 : 4
  const labelIdx = []
  if (n === 1) {
    labelIdx.push(0)
  } else if (n > 1) {
    const maxLabel = Math.min(wantLabels, n)
    for (let k = 0; k < maxLabel; k++) {
      const idx = Math.round((k / (maxLabel - 1)) * (n - 1))
      if (!labelIdx.includes(idx)) labelIdx.push(idx)
    }
  }

  const gradientId = `chart-area-${meta.key}`

  function handlePointer(ev) {
    if (!pts.length) return
    const el = wrapRef.current?.querySelector('svg')
    if (!el) return
    const rect = el.getBoundingClientRect()
    if (!rect.width) return
    const px = ((ev.clientX - rect.left) / rect.width) * width
    let best = null
    let bestDist = Infinity
    for (const p of pts) {
      const dist = Math.abs(p.x - px)
      if (dist < bestDist) {
        bestDist = dist
        best = p
      }
    }
    if (!best) return
    setHover({ i: best.i, v: best.v, x: best.x, y: best.y, date: days[best.i] })
  }

  if (!hasData) {
    return (
      <div className="chart chart-empty" ref={wrapRef}>
        <p>Keine Daten für diesen Zeitraum.</p>
      </div>
    )
  }

  const hoverPct = hover ? (hover.x / width) * 100 : 0
  const hoverAlign = hoverPct < 22 ? 'start' : hoverPct > 78 ? 'end' : 'center'

  return (
    <div className="chart" ref={wrapRef}>
      <svg
        width={width}
        height={height}
        viewBox={`0 0 ${width} ${height}`}
        role="img"
        aria-label={`Verlauf ${meta.label} über ${n} Tage`}
        onPointerMove={handlePointer}
        onPointerDown={handlePointer}
        onPointerLeave={() => setHover(null)}
        onPointerCancel={() => setHover(null)}
      >
        <defs>
          <linearGradient id={gradientId} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor={meta.color} stopOpacity="0.30" />
            <stop offset="100%" stopColor={meta.color} stopOpacity="0" />
          </linearGradient>
        </defs>

        {/* Grid + Y-Beschriftung */}
        {ticks.map((t) => {
          const y = yAt(t)
          const label = meta.tickLabels
            ? meta.tickLabels[t] ?? t
            : formatNumber(t, Number.isInteger(t) ? 0 : 1)
          return (
            <g key={`tick-${t}`}>
              <line className="chart-grid" x1={pad.left} x2={width - pad.right} y1={y} y2={y} />
              <text className="chart-axis-text" x={pad.left - 8} y={y + 3.5} textAnchor="end">
                {label}
              </text>
            </g>
          )
        })}

        {/* X-Beschriftung */}
        {labelIdx.map((idx) => {
          const x = xAt(idx)
          const anchor = idx === 0 && n > 1 ? 'start' : idx === n - 1 && n > 1 ? 'end' : 'middle'
          return (
            <text key={`xl-${idx}`} className="chart-axis-text" x={x} y={height - 9} textAnchor={anchor}>
              {formatDateShort(days[idx])}
            </text>
          )
        })}

        {/* Fläche + Linie (pathLength=1 für die Draw-in-Animation) */}
        {areaPath ? <path className="chart-area" d={areaPath} fill={`url(#${gradientId})`} /> : null}
        {pts.length >= 2 ? (
          <path
            className="chart-line"
            d={linePath}
            fill="none"
            stroke={meta.color}
            strokeWidth="2.6"
            strokeLinecap="round"
            strokeLinejoin="round"
            pathLength="1"
          />
        ) : null}

        {/* Punkte */}
        {pts.map((p) => (
          <circle
            key={`pt-${p.i}`}
            className="chart-dot"
            cx={p.x}
            cy={p.y}
            r={pts.length > 45 ? 2.3 : 3.2}
            fill="var(--chart-dot-fill)"
            stroke={meta.color}
            strokeWidth="2"
          />
        ))}

        {/* Hover-Führungslinie + hervorgehobener Punkt */}
        {hover ? (
          <g pointerEvents="none">
            <line className="chart-guide" x1={hover.x} x2={hover.x} y1={pad.top} y2={pad.top + plotH} />
            <circle cx={hover.x} cy={hover.y} r="7" fill={meta.color} opacity="0.22" />
            <circle cx={hover.x} cy={hover.y} r="4.2" fill={meta.color} stroke="var(--chart-dot-fill)" strokeWidth="2" />
          </g>
        ) : null}
      </svg>

      {hover ? (
        <div
          className="chart-tooltip"
          data-align={hoverAlign}
          style={{ left: `${hoverPct}%`, top: `${Math.max(4, hover.y - 14)}px` }}
          role="status"
        >
          <span className="tt-date">{formatDateLong(hover.date)}</span>
          <span className="tt-value">
            <i style={{ background: meta.color }} />
            {formatNumber(hover.v, meta.decimals)}
            {meta.unit}
            {meta.tickLabels ? ` · ${meta.tickLabels[Math.round(hover.v)] || ''}` : ''}
          </span>
        </div>
      ) : null}
    </div>
  )
}
