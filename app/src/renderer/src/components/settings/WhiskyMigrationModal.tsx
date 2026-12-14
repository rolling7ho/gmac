import { useState } from 'react'
import type { DiscoveredBottle } from '../../../../shared/ipc'

interface WhiskyMigrationModalProps {
  bottles: DiscoveredBottle[]
  onClose: () => void
  onImported: (count: number) => void
}

export function WhiskyMigrationModal({
  bottles,
  onClose,
  onImported
}: WhiskyMigrationModalProps) {
  const [selected, setSelected] = useState<string[]>(bottles.map((item) => item.path))
  const [isImporting, setIsImporting] = useState(false)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  const togglePath = (path: string) => {
    setSelected((prev) =>
      prev.includes(path) ? prev.filter((item) => item !== path) : [...prev, path]
    )
  }

  const handleImport = async () => {
    if (!window.gmac || selected.length === 0) {
      return
    }
    setIsImporting(true)
    setErrorMessage(null)
    try {
      const res = await window.gmac.importLegacyBottles(selected)
      onImported(res.importedCount)
      onClose()
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to import Whisky bottles.')
    } finally {
      setIsImporting(false)
    }
  }

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="whisky-migration-title"
      className="gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4 backdrop-blur-[5px]"
      onClick={onClose}
    >
      <div
        className="app-no-drag gm-modal-panel w-full max-w-md rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-6 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
        onClick={(event) => event.stopPropagation()}
      >
        <h2 id="whisky-migration-title" className="text-[17px] font-bold text-[var(--ink)]">
          Migrate from Original Whisky
        </h2>
        <p className="mt-1 text-[13px] leading-relaxed text-[var(--muted)]">
          Import existing Whisky bottles into Gmac in place without duplicating game files.
        </p>

        {bottles.length > 0 ? (
          <div className="mt-4 max-h-60 divide-y divide-[var(--line)] overflow-y-auto rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3.5">
            {bottles.map((bottle) => {
              const checked = selected.includes(bottle.path)
              return (
                <label
                  key={bottle.id}
                  className="flex cursor-pointer items-start gap-3 py-2.5"
                >
                  <input
                    type="checkbox"
                    checked={checked}
                    onChange={() => togglePath(bottle.path)}
                    className="mt-1 h-4 w-4 accent-[var(--accent)]"
                  />
                  <div className="min-w-0 flex-1">
                    <div className="text-[13px] font-semibold text-[var(--ink)]">{bottle.name}</div>
                    <div className="truncate font-mono text-[11px] text-[var(--muted)]">
                      {bottle.path}
                    </div>
                  </div>
                </label>
              )
            })}
          </div>
        ) : (
          <div className="mt-4 rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-4 py-6 text-center text-[12.5px] text-[var(--muted)]">
            No unimported Whisky bottles were detected on this Mac.
          </div>
        )}

        {errorMessage && (
          <div
            role="alert"
            className="mt-3 rounded-[var(--r-sm)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-3 py-2 text-[12px] text-[var(--danger)]"
          >
            {errorMessage}
          </div>
        )}

        <div className="mt-5 flex justify-end gap-2.5">
          <button
            type="button"
            onClick={onClose}
            className="app-no-drag gm-btn-secondary px-4 py-2 text-[13px]"
          >
            Cancel
          </button>
          {bottles.length > 0 && (
            <button
              type="button"
              disabled={isImporting || selected.length === 0}
              onClick={() => void handleImport()}
              className="app-no-drag gm-btn-primary px-4 py-2 text-[13px]"
            >
              {isImporting ? 'Importing...' : `Import (${selected.length})`}
            </button>
          )}
        </div>
      </div>
    </div>
  )
}
