import { useCallback, useEffect, useState } from 'react'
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

  const refreshProcesses = useCallback(async () => {
    if (!isManagedPc || !window.gmac) {
      setIsLoading(false)
      return
    }
    try {
      setErrorMessage(null)
      const res = await window.gmac.listBottleProcesses(bottlePath)
      setRunning(res.running)
      setProcesses(res.processes)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to query running processes.')
    } finally {
      setIsLoading(false)
    }
  }, [bottlePath, isManagedPc])

  useEffect(() => {
    void refreshProcesses()
    const timer = window.setInterval(() => {
      if (!document.hidden) {
        void refreshProcesses()
      }
    }, 3000)
    return () => window.clearInterval(timer)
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
      <div className="mt-5 rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-5 py-6 text-center text-[12.5px] text-[#5e5454]">
        Live process inspection is unavailable for preview Spaces.
      </div>
    )
  }

  return (
    <div className="mt-5 space-y-3.5">
      <div className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-4 py-3">
        <div>
          <div className="flex items-center gap-2 text-[13.5px] font-semibold text-[#161212]">
            <span>{running ? 'Wineserver Active' : 'Space Idle'}</span>
            <span
              className={`rounded px-2 py-0.5 text-[11px] font-medium ${
                running ? 'bg-emerald-500/15 text-emerald-800' : 'bg-[#161212]/[0.06] text-[#5e5454]'
              }`}
            >
              {processes.length} {processes.length === 1 ? 'process' : 'processes'}
            </span>
          </div>
          <p className="mt-0.5 text-[12px] text-[#5e5454]">
            Monitor and terminate Windows processes running inside {bottleName}. Auto-refreshes every 3s.
          </p>
        </div>

        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={isLoading}
            onClick={() => void refreshProcesses()}
            className="app-no-drag inline-flex cursor-pointer items-center gap-1.5 rounded-md border border-[#161212]/[0.1] bg-white px-3 py-1 text-[12px] font-medium text-[#161212] transition-colors hover:bg-[#F3EFEF]"
          >
            {isLoading && <SpinnerIcon className="h-3.5 w-3.5" />}
            <span>Refresh</span>
          </button>

          {running && (
            <button
              type="button"
              disabled={isKillingBottle}
              onClick={() => void handleKillAll()}
              className="app-no-drag inline-flex cursor-pointer items-center gap-1.5 rounded-md bg-red-600 px-3 py-1 text-[12px] font-semibold text-white transition-colors hover:bg-red-700 disabled:opacity-55"
            >
              {isKillingBottle ? 'Stopping...' : 'Stop All Processes'}
            </button>
          )}
        </div>
      </div>

      {errorMessage && (
        <div className="rounded-md border border-red-500/20 bg-red-500/[0.08] px-3.5 py-2 text-[12px] font-medium text-red-700">
          {errorMessage}
        </div>
      )}

      {processes.length > 0 ? (
        <div className="divide-y divide-[#161212]/[0.06] rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-4">
          {processes.map((proc) => (
            <div
              key={`${proc.winePID}-${proc.imageName}`}
              className="flex flex-wrap items-center justify-between gap-3 py-2.5"
            >
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-2">
                  <span className="truncate font-mono text-[12.5px] font-medium text-[#161212]">
                    {proc.imageName}
                  </span>
                  <span className="rounded border border-[#161212]/[0.08] bg-white px-1.5 py-0.5 text-[10.5px] font-medium text-[#5e5454]">
                    {proc.kind}
                  </span>
                </div>
                <div className="mt-0.5 text-[11.5px] text-[#5e5454] tabular-nums">
                  Wine PID {proc.winePID} &middot; {proc.memoryUsage}
                </div>
              </div>

              <div className="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  disabled={busyPid === proc.winePID}
                  onClick={() => void handleKillProcess(proc.winePID, false)}
                  className="app-no-drag cursor-pointer rounded-md border border-[#161212]/[0.1] bg-white px-2.5 py-1 text-[11.5px] font-medium text-[#161212] transition-colors hover:bg-[#F3EFEF]"
                >
                  Quit
                </button>
                <button
                  type="button"
                  disabled={busyPid === proc.winePID}
                  onClick={() => void handleKillProcess(proc.winePID, true)}
                  className="app-no-drag cursor-pointer rounded-md border border-red-500/25 bg-red-500/[0.08] px-2.5 py-1 text-[11.5px] font-medium text-red-700 transition-colors hover:bg-red-500/[0.15]"
                >
                  Force Kill
                </button>
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-5 py-6 text-center text-[12.5px] text-[#5e5454]">
          {isLoading ? 'Checking Wine processes...' : `No Windows processes are running in ${bottleName}.`}
        </div>
      )}
    </div>
  )
}
