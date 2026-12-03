import { useEffect, useState } from 'react'
import type { BottleSummary, DiagnosticsAnalyzeResult, LogFileItem } from '../../../../shared/ipc'

interface DiagnosticsTabProps {
  pcs: BottleSummary[]
  initialLogPath: string | null
}

export function DiagnosticsTab({ pcs, initialLogPath }: DiagnosticsTabProps) {
  const [logFiles, setLogFiles] = useState<LogFileItem[]>([])
  const [selectedLogPath, setSelectedLogPath] = useState(initialLogPath ?? '')
  const [pastedLog, setPastedLog] = useState('')
  const [selectedBottlePath, setSelectedBottlePath] = useState(pcs[0]?.path ?? '')
  const [analysis, setAnalysis] = useState<DiagnosticsAnalyzeResult | null>(null)
  const [exportedPath, setExportedPath] = useState<string | null>(null)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  useEffect(() => {
    if (initialLogPath) {
      setSelectedLogPath(initialLogPath)
    }
  }, [initialLogPath])

  useEffect(() => {
    if (!selectedBottlePath && pcs.length > 0) {
      setSelectedBottlePath(pcs[0].path)
    }
  }, [pcs, selectedBottlePath])

  const loadLogFiles = () => {
    if (!window.gmac) {
      return
    }
    void window.gmac
      .listLogs()
      .then((res) => {
        setLogFiles(res.files)
        if (!initialLogPath && res.files.length > 0) {
          setSelectedLogPath((current) => current || res.files[0].path)
        }
      })
      .catch(() => {})
  }

  useEffect(() => {
    loadLogFiles()
  }, [])

  const handleAnalyze = async () => {
    if (!window.gmac) {
      return
    }
    setErrorMessage(null)
    try {
      const payload = pastedLog.trim()
        ? { logText: pastedLog.trim() }
        : selectedLogPath
          ? { logPath: selectedLogPath }
          : null
      if (!payload) {
        setErrorMessage('Select a log file or paste Wine output to analyze.')
        return
      }
      const res = await window.gmac.analyzeDiagnostics(payload)
      setAnalysis(res)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Diagnostics analysis failed.')
    }
  }

  const handleExport = async () => {
    if (!window.gmac) {
      return
    }
    setErrorMessage(null)
    try {
      const res = await window.gmac.exportDiagnosticsReport(selectedBottlePath || undefined)
      setExportedPath(res.path)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to export report.')
    }
  }

  return (
    <div className="mt-4 space-y-4">
      <div className="gm-card p-5">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 className="text-[14px] font-semibold text-[var(--ink)]">
              Crash &amp; Log Diagnostics
            </h2>
            <p className="mt-0.5 text-[12px] text-[var(--muted)]">
              Classify Wine errors against known crash patterns and generate stability reports.
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {pcs.length > 0 && (
              <select
                aria-label="Target Space for export"
                value={selectedBottlePath}
                onChange={(event) => setSelectedBottlePath(event.target.value)}
                className="app-no-drag gm-select"
              >
                {pcs.map((pc) => (
                  <option key={pc.path} value={pc.path}>
                    {pc.name}
                  </option>
                ))}
              </select>
            )}
            <button
              type="button"
              onClick={loadLogFiles}
              className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
            >
              Refresh Logs
            </button>
            <button
              type="button"
              onClick={() => void handleExport()}
              className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
            >
              Export Stability Report
            </button>
          </div>
        </div>

        <div className="mt-4 space-y-3">
          <div className="flex flex-wrap items-center gap-2">
            <select
              aria-label="Select Wine log file"
              value={selectedLogPath}
              onChange={(event) => setSelectedLogPath(event.target.value)}
              className="app-no-drag gm-select min-w-[220px] flex-1"
            >
              <option value="">Choose a recorded log file...</option>
              {logFiles.map((file) => (
                <option key={file.path} value={file.path}>
                  {file.name}
                </option>
              ))}
            </select>
            <button
              type="button"
              onClick={() => void handleAnalyze()}
              className="app-no-drag gm-btn-primary px-4 py-1.5 text-[12.5px]"
            >
              Run Analysis
            </button>
          </div>

          <textarea
            rows={5}
            value={pastedLog}
            onChange={(event) => setPastedLog(event.target.value)}
            placeholder="Or paste raw crash/Wine stderr output here..."
            aria-label="Paste Wine crash log"
            className="app-no-drag gm-input w-full p-3 font-mono text-[12px]"
          />
        </div>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2.5 text-[12.5px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      {exportedPath && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-[var(--r-md)] border border-[var(--ok-border)] bg-[var(--ok-soft)] px-4 py-3 text-[12.5px] text-[var(--ok)]">
          <span className="truncate font-mono">Saved report to {exportedPath}</span>
          <button
            type="button"
            onClick={() => void window.gmac?.showInFinder(exportedPath)}
            className="app-no-drag shrink-0 cursor-pointer font-semibold underline"
          >
            Reveal in Finder
          </button>
        </div>
      )}

      {analysis && (
        <div className="gm-card space-y-4 p-5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <div className="gm-label">Classification summary</div>
              <div className="mt-1 text-[15px] font-semibold text-[var(--ink)]">
                {analysis.headline ?? 'No known crash patterns matched this log.'}
              </div>
            </div>
            {analysis.primaryCategory && (
              <span className="rounded-full bg-[var(--accent-soft)] px-3 py-1 text-[12px] font-semibold text-[var(--accent-ink)]">
                {analysis.primaryCategory}
              </span>
            )}
          </div>

          {analysis.remediations.length > 0 && (
            <div className="space-y-2">
              <div className="gm-label">Recommended fixes</div>
              {analysis.remediations.map((rem) => (
                <div key={rem.id} className="gm-card-alt p-3.5">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <span className="text-[13px] font-semibold text-[var(--ink)]">{rem.title}</span>
                    <span className="rounded-full border border-[var(--line)] bg-[var(--g-surface)] px-2 py-0.5 text-[11px] font-medium text-[var(--muted)]">
                      Risk: {rem.risk}
                    </span>
                  </div>
                  <p className="mt-1 text-[12px] text-[var(--muted)]">{rem.description}</p>
                  <p className="mt-1 text-[11.5px] text-[var(--accent-ink)]">
                    {rem.whatWillChange}
                  </p>
                </div>
              ))}
            </div>
          )}

          {analysis.matches.length > 0 && (
            <div className="space-y-1.5">
              <div className="gm-label">Matched lines ({analysis.matches.length})</div>
              <div className="max-h-56 divide-y divide-[var(--line)] overflow-y-auto rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3.5">
                {analysis.matches.map((match) => (
                  <div key={`${match.id}-${match.lineIndex}`} className="py-2 font-mono text-[11.5px]">
                    <div className="text-[var(--muted)]">
                      Line {match.lineIndex + 1} &middot; {match.category}
                    </div>
                    <div className="mt-0.5 break-all text-[var(--ink)]">{match.lineText}</div>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      )}
    </div>
  )
}
