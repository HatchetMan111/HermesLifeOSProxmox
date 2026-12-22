import { IconFlag } from './Icons'

export default function HabitsCard({ habits }) {
  const list = Array.isArray(habits) ? habits : []
  return (
    <section className="card habits-card" aria-labelledby="habits-title">
      <div className="card-head">
        <div>
          <h2 id="habits-title">Gewohnheiten</h2>
          <p className="card-sub">Aktuelle Serien und Bestwerte</p>
        </div>
        <span className="card-badge">
          <IconFlag size={16} /> {list.length}
        </span>
      </div>

      {!list.length ? (
        <p className="inline-empty">
          Noch keine Gewohnheiten angelegt. Lege eine an, indem du Hermes im Chat danach fragst – z. B.
          „Track daily reading“.
        </p>
      ) : (
        <ul className="habit-list">
          {list.map((h, idx) => {
            const streak = Number(h.streak || 0)
            const best = Number(h.best_streak || 0)
            const pct = best > 0 ? Math.min(100, Math.round((streak / best) * 100)) : 0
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
                <span className="habit-best">Bester Lauf: {best} {best === 1 ? 'Tag' : 'Tage'}</span>
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}
