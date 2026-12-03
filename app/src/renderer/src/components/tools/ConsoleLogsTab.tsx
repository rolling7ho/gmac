import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { LogFileItem } from '../../../../shared/ipc'
import { FolderOpenIcon, SearchIcon } from '../icons/SidebarIcons'

interface ConsoleLogsTabProps {
  onSendToDiagnostics: (logPath: string) => void
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`
  }
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

export function ConsoleLogsTab({ onSendToDiagnostics }: ConsoleLogsTabProps) {
  const [folder, setFolder] = useState('')
  const [files, setFiles] = useState<LogFileItem[]>([])
  const [selectedPath, setSelectedPath] = useState<string | null>(null)
  const [content, setContent] = useState('')
  const [truncated, setTruncated] = useState(false)
  const [isLoading, setIsLoading] = useState(true)
  const [lineFilter, setLineFilter] = useState('')
  const [copiedLog, setCopiedLog] = useState(false)
  const copyTimerRef = useRef<number | null>(null)

  const refreshLogs = useCallback(async () => {
    if (!window.gmac) {
      setIsLoading(false)
      return
    }
    try {
      const res = await window.gmac.listLogs()
      setFolder(res.folder)
      setFiles(res.files)
      if (res.files.length > 0) {
        setSelectedPath((current) => current ?? res.files[0].path)
      }
    } finally {
      setIsLoading(false)
    }
  }, [])

  useEffect(() => {
    void refreshLogs()
    return () => {
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current)
      }
    }
  }, [refreshLogs])

  useEffect(() => {
    if (!selectedPath || !window.gmac) {
      return
    }
    void window.gmac
      .readLogFile(selectedPath)
      .then((res) => {
        setContent(res.content)
        setTruncated(res.truncated)
      })
      .catch(() => {
        setContent('Unable to read log file.')
      })
  }, [selectedPath])

  const { displayedContent, matchingLinesCount, totalLinesCount } = useMemo(() => {
    if (!content) {
      return { displayedContent: '', matchingLinesCount: 0, totalLinesCount: 0 }
    }
    const allLines = content.split(/\r?\n/)
    const query = lineFilter.trim().toLowerCase()
    if (!query) {
      return {
        displayedContent: content,
        matchingLinesCount: allLines.length,
        totalLinesCount: allLines.length
      }
    }
    const matched = allLines.filter((line) => line.toLowerCase().includes(query))
    return {
      displayedContent: matched.join('\n'),
      matchingLinesCount: matched.length,
      totalLinesCount: allLines.length
    }
  }, [content, lineFilter])

  const handleCopyLog = async () => {
    if (!displayedContent) {
      return
    }
    try {
      await navigator.clipboard.writeText(displayedContent)
      setCopiedLog(true)
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current)
      }
      copyTimerRef.current = window.setTimeout(() => {
        copyTimerRef.current = null
        setCopiedLog(false)
      }, 1500)
    } catch {
      // Clipboard unavailable.
    }
  }

  return (
    <div className="mt-4 space-y-4">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 px-4 py-3">
        <div className="min-w-0">
          <div className="text-[14px] font-semibold text-[var(--ink)]">
            Console &amp; Wine Logs
          </div>
          <div className="mt-0.5 truncate font-mono text-[11.5px] text-[var(--muted)]">
            {folder || '~/Library/Logs/com.rolling7ho.Gmac'}
          </div>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={() => void refreshLogs()}
            className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
          >
            Refresh
          </button>
          {folder && (
            <button
              type="button"
              onClick={() => void window.gmac?.showInFinder(folder)}
              className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
            >
              <FolderOpenIcon className="h-3.5 w-3.5" />
              <span>Open Folder</span>
            </button>
          )}
        </div>
      </div>

      {files.length > 0 ? (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
          <div className="gm-card max-h-[460px] divide-y divide-[var(--line)] overflow-y-auto p-1.5">
            {files.map((file) => {
              const active = file.path === selectedPath
              return (
                <button
                  key={file.path}
                  type="button"
                  onClick={() => setSelectedPath(file.path)}
                  className={`app-no-drag flex w-full cursor-pointer flex-col rounded-[var(--r-sm)] px-3 py-2 text-left transition-colors ${
                    active
                      ? 'bg-[var(--accent-soft)] ring-1 ring-[var(--accent-border)]'
                      : 'hover:bg-[var(--g-hover)]'
                  }`}
                >
                  <span className="truncate font-mono text-[12px] font-semibold text-[var(--ink)]">
                    {file.name}
                  </span>
                  <span className="mt-0.5 text-[11px] text-[var(--muted)] tabular-nums">
                    {formatBytes(file.sizeBytes)} &middot;{' '}
                    {new Date(file.modifiedAt).toLocaleString()}
                  </span>
                </button>
              )
            })}
          </div>

          <div className="gm-card flex flex-col p-3.5 lg:col-span-2">
            <div className="flex flex-wrap items-center justify-between gap-2 pb-2.5">
              <div className="flex min-w-0 flex-1 items-center gap-2">
                <label className="relative flex min-w-[160px] flex-1 items-center">
                  <SearchIcon className="pointer-events-none absolute left-2.5 h-3.5 w-3.5 text-[var(--muted)]" />
                  <input
                    type="search"
                    value={lineFilter}
                    onChange={(event) => setLineFilter(event.target.value)}
                    placeholder="Filter log lines (e.g. err:, fixme:)..."
                    aria-label="Filter log lines"
                    className="app-no-drag gm-input w-full py-1 pr-2.5 pl-7 text-[12px]"
                  />
                </label>
                <span className="shrink-0 text-[11.5px] text-[var(--muted)] tabular-nums">
                  {lineFilter.trim()
                    ? `${matchingLinesCount} / ${totalLinesCount} lines`
                    : truncated
                      ? 'Last 500 lines'
                      : `${totalLinesCount} lines`}
                </span>
              </div>
              <div className="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  disabled={!displayedContent}
                  onClick={() => void handleCopyLog()}
                  className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                >
                  {copiedLog ? 'Copied' : 'Copy Log'}
                </button>
                {selectedPath && (
                  <button
                    type="button"
                    onClick={() => onSendToDiagnostics(selectedPath)}
                    className="app-no-drag gm-btn-primary px-3 py-1 text-[12px]"
                  >
                    Analyze in Diagnostics
                  </button>
                )}
              </div>
            </div>
            <pre className="h-[410px] overflow-auto rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] p-3 font-mono text-[11.5px] leading-relaxed text-[var(--ink)]">
              {displayedContent ||
                (lineFilter.trim() ? 'No log lines match your filter.' : 'Log file is empty.')}
            </pre>
          </div>
        </div>
      ) : (
        <div className="gm-card px-5 py-8 text-center text-[12.5px] text-[var(--muted)]">
          {isLoading
            ? 'Loading Wine logs...'
            : 'No log files found yet. Launch a game or Space to record runtime output.'}
        </div>
      )}
    </div>
  )
}
