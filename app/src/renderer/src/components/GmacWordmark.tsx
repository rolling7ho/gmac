interface GmacWordmarkProps {
  className?: string
}

export function GmacWordmark({ className }: GmacWordmarkProps) {
  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 294 92"
      fill="none"
      role="img"
      aria-label="Gmac"
      className={className}
    >
      <g transform="translate(-9 -7) scale(0.265)">
        <path
          d="M 189 183 L 217 200 L 189 217 Z"
          fill="var(--accent-ink)"
          stroke="var(--accent-ink)"
          strokeWidth="5"
          strokeLinejoin="round"
        />
        <path
          d="M 292.1 117.0 A 124 124 0 1 0 324 200 L 248 200"
          stroke="var(--accent-ink)"
          strokeWidth="24"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
        <path
          d="M 250.5 154.5 A 68 68 0 1 0 234.0 258.9"
          stroke="var(--accent-ink)"
          strokeWidth="24"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </g>
      <g stroke="currentColor" strokeWidth="8.5" strokeLinecap="round" strokeLinejoin="round">
        <path d="M 94 36 L 94 76 M 94 53 A 17 17 0 0 1 128 53 L 128 76 M 128 53 A 17 17 0 0 1 162 53 L 162 76" />
        <circle cx="200" cy="56" r="20" />
        <path d="M 220 36 L 220 76" />
        <path d="M 272.9 42.6 A 20 20 0 1 0 272.9 69.4" />
      </g>
    </svg>
  )
}
