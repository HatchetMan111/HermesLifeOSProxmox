import { useState } from 'react'
import { IconCheck, IconTrash, METRIC_ICONS } from './Icons'
import {
  ENERGY_LEVEL_LABELS,
  METRICS,
  formatDateLong,
  formatNumber,
  formatTime,
} from '../format'

function entryTitle(item) {
  return METRICS[item.type]?.label || item.type
}

function entryDetail(item) {
  if (item.type === 'mood') {
    const val = Number(item.value)
    return `${formatNumber(val, Number.isInteger(val) ? 0 : 1)}/10`
  }
  if (item.type === 'stress') {
    const val = Number(item.value)
    return `${formatNumber(val, Number.isInteger(val) ? 0 : 1)}/10`
  }
  if (item.type === 'energy') {
    return item.level ? `Stufe: ${ENERGY_LEVEL_LABELS[item.level] || item.level}` : 'Stufe nicht angegeben'
  }
  if (item.type === 'sleep') {
    const hours = formatNumber(item.value, 1)
    const quality = item.quality != null ? ` · Erholung ${formatNumber(item.quality, 0)}/10` : ''
    return `${hours} h${quality}`
  }
  if (item.type === 'hydration') {
    const glasses = Number(item.value ?? 0)
    const unit = glasses === 1 ? 'Glas' : 'Gläser'
    const suffix = item.total != null ? ` · Tagesstand ${item.total}` : ''
    return `+${formatNumber(glasses, 0)} ${unit}${suffix}`
  }
  return ''
}

function entryMeta(item, today) {
  if (item.date === today) {
    const time = formatTime(item.timestamp)
    return time ? `Heute · ${time}` : 'Heute'
  }
  return formatDateLong(item.date)
}

export default function RecentEntries({ items, today, onDelete, deleting = '' }) {
  const [confirming, setConfirming] = useState('')
  const list = Array.isArray(items) ? items : []
  if (!list.length) return null

  const confirmDelete = async (id) => {
    const ok = await onDelete(id)
    if (ok !== false) setConfirming('')
  }

  return (
    <section className="card recent-card" aria-labelledby="recent-title">
      <div className="card-head">
        <div>
          <h2 id="recent-title">Letzte Einträge</h2>
          <p className="card-sub">
            Deine zuletzt gespeicherten Check-ins. Fehleingaben kannst du hier löschen.
          </p>
        </div>
        <span className="card-badge">{list.length}</span>
      </div>

      <ul className="recent-list">
        {list.map((item) => {
          const Icon = METRIC_ICONS[item.type] || IconCheck
          const color = item.type === 'energy' ? '#f59e0b' : METRICS[item.type]?.color || 'var(--accent)'
          const title = entryTitle(item)
          const detail = entryDetail(item)
          const busy = deleting === item.id
          return (
            <li className="recent-row" key={item.id}>
              <span className="recent-icon" style={{ color, background: `${color}1c` }}>
                <Icon size={18} />
              </span>
              <div className="recent-main">
                <p className="recent-title">
                  {title}
                  <span className="recent-detail">{detail}</span>
                </p>
                {item.note ? <p className="recent-note">{item.note}</p> : null}
              </div>
              <span className="recent-meta">{entryMeta(item, today)}</span>
              {confirming === item.id ? (
                <div className="recent-confirm" role="group" aria-label="Löschen bestätigen">
                  <button
                    type="button"
                    className="confirm-danger"
                    onClick={() => confirmDelete(item.id)}
                    disabled={busy}
                  >
                    {busy ? 'Löscht …' : 'Wirklich löschen'}
                  </button>
                  <button
                    type="button"
                    className="confirm-cancel"
                    onClick={() => setConfirming('')}
                    disabled={busy}
                  >
                    Abbrechen
                  </button>
                </div>
              ) : (
                <button
                  type="button"
                  className="recent-delete"
                  aria-label={`${title} vom ${item.date} löschen`}
                  title="Eintrag löschen"
                  onClick={() => setConfirming(item.id)}
                  disabled={busy}
                >
                  <IconTrash size={17} />
                </button>
              )}
            </li>
          )
        })}
      </ul>
    </section>
  )
}
