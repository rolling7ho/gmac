import { ArrowRightIcon } from '../icons/ArrowRightIcon'
import { CheckIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { stepParallaxClass, type ComponentInstallStatus, type SlideDirection } from './types'

interface EngineSetupStepProps {
  isActive: boolean
  enterDirection: SlideDirection
  rosettaStatus: ComponentInstallStatus
  engineStatus: ComponentInstallStatus
  downloadProgress: number
  errorMessage?: string | null
  onInstall: () => void
  onRetry: () => void
  onContinue: () => void
}

function StatusPill({ status }: { status: ComponentInstallStatus }) {
  if (status === 'installed') {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--ok-soft)] px-2.5 py-1 text-xs font-medium text-[var(--ok)]">
        <CheckIcon className="h-3.5 w-3.5" />
        <span>Installed</span>
      </span>
    )
  }

  if (status === 'installing' || status === 'verifying' || status === 'checking') {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--accent-soft)] px-2.5 py-1 text-xs font-medium text-[var(--accent-ink)]">
        <SpinnerIcon className="h-3.5 w-3.5" />
        <span>Installing</span>
      </span>
    )
  }

  if (status === 'error') {
    return (
      <span className="inline-flex items-center rounded-full bg-[var(--danger-soft)] px-2.5 py-1 text-xs font-medium text-[var(--danger)]">
        Failed
      </span>
    )
  }

  return (
    <span className="inline-flex items-center rounded-full bg-[var(--g-surface-alt)] px-2.5 py-1 text-xs font-medium text-[var(--muted)]">
      Required
    </span>
  )
}

export function EngineSetupStep({
  isActive,
  enterDirection,
  rosettaStatus,
  engineStatus,
  downloadProgress,
  errorMessage,
  onInstall,
  onRetry,
  onContinue
}: EngineSetupStepProps) {
  const isReady = rosettaStatus === 'installed' && engineStatus === 'installed'
  const isBusy =
    rosettaStatus === 'installing' ||
    rosettaStatus === 'checking' ||
    engineStatus === 'installing' ||
    engineStatus === 'verifying' ||
    engineStatus === 'checking'

  const showProgress = engineStatus === 'installing' || engineStatus === 'verifying'
  const clampedProgress = Math.round(Math.min(100, Math.max(0, downloadProgress)))

  return (
    <main className="relative z-10 flex flex-1 flex-col items-center justify-center overflow-y-auto px-8 pb-16">
      <div
        className={`flex flex-col items-center ${stepParallaxClass(isActive, enterDirection, 1) ?? ''}`}
      >
        <h2 className="gm-display text-center text-[36px] leading-tight text-[var(--ink)]">
          Engine setup
        </h2>
        <p className="mt-2.5 max-w-lg text-center text-[15px] text-[var(--muted)]">
          Gmac requires specific engines to run Windows games.
        </p>
      </div>

      <div
        className={`gm-card mt-7 w-full max-w-lg divide-y divide-[var(--line)] px-5 ${
          stepParallaxClass(isActive, enterDirection, 2) ?? ''
        }`}
      >
        <div className="flex items-center justify-between gap-4 py-4">
          <p className="text-[15px] font-medium text-[var(--ink)]">Rosetta 2</p>
          <div className="shrink-0">
            <StatusPill key={isActive ? `r-${rosettaStatus}` : 'r-idle'} status={rosettaStatus} />
          </div>
        </div>

        <div className="py-4">
          <div className="flex items-center justify-between gap-4">
            <p className="text-[15px] font-medium text-[var(--ink)]">Gmac Windows Engine</p>
            <div className="shrink-0">
              <StatusPill key={isActive ? `e-${engineStatus}` : 'e-idle'} status={engineStatus} />
            </div>
          </div>

          {showProgress ? (
            <div className="mt-3.5 flex items-center gap-3">
              <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-[var(--g-surface-alt)]">
                <div
                  className="h-full rounded-full bg-[var(--accent)] transition-all duration-200"
                  style={{ width: `${clampedProgress}%` }}
                />
              </div>
              <span className="w-10 text-right font-mono text-xs text-[var(--muted)] tabular-nums">
                {clampedProgress}%
              </span>
            </div>
          ) : null}
        </div>
      </div>

      {errorMessage ? (
        <div
          role="alert"
          className="mt-4 flex w-full max-w-lg items-center justify-between gap-3 rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-3 text-[13px] text-[var(--danger)]"
        >
          <span>{errorMessage}</span>
          <button
            type="button"
            onClick={onRetry}
            className="app-no-drag shrink-0 cursor-pointer font-medium underline underline-offset-2"
          >
            Retry
          </button>
        </div>
      ) : null}

      <div
        className={`mt-8 flex items-center gap-3 ${stepParallaxClass(isActive, enterDirection, 3) ?? ''}`}
      >
        {isReady ? (
          <button
            type="button"
            onClick={onContinue}
            className="app-no-drag gm-btn-primary group rounded-full px-7 py-3 text-[15px]"
          >
            <span>Continue</span>
            <ArrowRightIcon className="h-4 w-4 transition-transform duration-200 group-hover:translate-x-0.5" />
          </button>
        ) : (
          <button
            type="button"
            disabled={isBusy}
            onClick={onInstall}
            className="app-no-drag gm-btn-primary rounded-full px-7 py-3 text-[15px]"
          >
            {isBusy ? (
              <>
                <SpinnerIcon className="h-4 w-4" />
                <span>Installing...</span>
              </>
            ) : (
              <span>Install</span>
            )}
          </button>
        )}
      </div>
    </main>
  )
}
