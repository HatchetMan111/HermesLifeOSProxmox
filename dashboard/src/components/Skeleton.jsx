export default function Skeleton() {
  return (
    <div className="skeleton-wrap" aria-busy="true" aria-label="Dashboard wird geladen">
      <div className="metrics-grid">
        {[0, 1, 2, 3, 4].map((i) => (
          <div className="stat-card skeleton-card" key={i}>
            <span className="sk sk-line sk-sm" />
            <span className="sk sk-line sk-lg" />
            <span className="sk sk-line sk-md" />
          </div>
        ))}
      </div>
      <div className="card skeleton-chart">
        <span className="sk sk-line sk-sm" />
        <span className="sk sk-line sk-lg" />
        <div className="sk sk-block" />
      </div>
      <div className="two-col">
        <div className="card skeleton-panel">
          <span className="sk sk-line sk-md" />
          <div className="sk sk-block sk-short" />
        </div>
        <div className="card skeleton-panel">
          <span className="sk sk-line sk-md" />
          <div className="sk sk-block sk-short" />
        </div>
      </div>
    </div>
  )
}
