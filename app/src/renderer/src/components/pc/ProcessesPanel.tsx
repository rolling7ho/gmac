import { useCallback, useEffect, useRef, useState } from 'react'
import type { BottleProcessItem } from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'

interface ProcessesPanelProps {
  bottlePath: string
  bottleName: string
  isManagedPc: boolean
}

export function ProcessesPanel({ bottlePath, bottleName, isManagedPc }: ProcessesPanelProps) {
  const [running, setRunning] = useState(false)
  const [processes, setProcesses] = useState<BottleProcessItem[]>([])
  const [isLoading, setIsLoading] = useState(true)
  const [busyPid, setBusyPid] = useState<number | null>(null)
  const [isKillingBottle, setIsKillingBottle] = useState(false)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)
  const inFlightRef = useRef(false)
  const isWindowActiveRef = useRef(!document.hidden && document.hasFocus())

  const refreshProcesses = useCallback(async () => {
    if (!isManagedPc || !window.gmac || inFlightRef.current) {
      if (!isManagedPc || !window.gmac) {
        setIsLoading(false)
      }
      return
    }
    inFlightRef.current = true
    try {
      setErrorMessage(null)
      const res = await window.gmac.listBottleProcesses(bottlePath)
      setRunning(res.running)
      setProcesses(res.processes)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to query running processes.')
    } finally {
      inFlightRef.current = false
      setIsLoading(false)
    }
  }, [bottlePath, isManagedPc])

  useEffect(() => {
    let timer: number | null = null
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
      if (timer === null) {
        timer = window.setInterval(() => {
          if (!document.hidden && isWindowActiveRef.current) {
            void refreshProcesses()
          } else {
            stopTimer()
          }
        }, 3000)
      }
    }
    void refreshProcesses()
    syncTimer()
    const handleFocus = () => {
      isWindowActiveRef.current = true
      syncTimer()
      if (!document.hidden) {
        void refreshProcesses()
      }
    }
    const handleBlur = () => {
      isWindowActiveRef.current = false
      syncTimer()
    }
    const handleVisibilityChange = () => {
      syncTimer()
      if (!document.hidden && isWindowActiveRef.current) {
        void refreshProcesses()
      }
    }
    const unsubscribeActivity = window.gmac?.onWindowActivity?.((active) => {
      isWindowActiveRef.current = active
      syncTimer()
      if (active && !document.hidden) {
        void refreshProcesses()
      }
    })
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
  }, [refreshProcesses])

  const handleKillProcess = async (pid: number, force: boolean) => {
    if (!window.gmac) {
      return
    }
    setBusyPid(pid)
    try {
      await window.gmac.killBottleProcess(bottlePath, pid, force)
      await refreshProcesses()
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Failed to terminate process.')
    } finally {
      setBusyPid(null)
    }
  }

  const handleKillAll = async () => {
    if (!window.gmac) {
      return
    }
    setIsKillingBottle(true)
    try {
      await window.gmac.killBottle(bottlePath)
      await refreshProcesses()
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Failed to stop Space processes.')
    } finally {
      setIsKillingBottle(false)
    }
  }

  if (!isManagedPc) {
    return (
      <div className="gm-card mt-5 px-5 py-6 text-center text-[12.5px] text-[var(--muted)]">
        Live process inspection is unavailable for preview Spaces.
      </div>
    )
  }

  return (
    <div className="mt-5 space-y-3.5">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 px-4 py-3">
        <div>
          <div className="flex items-center gap-2 text-[13.5px] font-semibold text-[var(--ink)]">
            <span>{running ? 'Wineserver Active' : 'Space Idle'}</span>
            <span
              className={`rounded px-2 py-0.5 text-[11px] font-medium tabular-nums ${
                running
                  ? 'bg-[var(--ok-soft)] text-[var(--ok)]'
                  : 'bg-[var(--g-surface-alt)] text-[var(--muted)]'
              }`}
            >
              {processes.length} {processes.length === 1 ? 'process' : 'processes'}
            </span>
          </div>
          <p className="mt-0.5 text-[12px] text-[var(--muted)]">
            Monitor and terminate Windows processes running inside {bottleName}. Auto-refreshes every 3s.
          </p>
        </div>

        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={isLoading}
            onClick={() => void refreshProcesses()}
            className="app-no-drag gm-btn-secondary px-3 py-1 text-[12px]"
          >
            {isLoading && <SpinnerIcon className="h-3.5 w-3.5" />}
            <span>Refresh</span>
          </button>

          {running && (
            <button
              type="button"
              disabled={isKillingBottle}
              onClick={() => void handleKillAll()}
              className="app-no-drag gm-btn-danger px-3 py-1 text-[12px]"
            >
              {isKillingBottle ? 'Stopping...' : 'Stop All Processes'}
            </button>
          )}
        </div>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-3.5 py-2 text-[12px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      {processes.length > 0 ? (
        <div className="gm-card divide-y divide-[var(--line)] px-4">
          {processes.map((proc) => (
            <div
              key={`${proc.winePID}-${proc.imageName}`}
              className="flex flex-wrap items-center justify-between gap-3 py-2.5"
            >
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-2">
                  <span className="truncate font-mono text-[12.5px] font-medium text-[var(--ink)]">
                    {proc.imageName}
                  </span>
                  <span className="rounded border border-[var(--line)] bg-[var(--g-surface-alt)] px-1.5 py-0.5 text-[10.5px] font-medium text-[var(--muted)]">
                    {proc.kind}
                  </span>
                </div>
                <div className="mt-0.5 text-[11.5px] text-[var(--muted)] tabular-nums">
                  Wine PID {proc.winePID} &middot; {proc.memoryUsage}
                </div>
              </div>

              <div className="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  disabled={busyPid === proc.winePID}
                  onClick={() => void handleKillProcess(proc.winePID, false)}
                  className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[11.5px]"
                >
                  Quit
                </button>
                <button
                  type="button"
                  disabled={busyPid === proc.winePID}
                  onClick={() => void handleKillProcess(proc.winePID, true)}
                  className="app-no-drag gm-btn-danger px-2.5 py-1 text-[11.5px]"
                >
                  Force Kill
                </button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="gm-card px-5 py-6 text-center text-[12.5px] text-[var(--muted)]">
          {isLoading ? 'Checking Wine processes...' : `No Windows processes are running in ${bottleName}.`}
        </div>
      )}
    </div>
  )
}
