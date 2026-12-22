// Schlanke Inline-SVG-Icons (currentColor, keine externen Assets/Fonts).

function Svg({ children, size = 20, className = '', strokeWidth = 1.8, ...rest }) {
  return (
    <svg
      className={className}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={strokeWidth}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      focusable="false"
      {...rest}
    >
      {children}
    </svg>
  )
}

export function LogoMark({ size = 34 }) {
  return (
    <svg width={size} height={size} viewBox="0 0 64 64" aria-hidden="true" focusable="false">
      <defs>
        <linearGradient id="hl-logo-grad" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#34d399" />
          <stop offset="1" stopColor="#38bdf8" />
        </linearGradient>
      </defs>
      <circle cx="32" cy="32" r="18.5" fill="none" stroke="url(#hl-logo-grad)" strokeWidth="4" opacity="0.9" />
      <circle cx="32" cy="32" r="6.5" fill="url(#hl-logo-grad)" />
      <circle cx="48" cy="20" r="3.6" fill="#fbbf24" />
    </svg>
  )
}

export const IconMood = (p) => (
  <Svg {...p}>
    <circle cx="12" cy="12" r="9" />
    <path d="M8.4 14.4c1 1.4 2.2 2.1 3.6 2.1s2.6-.7 3.6-2.1" />
    <circle cx="9" cy="10" r="0.9" fill="currentColor" stroke="none" />
    <circle cx="15" cy="10" r="0.9" fill="currentColor" stroke="none" />
  </Svg>
)
export const IconEnergy = (p) => (
  <Svg {...p}>
    <path d="M13 2.5 5.5 13H11l-1 8.5L18.5 11H13l0-8.5z" />
  </Svg>
)
export const IconStress = (p) => (
  <Svg {...p}>
    <path d="M2.5 12h4l2.5-6.5 4.5 13 2.5-6.5h5.5" />
  </Svg>
)
export const IconSleep = (p) => (
  <Svg {...p}>
    <path d="M20.5 14.6A8.6 8.6 0 0 1 9.4 3.5a8.6 8.6 0 1 0 11.1 11.1z" />
  </Svg>
)
export const IconHydration = (p) => (
  <Svg {...p}>
    <path d="M12 3.2c3.2 3.8 6 7 6 10.4a6 6 0 0 1-12 0c0-3.4 2.8-6.6 6-10.4z" />
    <path d="M9.2 14.2a3 3 0 0 0 2.2 2.8" />
  </Svg>
)
export const IconSun = (p) => (
  <Svg {...p}>
    <circle cx="12" cy="12" r="4.2" />
    <path d="M12 2.5v2.2M12 19.3v2.2M4.6 4.6l1.6 1.6M17.8 17.8l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.6 19.4l1.6-1.6M17.8 6.2l1.6-1.6" />
  </Svg>
)
export const IconMoon = (p) => (
  <Svg {...p}>
    <path d="M20.5 14.6A8.6 8.6 0 0 1 9.4 3.5a8.6 8.6 0 1 0 11.1 11.1z" />
  </Svg>
)
export const IconRefresh = (p) => (
  <Svg {...p}>
    <path d="M20 11a8 8 0 0 0-14.5-4.6L4 8" />
    <path d="M4 4v4h4" />
    <path d="M4 13a8 8 0 0 0 14.5 4.6L20 16" />
    <path d="M20 20v-4h-4" />
  </Svg>
)
export const IconCopy = (p) => (
  <Svg {...p}>
    <rect x="9" y="9" width="11" height="11" rx="2.2" />
    <path d="M5 15H4.8A1.8 1.8 0 0 1 3 13.2V4.8A1.8 1.8 0 0 1 4.8 3h8.4A1.8 1.8 0 0 1 15 4.8V5" />
  </Svg>
)
export const IconCheck = (p) => (
  <Svg {...p}>
    <path d="M4.5 12.5l4.7 4.7L19.5 6.8" />
  </Svg>
)
export const IconArrowUp = (p) => (
  <Svg {...p}>
    <path d="M12 19V5M6.5 10.5 12 5l5.5 5.5" />
  </Svg>
)
export const IconArrowDown = (p) => (
  <Svg {...p}>
    <path d="M12 5v14M6.5 13.5 12 19l5.5-5.5" />
  </Svg>
)
export const IconMinus = (p) => (
  <Svg {...p}>
    <path d="M5 12h14" />
  </Svg>
)
export const IconTerminal = (p) => (
  <Svg {...p}>
    <rect x="3" y="4.5" width="18" height="15" rx="2.5" />
    <path d="M7.5 10l2.4 2-2.4 2M12.5 14h4" />
  </Svg>
)
export const IconChat = (p) => (
  <Svg {...p}>
    <path d="M20.5 11.8a7.7 7.7 0 0 1-8 7.7 8.4 8.4 0 0 1-3.4-.7L4 20l1.2-4.2a7.4 7.4 0 0 1-1.2-4A7.7 7.7 0 0 1 12 4a7.7 7.7 0 0 1 8.5 7.8z" />
  </Svg>
)
export const IconTrend = (p) => (
  <Svg {...p}>
    <path d="M3.5 17.5 9 12l3.5 3.5L20 7.5" />
    <path d="M15 7.5h5v5" />
  </Svg>
)
export const IconScale = (p) => (
  <Svg {...p}>
    <path d="M12 4v16M7 20h10M5 8h14M6.5 8l-3 6.5h6L6.5 8zM17.5 8l-3 6.5h6L17.5 8z" />
  </Svg>
)
export const IconLink = (p) => (
  <Svg {...p}>
    <path d="M10 13.5a4 4 0 0 0 5.7 0l2.8-2.8a4 4 0 0 0-5.7-5.7L11.6 6.2" />
    <path d="M14 10.5a4 4 0 0 0-5.7 0l-2.8 2.8a4 4 0 0 0 5.7 5.7l1.2-1.2" />
  </Svg>
)
export const IconFlag = (p) => (
  <Svg {...p}>
    <path d="M5.5 21V4M5.5 4.5h11l-2.2 4 2.2 4h-11" />
  </Svg>
)
export const IconInfo = (p) => (
  <Svg {...p}>
    <circle cx="12" cy="12" r="9" />
    <path d="M12 11v5M12 7.6v.2" />
  </Svg>
)
export const IconSpark = (p) => (
  <Svg {...p}>
    <path d="M12 3.5l1.9 5.1 5.1 1.9-5.1 1.9L12 17.5l-1.9-5.1L5 10.5l5.1-1.9L12 3.5z" />
  </Svg>
)

export const METRIC_ICONS = {
  mood: IconMood,
  energy: IconEnergy,
  stress: IconStress,
  sleep: IconSleep,
  hydration: IconHydration,
}
