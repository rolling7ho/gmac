import { useState } from 'react'
import type { DllOverrideEntry, DllOverrideMode } from '../../../../shared/ipc'

interface DllOverridesEditorProps {
  entries: DllOverrideEntry[]
  onChange: (entries: DllOverrideEntry[]) => void
}

const MODE_LABELS: { value: DllOverrideMode; label: string }[] = [
  { value: 'n,b', label: 'Native then Builtin (n,b)' },
  { value: 'b,n', label: 'Builtin then Native (b,n)' },
  { value: 'n', label: 'Native only (n)' },
  { value: 'b', label: 'Builtin only (b)' },
  { value: '', label: 'Disabled' }
]

export function DllOverridesEditor({ entries, onChange }: DllOverridesEditorProps) {
  const [dllName, setDllName] = useState('')
  const [mode, setMode] = useState<DllOverrideMode>('n,b')

  const handleAdd = () => {
    const cleaned = dllName
      .trim()
      .replace(/\.dll$/i, '')
      .toLowerCase()
    if (!cleaned) {
      return
    }
    const filtered = entries.filter((item) => item.dllName.toLowerCase() !== cleaned)
    onChange([...filtered, { dllName: cleaned, mode }])
    setDllName('')
  }

  const handleModeChange = (targetName: string, nextMode: DllOverrideMode) => {
    onChange(
      entries.map((item) =>
        item.dllName === targetName ? { ...item, mode: nextMode } : item
      )
    )
  }

  const handleRemove = (targetName: string) => {
    onChange(entries.filter((item) => item.dllName !== targetName))
  }

  return (
    <div className="gm-card p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="gm-label">DLL Overrides</h3>
          <p className="mt-1 text-[12px] text-[var(--muted)]">
            Control whether Wine uses native Windows DLLs or builtin Wine implementations.
          </p>
        </div>
      </div>

      <div className="mt-3.5 flex flex-wrap items-center gap-2">
        <input
          type="text"
          value={dllName}
          onChange={(event) => setDllName(event.target.value)}
          onKeyDown={(event) => {
            if (event.key === 'Enter') {
              event.preventDefault()
              handleAdd()
            }
          }}
          placeholder="e.g. d3dcompiler_47"
          aria-label="DLL name without .dll suffix"
          className="app-no-drag gm-input min-w-[160px] flex-1"
        />
        <select
          aria-label="DLL override mode"
          value={mode}
          onChange={(event) => setMode(event.target.value as DllOverrideMode)}
          className="app-no-drag gm-select"
        >
          {MODE_LABELS.map((option) => (
            <option key={option.label} value={option.value}>
              {option.label}
            </option>
          ))}
        </select>
        <button
          type="button"
          onClick={handleAdd}
          disabled={!dllName.trim()}
          className="app-no-drag gm-btn-primary px-3.5 py-1.5 text-[12.5px]"
        >
          Add Override
        </button>
      </div>

      {entries.length > 0 ? (
        <div className="mt-3 divide-y divide-[var(--line)] rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3">
          {entries.map((entry) => (
            <div
              key={entry.dllName}
              className="flex flex-wrap items-center justify-between gap-2 py-2.5"
            >
              <span className="font-mono text-[12.5px] font-medium text-[var(--ink)]">
                {entry.dllName}.dll
              </span>
              <div className="flex items-center gap-2">
                <select
                  aria-label={`Override mode for ${entry.dllName}`}
                  value={entry.mode}
                  onChange={(event) =>
                    handleModeChange(entry.dllName, event.target.value as DllOverrideMode)
                  }
                  className="app-no-drag gm-select py-1 text-[12px]"
                >
                  {MODE_LABELS.map((option) => (
                    <option key={option.label} value={option.value}>
                      {option.label}
                    </option>
                  ))}
                </select>
                <button
                  type="button"
                  onClick={() => handleRemove(entry.dllName)}
                  className="app-no-drag gm-btn-danger px-2 py-1 text-[12px]"
                >
                  Remove
                </button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="mt-3 rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3.5 py-2.5 text-[12px] text-[var(--muted)]">
          No custom DLL overrides configured for this Space.
        </div>
      )}
    </div>
  )
}
