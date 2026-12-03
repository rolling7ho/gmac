import { ArrowRightIcon } from '../icons/ArrowRightIcon'
import { CheckIcon, FolderIcon } from '../icons/OnboardingIcons'
import { stepParallaxClass, type DiscoveredBottle, type SlideDirection } from './types'

interface ImportPCsStepProps {
  isActive: boolean
  enterDirection: SlideDirection
  bottles: DiscoveredBottle[]
  selectedIds: string[]
  onToggleBottle: (id: string) => void
  onToggleAll: () => void
  onImportSelected: () => void
  onSkip: () => void
}

export function ImportPCsStep({
  isActive,
  enterDirection,
  bottles,
  selectedIds,
  onToggleBottle,
  onToggleAll,
  onImportSelected,
  onSkip
}: ImportPCsStepProps) {
  const allSelected = bottles.length > 0 && selectedIds.length === bottles.length

  return (
    <main className="relative z-10 flex flex-1 flex-col items-center justify-center overflow-y-auto px-8 pb-16">
      <div
        className={`flex flex-col items-center ${stepParallaxClass(isActive, enterDirection, 1) ?? ''}`}
      >
        <h2 className="gm-display text-center text-[36px] leading-tight text-[var(--ink)]">
          Import existing Spaces
        </h2>
        <p className="mt-2.5 max-w-lg text-center text-[15px] text-[var(--muted)]">
          Bottles from the original Whisky app are referenced in place without copying or moving
          game files.
        </p>
      </div>

      <div
        className={`gm-card mt-7 w-full max-w-lg p-5 ${
          stepParallaxClass(isActive, enterDirection, 2) ?? ''
        }`}
      >
        {bottles.length === 0 ? (
          <div className="flex flex-col items-center py-5 text-center">
            <span className="inline-flex h-10 w-10 items-center justify-center rounded-full bg-[var(--g-surface-alt)] text-[var(--muted)]">
              <FolderIcon className="h-5 w-5" />
            </span>
            <p className="mt-3 text-[15px] font-medium text-[var(--ink)]">
              No bottles from the original Whisky app were found.
            </p>
            <p className="mt-1 max-w-sm text-[13px] text-[var(--muted)]">
              You can import an existing Space folder at any time from File &gt; Import Space.
            </p>
          </div>
        ) : (
          <>
            <div className="flex items-center justify-between pb-3">
              <span className="text-[13px] font-medium text-[var(--muted)]">
                {bottles.length} discovered {bottles.length === 1 ? 'Space' : 'Spaces'}
              </span>
              <button
                type="button"
                onClick={onToggleAll}
                className="app-no-drag cursor-pointer text-[13px] font-medium text-[var(--accent-ink)] hover:underline"
              >
                {allSelected ? 'Deselect All' : 'Select All'}
              </button>
            </div>

            <div className="max-h-56 divide-y divide-[var(--line)] overflow-y-auto border-t border-[var(--line)]">
              {bottles.map((bottle) => {
                const isChecked = selectedIds.includes(bottle.id)
                return (
                  <button
                    key={bottle.id}
                    type="button"
                    aria-pressed={isChecked}
                    onClick={() => onToggleBottle(bottle.id)}
                    className="app-no-drag flex w-full cursor-pointer items-center gap-3 py-3 text-left transition-colors hover:bg-[var(--g-hover)]"
                  >
                    <span
                      className={`inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-md transition-colors ${
                        isChecked
                          ? 'bg-[var(--accent)] text-white'
                          : 'border border-[var(--line-strong)] bg-[var(--g-surface)]'
                      }`}
                    >
                      {isChecked ? <CheckIcon className="h-3.5 w-3.5" /> : null}
                    </span>

                    <span className="min-w-0 flex-1">
                      <span className="block text-[14px] font-medium text-[var(--ink)]">
                        {bottle.name}
                      </span>
                      <span className="mt-0.5 block truncate font-mono text-[12px] text-[var(--muted)]">
                        {bottle.path}
                      </span>
                    </span>
                  </button>
                )
              })}
            </div>
          </>
        )}
      </div>

      <div
        className={`mt-8 flex items-center gap-3 ${stepParallaxClass(isActive, enterDirection, 3) ?? ''}`}
      >
        {bottles.length > 0 ? (
          <>
            <button
              type="button"
              disabled={selectedIds.length === 0}
              onClick={onImportSelected}
              className="app-no-drag gm-btn-primary group rounded-full px-7 py-3 text-[15px]"
            >
              <span>Import Selected</span>
              <ArrowRightIcon className="h-4 w-4 transition-transform duration-200 group-hover:translate-x-0.5" />
            </button>

            <button
              type="button"
              onClick={onSkip}
              className="app-no-drag gm-btn-secondary rounded-full px-5 py-3 text-[14px]"
            >
              Skip
            </button>
          </>
        ) : (
          <button
            type="button"
            onClick={onSkip}
            className="app-no-drag gm-btn-primary group rounded-full px-7 py-3 text-[15px]"
          >
            <span>Continue</span>
            <ArrowRightIcon className="h-4 w-4 transition-transform duration-200 group-hover:translate-x-0.5" />
          </button>
        )}
      </div>
    </main>
  )
}
