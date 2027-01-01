import { useState } from 'react'
import { IconCheck, IconFlag, IconPlus, IconTrash } from './Icons'

export default function HabitsCard({
  habits = [],
  today = '',
  date = '',
  saving = '',
  onCheckin,
  onDelete,
}) {
  const list = Array.isArray(habits) ? habits : []
  const [name, setName] = useState('')
  const [error, setError] = useState('')
  const [confirmDelete, setConfirmDelete] = useState('')
  const isToday = !today || !date || date === today
  const busy = saving.startsWith('habit:')

  const submitNew = async (e) => {
    e.preventDefault()
    const clean = name.trim()
    if (!clean) {
      setError('Bitte einen Namen für die Gewohnheit eintragen.')
      return
    }
    setError('')
    const ok = await onCheckin(clean)
    if (ok !== false) setName('')
  }

  const removeHabit = async (habitName) => {
    const ok = await onDelete(habitName)
    if (ok !== false) setConfirmDelete('')
  }

  return (
    <section className="card habits-card" aria-labelledby="habits-title">
      <div className="card-head">
        <div>
          <h2 id="habits-title">Gewohnheiten</h2>
          <p className="card-sub">
            {isToday
              ? 'Täglich abhaken – dein Streak wächst automatisch.'
              : 'Gewohnheiten für den gewählten Tag abhaken.'}
          </p>
        </div>
        <span className="card-badge">
          <IconFlag size={16} /> {list.length}
        </span>
      </div>

      {list.length ? (
        <ul className="habit-list">
          {list.map((h, idx) => {
            const streak = Number(h.streak || 0)
            const best = Number(h.best_streak || 0)
            const pct = best > 0 ? Math.min(100, Math.round((streak / best) * 100)) : 0
            const done = Boolean(h.done)
            const itemKey = `habit:${h.name}`
            const itemBusy = saving === itemKey
            return (
              <li className="habit-row" key={`${h.name || 'habit'}-${idx}`}>
                <div className="habit-line">
                  <span className="habit-name">{h.name || 'Unbenannt'}</span>
                  <span className={`habit-streak${streak >= 7 ? ' is-hot' : ''}`}>
                    {streak} {streak === 1 ? 'Tag' : 'Tage'}
                  </span>
                </div>
                <div className="habit-bar" aria-hidden="true">
                  <span style={{ width: `${pct}%` }} />
                </div>
                <span className="habit-best">
                  Bester Lauf: {best} {best === 1 ? 'Tag' : 'Tage'}
                </span>

                {confirmDelete === h.name ? (
                  <div className="habit-confirm" role="group" aria-label={`${h.name} entfernen bestätigen`}>
                    <span>Gewohnheit samt Verlauf entfernen?</span>
                    <button
                      type="button"
                      className="confirm-danger"
                      onClick={() => removeHabit(h.name)}
                      disabled={itemBusy}
                    >
                      {itemBusy ? 'Entfernt …' : 'Ja, entfernen'}
                    </button>
                    <button
                      type="button"
                      className="confirm-cancel"
                      onClick={() => setConfirmDelete('')}
                      disabled={itemBusy}
                    >
                      Abbrechen
                    </button>
                  </div>
                ) : (
                  <div className="habit-actions">
                    <button
                      type="button"
                      className={`habit-check${done ? ' is-done' : ''}`}
                      aria-pressed={done}
                      disabled={done || busy}
                      onClick={() => onCheckin(h.name)}
                    >
                      {itemBusy ? (
                        'Speichert …'
                      ) : (
                        <>
                          <IconCheck size={16} />
                          {done ? (isToday ? 'Heute erledigt' : 'Für Tag erledigt') : isToday ? 'Heute erledigt' : 'Für Tag abhaken'}
                        </>
                      )}
                    </button>
                    <button
                      type="button"
                      className="habit-remove"
                      aria-label={`Gewohnheit ${h.name} entfernen`}
                      title="Gewohnheit entfernen"
                      disabled={busy}
                      onClick={() => setConfirmDelete(h.name)}
                    >
                      <IconTrash size={16} />
                    </button>
                  </div>
                )}
              </li>
            )
          })}
        </ul>
      ) : (
        <p className="inline-empty">
          Noch keine Gewohnheit angelegt. Trag dir unten eine ein – zum Beispiel „10 Minuten
          spazieren“ oder „Lesen“. Danach kannst du sie hier täglich abhaken.
        </p>
      )}

      <form className="habit-add" onSubmit={submitNew} noValidate>
        <label className="field-label" htmlFor="habit-new">
          {list.length ? 'Weitere Gewohnheit' : 'Erste Gewohnheit anlegen'}
        </label>
        <div className="habit-add-row">
          <input
            id="habit-new"
            className="text-input"
            type="text"
            value={name}
            maxLength={60}
            placeholder="z. B. 10 Minuten spazieren"
            disabled={busy}
            aria-invalid={error ? 'true' : 'false'}
            aria-describedby={error ? 'habit-new-error' : undefined}
            onChange={(e) => {
              setName(e.target.value)
              setError('')
            }}
          />
          <button type="submit" className="btn-log habit-add-btn" disabled={busy || !name.trim()}>
            {busy && !list.length ? 'Legt an …' : (
              <>
                <IconPlus size={16} /> Hinzufügen
              </>
            )}
          </button>
        </div>
        {error ? (
          <p className="field-error" id="habit-new-error" role="alert">
            {error}
          </p>
        ) : null}
      </form>
    </section>
  )
}
