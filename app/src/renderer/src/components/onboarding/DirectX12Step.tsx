import { ArrowRightIcon } from '../icons/ArrowRightIcon'
import { CheckIcon, ExternalLinkIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { stepParallaxClass, type SlideDirection } from './types'

interface DirectX12StepProps {
  isActive: boolean
  enterDirection: SlideDirection
  installed: boolean
  installing: boolean
  detectedFileName: string | null
  errorMessage?: string | null
  onDownloadFromApple: () => void
  onChooseFile: () => void
  onInstallDetected: () => void
  onContinue: () => void
  onSkip: () => void
}

export function DirectX12Step({
  isActive,
  enterDirection,
  installed,
  installing,
  detectedFileName,
  errorMessage,
  onDownloadFromApple,
  onChooseFile,
  onInstallDetected,
  onContinue,
  onSkip
}: DirectX12StepProps) {
  return (
    <main className="relative z-10 flex flex-1 flex-col items-center justify-center overflow-y-auto px-8 pb-16">
      <div
        className={`flex flex-col items-center ${stepParallaxClass(isActive, enterDirection, 1) ?? ''}`}
      >
        <h2 className="gm-display text-center text-[36px] leading-tight text-[var(--ink)]">
          Modern title support
        </h2>
        <p className="mt-2.5 max-w-lg text-center text-[15px] text-[var(--muted)]">
          Some modern titles require Apple&apos;s Game Porting Toolkit to run.
        </p>
      </div>

      <div
        className={`gm-card mt-7 w-full max-w-lg p-5 ${
          stepParallaxClass(isActive, enterDirection, 2) ?? ''
        }`}
      >
        {installed ? (
          <div className="flex items-center gap-3 text-[15px] font-medium text-[var(--ok)]">
            <span className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-[var(--ok-soft)]">
              <CheckIcon key={isActive ? 'dx12-check' : 'dx12-idle'} className="h-4 w-4" />
            </span>
            <span>Apple Game Porting Toolkit is installed and ready.</span>
          </div>
        ) : (
          <>
            <p className="text-[14px] leading-relaxed text-[var(--muted)]">
              Sign in with your Apple Account, and download the &ldquo;Game Porting Toolkit
              4.0&rdquo;.
            </p>

            <div className="mt-4 flex flex-wrap items-center gap-2.5">
              {detectedFileName ? (
                <button
                  type="button"
                  disabled={installing}
                  onClick={onInstallDetected}
                  className="app-no-drag gm-btn-primary rounded-full px-4 py-2 text-[13px]"
                >
                  {installing ? (
                    <>
                      <SpinnerIcon className="h-3.5 w-3.5" />
                      <span>Installing...</span>
                    </>
                  ) : (
                    <span>Install Game Porting Toolkit</span>
                  )}
                </button>
              ) : (
                <button
                  type="button"
                  disabled={installing}
                  onClick={onDownloadFromApple}
                  className="app-no-drag gm-btn-primary rounded-full px-4 py-2 text-[13px]"
                >
                  {installing ? (
                    <>
                      <SpinnerIcon className="h-3.5 w-3.5" />
                      <span>Installing...</span>
                    </>
                  ) : (
                    <>
                      <span>Download from Apple</span>
                      <ExternalLinkIcon className="h-3.5 w-3.5" />
                    </>
                  )}
                </button>
              )}

              <button
                type="button"
                disabled={installing}
                onClick={onChooseFile}
                className="app-no-drag gm-btn-secondary rounded-full px-4 py-2 text-[13px]"
              >
                Choose File...
              </button>
            </div>
          </>
        )}
      </div>

      {errorMessage ? (
        <div
          role="alert"
          className="mt-4 w-full max-w-lg rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-3 text-[13px] text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      ) : null}

      <div
        className={`mt-8 flex items-center gap-3 ${stepParallaxClass(isActive, enterDirection, 3) ?? ''}`}
      >
        {installed ? (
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
            disabled={installing}
            onClick={onSkip}
            className="app-no-drag gm-btn-secondary rounded-full px-5 py-3 text-[14px]"
          >
            Skip for now
          </button>
        )}
      </div>
    </main>
  )
}
