import { useEffect, useState } from 'react'
import type { BottleSummary, GameDbEntryItem } from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import { SearchIcon } from '../icons/SidebarIcons'

interface GameDbTabProps {
  pcs: BottleSummary[]
}

export function GameDbTab({ pcs }: GameDbTabProps) {
  const [query, setQuery] = useState('')
  const [entries, setEntries] = useState<GameDbEntryItem[]>([])
  const [targetBottlePath, setTargetBottlePath] = useState(pcs[0]?.path ?? '')
  const [applyingEntryId, setApplyingEntryId] = useState<string | null>(null)
  const [appliedMessage, setAppliedMessage] = useState<string | null>(null)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  useEffect(() => {
    if (!targetBottlePath && pcs.length > 0) {
      setTargetBottlePath(pcs[0].path)
    }
  }, [pcs, targetBottlePath])

  useEffect(() => {
    if (!window.gmac) {
      return
    }
    const timer = window.setTimeout(() => {
      void window.gmac
        ?.listGameDb(query.trim() ? { query: query.trim() } : undefined)
        .then((res) => setEntries(res.entries))
        .catch(() => {})
    }, 120)
    return () => window.clearTimeout(timer)
  }, [query])

  const handleApplyEntry = async (entry: GameDbEntryItem) => {
    if (!targetBottlePath || !window.gmac || applyingEntryId !== null) {
      return
    }
    const def = entry.variants.find((variant) => variant.isDefault) ?? entry.variants[0]
    if (!def) {
      return
    }
    setApplyingEntryId(entry.id)
    setErrorMessage(null)
    setAppliedMessage(null)
    try {
      const res = await window.gmac.applyGameDb({
        bottlePath: targetBottlePath,
        entryId: entry.id,
        variantId: def.id
      })
      setAppliedMessage(
        `Applied "${entry.title}" (${def.label}): ${res.appliedCount} settings updated.`
      )
    } catch (error) {
      setErrorMessage(
        error instanceof Error ? error.message : `Unable to apply preset for ${entry.title}.`
      )
    } finally {
      setApplyingEntryId(null)
    }
  }

  return (
    <div className="mt-4 space-y-4">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 p-3.5">
        <label className="relative flex min-w-[220px] flex-1 items-center">
          <SearchIcon className="pointer-events-none absolute left-3 h-3.5 w-3.5 text-[var(--muted)]" />
          <input
            type="search"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            placeholder="Search verified GameDB compatibility presets..."
            aria-label="Search GameDB"
            className="app-no-drag gm-input w-full pl-8"
          />
        </label>

        {pcs.length > 0 && (
          <select
            aria-label="Target Space for GameDB presets"
            value={targetBottlePath}
            onChange={(event) => setTargetBottlePath(event.target.value)}
            className="app-no-drag gm-select"
          >
            {pcs.map((pc) => (
              <option key={pc.path} value={pc.path}>
                Apply to: {pc.name}
              </option>
            ))}
          </select>
        )}
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2.5 text-[12.5px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      {appliedMessage && (
        <div
          role="status"
          className="rounded-[var(--r-md)] border border-[var(--ok-border)] bg-[var(--ok-soft)] px-4 py-2.5 text-[12.5px] font-medium text-[var(--ok)]"
        >
          {appliedMessage}
        </div>
      )}

      <div className="gm-card divide-y divide-[var(--line)] px-4">
        {entries.map((entry) => {
          const isApplying = applyingEntryId === entry.id
          return (
            <div
              key={entry.id}
              className="flex flex-wrap items-start justify-between gap-3 py-3.5"
            >
              <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="text-[13.5px] font-semibold text-[var(--ink)]">
                    {entry.title}
                  </span>
                  <span className="rounded border border-[var(--line)] bg-[var(--g-surface-alt)] px-2 py-0.5 text-[11px] font-medium text-[var(--muted)]">
                    {entry.ratingLabel}
                  </span>
                  {entry.steamAppId != null && (
                    <span className="font-mono text-[11px] text-[var(--muted)] tabular-nums">
                      App {entry.steamAppId}
                    </span>
                  )}
                </div>
                {entry.notes[0] && (
                  <p className="mt-1 text-[12px] text-[var(--muted)]">{entry.notes[0]}</p>
                )}
              </div>

              {entry.variants.length > 0 && (
                <button
                  type="button"
                  disabled={!targetBottlePath || applyingEntryId !== null}
                  onClick={() => void handleApplyEntry(entry)}
                  className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12px]"
                >
                  {isApplying && <SpinnerIcon className="h-3 w-3" />}
                  <span>{isApplying ? 'Applying...' : 'Apply Default'}</span>
                </button>
              )}
            </div>
          )
        })}
        {entries.length === 0 && (
          <div className="py-8 text-center text-[13px] text-[var(--muted)]">
            No GameDB entries matched your filter.
          </div>
        )}
      </div>
    </div>
  )
}
