import { useEffect, useState } from 'react'
import type {
  BottleSummary,
  TroubleshootCategoryItem,
  TroubleshootFixResult,
  TroubleshootRunResult
} from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'

interface TroubleshooterTabProps {
  pcs: BottleSummary[]
}

export function TroubleshooterTab({ pcs }: TroubleshooterTabProps) {
  const [selectedBottlePath, setSelectedBottlePath] = useState(pcs[0]?.path ?? '')
  const [categories, setCategories] = useState<TroubleshootCategoryItem[]>([])
  const [runResult, setRunResult] = useState<TroubleshootRunResult | null>(null)
  const [appliedFix, setAppliedFix] = useState<TroubleshootFixResult | null>(null)
  const [isRunning, setIsRunning] = useState(false)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  useEffect(() => {
    if (!selectedBottlePath && pcs.length > 0) {
      setSelectedBottlePath(pcs[0].path)
    }
  }, [pcs, selectedBottlePath])

  useEffect(() => {
    if (!window.gmac) {
      return
    }
    void window.gmac
      .listTroubleshootCategories()
      .then((res) => setCategories(res.categories.filter((cat) => cat.hasFlow)))
      .catch(() => {})
  }, [])

  const startFlow = async (categoryId: string, nodeId?: string) => {
    if (!selectedBottlePath || !window.gmac) {
      return
    }
    setIsRunning(true)
    setErrorMessage(null)
    if (!nodeId) {
      setAppliedFix(null)
    }
    try {
      const res = await window.gmac.runTroubleshootFlow({
        bottlePath: selectedBottlePath,
        category: categoryId,
        ...(nodeId ? { nodeId } : {})
      })
      setRunResult(res)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Guided check failed.')
    } finally {
      setIsRunning(false)
    }
  }

  const handleApplyFix = async () => {
    if (!runResult?.node?.fixId || !selectedBottlePath || !window.gmac) {
      return
    }
    setIsRunning(true)
    try {
      const fixRes = await window.gmac.applyTroubleshootFix({
        bottlePath: selectedBottlePath,
        fixId: runResult.node.fixId,
        params: runResult.node.params
      })
      setAppliedFix(fixRes)
      const nextId = runResult.node.on.applied ?? runResult.node.on.default
      if (nextId) {
        await startFlow(runResult.category, nextId)
      }
    } finally {
      setIsRunning(false)
    }
  }

  const handleUndo = async () => {
    if (!appliedFix || !selectedBottlePath || !window.gmac) {
      return
    }
    await window.gmac.undoTroubleshootFix({
      bottlePath: selectedBottlePath,
      fixId: appliedFix.fixId,
      beforeValue: appliedFix.beforeValue,
      afterValue: appliedFix.afterValue
    })
    setAppliedFix(null)
  }

  return (
    <div className="mt-4 space-y-4">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 px-4 py-3">
        <div>
          <h2 className="text-[14px] font-semibold text-[var(--ink)]">Guided Troubleshooter</h2>
          <p className="mt-0.5 text-[12px] text-[var(--muted)]">
            Pick a symptom to run automated Wine environment checks and apply reversible fixes.
          </p>
        </div>

        <select
          aria-label="Space to troubleshoot"
          value={selectedBottlePath}
          onChange={(event) => {
            setSelectedBottlePath(event.target.value)
            setRunResult(null)
            setAppliedFix(null)
          }}
          className="app-no-drag gm-select"
        >
          {pcs.length === 0 ? (
            <option value="">No Spaces created</option>
          ) : (
            pcs.map((pc) => (
              <option key={pc.path} value={pc.path}>
                {pc.name}
              </option>
            ))
          )}
        </select>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2.5 text-[12.5px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {categories.map((cat) => (
          <button
            key={cat.id}
            type="button"
            disabled={!selectedBottlePath || isRunning}
            onClick={() => void startFlow(cat.id)}
            className="app-no-drag gm-card-link flex items-center justify-between px-4 py-3.5 text-left disabled:opacity-55"
          >
            <span className="text-[13px] font-medium text-[var(--ink)]">{cat.title}</span>
            <span className="text-[12px] font-semibold text-[var(--accent-ink)]">Run</span>
          </button>
        ))}
      </div>

      {isRunning && (
        <div className="gm-card flex items-center gap-2 px-5 py-4 text-[13px] text-[var(--muted)]">
          <SpinnerIcon className="h-4 w-4" />
          <span>Running guided checks...</span>
        </div>
      )}

      {runResult && !isRunning && (
        <div className="gm-card space-y-4 p-5">
          {runResult.executedChecks.length > 0 && (
            <div className="space-y-2">
              <div className="gm-label">Automated check results</div>
              {runResult.executedChecks.map((check) => (
                <div
                  key={`${check.nodeId}-${check.checkId}`}
                  className="gm-card-alt flex flex-wrap items-center justify-between gap-2 px-3.5 py-2.5"
                >
                  <div>
                    <div className="text-[13px] font-medium text-[var(--ink)]">{check.title}</div>
                    <div className="text-[12px] text-[var(--muted)]">{check.summary}</div>
                  </div>
                  <span
                    className={`rounded-full px-2.5 py-0.5 text-[11px] font-semibold capitalize ${
                      check.outcome === 'pass' || check.outcome === 'already_configured'
                        ? 'bg-[var(--ok-soft)] text-[var(--ok)]'
                        : check.outcome === 'fail'
                          ? 'bg-[var(--warn-soft)] text-[var(--warn)]'
                          : 'bg-[var(--g-surface)] text-[var(--muted)]'
                    }`}
                  >
                    {check.outcome.replace('_', ' ')}
                  </span>
                </div>
              ))}
            </div>
          )}

          {runResult.node && (
            <div className="gm-card-alt p-4">
              <div className="text-[14px] font-semibold text-[var(--ink)]">
                {runResult.node.title ?? 'Next Step'}
              </div>
              {runResult.node.description && (
                <p className="mt-1 text-[12.5px] text-[var(--muted)]">
                  {runResult.node.description}
                </p>
              )}

              {runResult.node.fixPreview && (
                <div className="mt-3 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface)] px-3 py-2 text-[12px]">
                  <span className="font-medium text-[var(--ink)]">
                    {runResult.node.fixPreview.settingName}:
                  </span>{' '}
                  <span className="font-mono text-[var(--muted)]">
                    {runResult.node.fixPreview.currentValue} &rarr;{' '}
                    <strong className="text-[var(--accent-ink)]">
                      {runResult.node.fixPreview.newValue}
                    </strong>
                  </span>
                </div>
              )}

              <div className="mt-4 flex flex-wrap items-center gap-2">
                {runResult.node.type === 'fix' && runResult.node.fixId && (
                  <button
                    type="button"
                    onClick={() => void handleApplyFix()}
                    className="app-no-drag gm-btn-primary px-4 py-2 text-[12.5px]"
                  >
                    Apply Recommended Fix
                  </button>
                )}

                {runResult.node.type === 'verify' &&
                  Object.entries(runResult.node.on).map(([label, targetNodeId]) => (
                    <button
                      key={label}
                      type="button"
                      onClick={() => void startFlow(runResult.category, targetNodeId)}
                      className="app-no-drag gm-btn-secondary px-3.5 py-1.5 text-[12.5px]"
                    >
                      {label === 'fixed'
                        ? 'Issue Resolved'
                        : label === 'not_fixed'
                          ? 'Still Broken'
                          : `Continue (${label})`}
                    </button>
                  ))}

                {appliedFix && (
                  <button
                    type="button"
                    onClick={() => void handleUndo()}
                    className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12px]"
                  >
                    Undo Fix
                  </button>
                )}
              </div>
            </div>
          )}
        </div>
      )}
    </div>
  )
}
