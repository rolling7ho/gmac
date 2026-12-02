import { useEffect, useState } from 'react'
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

  useEffect(() => {
    if (!launch || launch.completed) {
      return
    }
    const updateElapsed = () => {
      setElapsedSeconds(Math.max(0, Math.floor((Date.now() - launch.startedAt) / 1000)))
    }
    updateElapsed()
    const timer = window.setInterval(updateElapsed, 1000)
    return () => {
      window.clearInterval(timer)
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
      className="app-no-drag mx-6 mt-3 mb-1 rounded-2xl border border-[#713131]/18 bg-[#FAF9F8] px-4 py-3 shadow-[0_6px_20px_rgba(22,18,18,0.06)]"
    >
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-3">
          {launch.completed ? (
            <span
              aria-hidden="true"
              className="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-emerald-500/15 text-emerald-700"
            >
              <svg viewBox="0 0 16 16" className="h-4 w-4" fill="none" stroke="currentColor" strokeWidth="2">
                <path d="M3.5 8.5L6.5 11.5L12.5 4.5" strokeLinecap="round" strokeLinejoin="round" />
              </svg>
            </span>
          ) : (
            <span className="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-[#713131]/10 text-[#713131]">
              <SpinnerIcon className="h-4 w-4" />
            </span>
          )}
          <div className="min-w-0">
            <div className="flex items-center gap-2">
              <span className="truncate text-[13.5px] font-semibold text-[#161212]">
                {headline}
              </span>
              {!launch.completed && (
                <span className="rounded-full bg-[#161212]/[0.06] px-2 py-0.5 text-[11px] font-medium text-[#5e5454] tabular-nums">
                  {elapsedSeconds}s
                </span>
              )}
            </div>
            <p className="mt-0.5 text-[12px] leading-snug text-[#5e5454]">{subline}</p>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-2">
          {!launch.completed && (
            <button
              type="button"
              disabled={isStopping}
              onClick={onStop}
              aria-label={`Stop ${launch.name}`}
              className="cursor-pointer rounded-full border border-[#713131]/25 bg-white px-3 py-1 text-[12px] font-medium text-[#713131] transition-colors hover:bg-[#713131]/8 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {isStopping ? 'Stopping...' : 'Stop'}
            </button>
          )}
          <button
            type="button"
            onClick={onDismiss}
            aria-label="Dismiss launch progress"
            className="cursor-pointer rounded-full px-2.5 py-1 text-[12px] font-medium text-[#5e5454] transition-colors hover:bg-[#161212]/[0.06] hover:text-[#161212]"
          >
            Dismiss
          </button>
        </div>
      </div>

      <div className="mt-2.5 h-1.5 w-full overflow-hidden rounded-full bg-[#161212]/[0.08]">
        <div
          className={`h-full rounded-full transition-all duration-500 ease-out ${
            launch.completed ? 'bg-emerald-600' : 'bg-[#713131]'
          }`}
          style={{ width: `${Math.max(8, Math.min(100, launch.progressPct))}%` }}
        />
      </div>
    </div>
  )
}
