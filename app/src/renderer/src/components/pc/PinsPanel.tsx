import { useCallback, useEffect, useState } from 'react'
import type { BottlePinItem, BottleSummary } from '../../../../shared/ipc'
import { FolderOpenIcon, PlayTriangleIcon } from '../icons/SidebarIcons'

interface PinsPanelProps {
  pc: BottleSummary
  isManagedPc: boolean
  onRunExecutable: (pc: BottleSummary, programPath: string) => Promise<void>
}

export function PinsPanel({ pc, isManagedPc, onRunExecutable }: PinsPanelProps) {
  const [pins, setPins] = useState<BottlePinItem[]>([])
  const [isLoading, setIsLoading] = useState(true)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  const refreshPins = useCallback(async () => {
    if (!isManagedPc || !window.gmac) {
      setIsLoading(false)
      return
    }
    try {
      const res = await window.gmac.listBottlePins(pc.path)
      setPins(res.pins)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to load pins.')
    } finally {
      setIsLoading(false)
    }
  }, [pc.path, isManagedPc])

  useEffect(() => {
    void refreshPins()
  }, [refreshPins])

  const handleAddPin = async () => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    try {
      setErrorMessage(null)
      const exePath = await window.gmac.pickExecutableFile(pc.path)
      if (!exePath) {
        return
      }
      const res = await window.gmac.addBottlePin(pc.path, exePath)
      setPins(res.pins)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Failed to pin executable.')
    }
  }

  const handleRemovePin = async (programPath: string) => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    try {
      setErrorMessage(null)
      const res = await window.gmac.removeBottlePin(pc.path, programPath)
      setPins(res.pins)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Failed to remove pin.')
    }
  }

  return (
    <div className="mt-5 space-y-4">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 px-4 py-3.5">
        <div>
          <div className="text-[14px] font-semibold text-[var(--ink)]">Pinned Programs</div>
          <p className="mt-0.5 text-[12px] text-[var(--muted)]">
            Pin non-Steam executables inside {pc.name} so they appear across Gmac Home and Library.
          </p>
        </div>
        <button
          type="button"
          disabled={!isManagedPc}
          onClick={() => void handleAddPin()}
          className="app-no-drag gm-btn-primary px-3.5 py-1.5 text-[12.5px]"
        >
          <FolderOpenIcon className="h-3.5 w-3.5" />
          <span>Pin Executable...</span>
        </button>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2 text-[12.5px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      {pins.length > 0 ? (
        <div className="gm-card divide-y divide-[var(--line)] px-4">
          {pins.map((pin) => (
            <div
              key={pin.path}
              className="flex flex-wrap items-center justify-between gap-3 py-3"
            >
              <div className="min-w-0 flex-1">
                <div className="text-[13.5px] font-semibold text-[var(--ink)]">{pin.name}</div>
                <div className="mt-0.5 truncate font-mono text-[11.5px] text-[var(--muted)]">
                  {pin.path}
                </div>
              </div>

              <div className="flex shrink-0 items-center gap-2">
                <button
                  type="button"
                  onClick={() => void onRunExecutable(pc, pin.path)}
                  className="app-no-drag gm-btn-primary px-3 py-1 text-[12px]"
                >
                  <PlayTriangleIcon className="h-3 w-3" />
                  <span>Launch</span>
                </button>
                <button
                  type="button"
                  onClick={() => void handleRemovePin(pin.path)}
                  className="app-no-drag gm-btn-danger px-2.5 py-1 text-[12px]"
                >
                  Unpin
                </button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="gm-card px-5 py-6 text-center text-[12.5px] text-[var(--muted)]">
          {isLoading ? 'Loading pinned programs...' : 'No executables pinned in this Space yet.'}
        </div>
      )}
    </div>
  )
}
