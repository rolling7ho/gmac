import { useEffect, useState } from 'react'
import type { BottleSummary } from '../../../../shared/ipc'
import type { ToolsTabId } from '../../utils/commandPalette'
import { TabBar } from '../shared/UiPrimitives'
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
      <div className="mx-auto w-full max-w-[960px] px-6 pt-6 pb-14">
        <header>
          <h1 className="gm-display text-[26px] leading-tight font-semibold text-[var(--ink)]">
            Tools &amp; Support
          </h1>
          <p className="mt-1 text-[13px] text-[var(--muted)]">
            Inspect Wine runtime logs, classify crashes, run guided troubleshooting, and apply verified GameDB configs.
          </p>
        </header>

        <TabBar
          ariaLabel="Tools sections"
          className="mt-5"
          tabs={
            [
              { id: 'logs', label: 'Console Logs' },
              { id: 'diagnostics', label: 'Diagnostics' },
              { id: 'troubleshooter', label: 'Troubleshooter' },
              { id: 'gamedb', label: 'Game Database' }
            ] as const
          }
          activeTab={activeTab}
          onSelect={setActiveTab}
        />

        <div key={activeTab} className="gm-tab-enter">
          {activeTab === 'logs' && <ConsoleLogsTab onSendToDiagnostics={handleAnalyzeLog} />}
          {activeTab === 'diagnostics' && (
            <DiagnosticsTab pcs={pcs} initialLogPath={diagnosticLogPath} />
          )}
          {activeTab === 'troubleshooter' && <TroubleshooterTab pcs={pcs} />}
          {activeTab === 'gamedb' && <GameDbTab pcs={pcs} />}
        </div>
      </div>
    </div>
  )
}
