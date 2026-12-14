import { useEffect, useRef, useState } from 'react'
import { SpinnerIcon } from '../icons/OnboardingIcons'

export interface LaunchProgressState {
  id: string
  name: string
  kind: 'steam' | 'launcher' | 'game' | 'program'
  bottlePath: string
  programName?: string | null
  stage: string
  detail: string
  progressPct: number
  startedAt: number
  completed?: boolean
}

interface LaunchProgressBannerProps {
  launch: LaunchProgressState | null
  isStopping?: boolean
  onDismiss: () => void
  onStop: () => void
}

export function LaunchProgressBanner({
  launch,
  isStopping = false,
  onDismiss,
  onStop
}: LaunchProgressBannerProps) {
  const [elapsedSeconds, setElapsedSeconds] = useState(0)
  const isWindowActiveRef = useRef(!document.hidden && document.hasFocus())

  useEffect(() => {
    if (!launch || launch.completed) {
      return
    }
    let timer: number | null = null
    const updateElapsed = () => {
      setElapsedSeconds(Math.max(0, Math.floor((Date.now() - launch.startedAt) / 1000)))
    }
    const stopTimer = () => {
      if (timer !== null) {
        window.clearInterval(timer)
        timer = null
      }
    }
    const syncTimer = () => {
      if (document.hidden || !isWindowActiveRef.current) {
        stopTimer()
        return
      }
      updateElapsed()
      if (timer === null) {
        timer = window.setInterval(() => {
          if (!document.hidden && isWindowActiveRef.current) {
            updateElapsed()
          } else {
            stopTimer()
          }
        }, 1000)
      }
    }
    const handleFocus = () => {
      isWindowActiveRef.current = true
      syncTimer()
    }
    const handleBlur = () => {
      isWindowActiveRef.current = false
      syncTimer()
    }
    const handleVisibilityChange = () => {
      syncTimer()
    }
    const unsubscribeActivity = window.gmac?.onWindowActivity?.((active) => {
      isWindowActiveRef.current = active
      syncTimer()
    })
    syncTimer()
    window.addEventListener('focus', handleFocus)
    window.addEventListener('blur', handleBlur)
    document.addEventListener('visibilitychange', handleVisibilityChange)
    return () => {
      stopTimer()
      unsubscribeActivity?.()
      window.removeEventListener('focus', handleFocus)
      window.removeEventListener('blur', handleBlur)
      document.removeEventListener('visibilitychange', handleVisibilityChange)
    }
  }, [launch?.id, launch?.startedAt, launch?.completed])

  if (!launch) {
    return null
  }

  const showExtendedHint = !launch.completed && elapsedSeconds >= 12
  const headline = launch.completed
    ? `${launch.name} is running`
    : `Starting ${launch.name}...`
  const subline = showExtendedHint
    ? `${launch.detail} First launches, game updates, or shader compilation can take up to a minute.`
    : launch.detail

  return (
    <div
      role="status"
      aria-live="polite"
      className="app-no-drag gm-pill-enter gm-card mx-6 mt-3 px-4 py-3"
    >
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-2.5">
          {launch.completed ? (
            <span
              aria-hidden="true"
              className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-[var(--r-xs)]"
              style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
            >
              <svg viewBox="0 0 16 16" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="2">
                <path d="M3.5 8.5L6.5 11.5L12.5 4.5" strokeLinecap="round" strokeLinejoin="round" />
              </svg>
            </span>
          ) : (
            <span
              className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-[var(--r-xs)]"
              style={{ backgroundColor: 'var(--accent-soft)', color: 'var(--accent-ink)' }}
            >
              <SpinnerIcon className="h-3.5 w-3.5" />
            </span>
          )}
          <div className="min-w-0">
            <div className="flex items-center gap-2">
              <span className="truncate text-[13px] font-semibold text-[var(--ink)]">
                {headline}
              </span>
              {!launch.completed && (
                <span className="rounded-[var(--r-xs)] bg-[var(--g-surface-alt)] px-1.5 py-0.5 text-[11px] font-medium text-[var(--muted)] tabular-nums">
                  {elapsedSeconds}s
                </span>
              )}
            </div>
            <p className="mt-0.5 text-[12px] leading-snug text-[var(--muted)]">{subline}</p>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-1.5">
          {!launch.completed && (
            <button
              type="button"
              disabled={isStopping}
              onClick={onStop}
              aria-label={`Stop ${launch.name}`}
              className="gm-btn-danger px-2.5 py-1 text-[12px]"
            >
              {isStopping ? 'Stopping...' : 'Stop'}
            </button>
          )}
          <button
            type="button"
            onClick={onDismiss}
            aria-label="Dismiss launch progress"
            className="gm-btn-secondary px-2.5 py-1 text-[12px]"
          >
            Dismiss
          </button>
        </div>
      </div>

      <div className="mt-2.5 h-1.5 w-full overflow-hidden rounded-full bg-[var(--line)]">
        <div
          className="h-full rounded-full transition-[width,background-color] duration-300 ease-[var(--ease-spring)]"
          style={{
            width: `${Math.max(8, Math.min(100, launch.progressPct))}%`,
            backgroundColor: launch.completed ? 'var(--ok)' : 'var(--accent)'
          }}
        />
      </div>
    </div>
  )
}
