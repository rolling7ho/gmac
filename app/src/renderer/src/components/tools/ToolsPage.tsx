import { useEffect, useState } from 'react'
import type { BottleSummary } from '../../../../shared/ipc'
import type { ToolsTabId } from '../../utils/commandPalette'
import { ConsoleLogsTab } from './ConsoleLogsTab'
import { DiagnosticsTab } from './DiagnosticsTab'
import { GameDbTab } from './GameDbTab'
import { TroubleshooterTab } from './TroubleshooterTab'

interface ToolsPageProps {
  pcs: BottleSummary[]
  tabRequest?: { tab: ToolsTabId; seq: number } | null
}

export function ToolsPage({ pcs, tabRequest = null }: ToolsPageProps) {
  const [activeTab, setActiveTab] = useState<ToolsTabId>(tabRequest?.tab ?? 'logs')
  const [diagnosticLogPath, setDiagnosticLogPath] = useState<string | null>(null)

  useEffect(() => {
    if (tabRequest) {
      setActiveTab(tabRequest.tab)
    }
  }, [tabRequest])

  const handleAnalyzeLog = (path: string) => {
    setDiagnosticLogPath(path)
    setActiveTab('diagnostics')
  }

  return (
    <div className="flex min-w-0 flex-1 flex-col overflow-y-auto bg-[var(--g-page)]">
      <div className="mx-auto w-full max-w-[960px] px-6 pt-5 pb-12">
        <header>
          <h1 className="gm-display text-[26px] leading-tight text-[var(--ink)]">
            Tools &amp; Support
          </h1>
          <p className="mt-1 text-[13px] text-[var(--muted)]">
            Inspect Wine runtime logs, classify crashes, run guided troubleshooting, and apply verified GameDB configs.
          </p>
        </header>

        <nav
          aria-label="Tools sections"
          className="mt-4 flex flex-wrap items-center gap-5 border-b border-[var(--line)]"
        >
          {(
            [
              { id: 'logs', label: 'Console Logs' },
              { id: 'diagnostics', label: 'Diagnostics' },
              { id: 'troubleshooter', label: 'Troubleshooter' },
              { id: 'gamedb', label: 'Game Database' }
            ] as const
          ).map((tab) => {
            const selected = activeTab === tab.id
            return (
              <button
                key={tab.id}
                type="button"
                onClick={() => setActiveTab(tab.id)}
                className={`app-no-drag relative cursor-pointer pb-3 text-[13px] transition-colors ${
                  selected
                    ? 'font-semibold text-[var(--accent-ink)]'
                    : 'font-medium text-[var(--muted)] hover:text-[var(--ink)]'
                }`}
              >
                {tab.label}
                {selected && (
                  <span className="absolute inset-x-0 bottom-0 h-[2px] rounded-full bg-[var(--accent)]" />
                )}
              </button>
            )
          })}
        </nav>

        {activeTab === 'logs' && <ConsoleLogsTab onSendToDiagnostics={handleAnalyzeLog} />}
        {activeTab === 'diagnostics' && (
          <DiagnosticsTab pcs={pcs} initialLogPath={diagnosticLogPath} />
        )}
        {activeTab === 'troubleshooter' && <TroubleshooterTab pcs={pcs} />}
        {activeTab === 'gamedb' && <GameDbTab pcs={pcs} />}
      </div>
    </div>
  )
}
