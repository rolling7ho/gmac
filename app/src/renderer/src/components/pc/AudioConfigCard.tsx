import { useEffect, useState } from 'react'
import type {
  AudioDeviceItem,
  AudioTestResult,
  AudioTroubleshootResult,
  BottleConfig
} from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'

interface AudioConfigCardProps {
  bottlePath: string
  isManagedPc: boolean
  config: BottleConfig
  onUpdate: (patch: Partial<BottleConfig>) => void
  onExternalConfigUpdate: (next: BottleConfig) => void
}

export function AudioConfigCard({
  bottlePath,
  isManagedPc,
  config,
  onUpdate,
  onExternalConfigUpdate
}: AudioConfigCardProps) {
  const [devices, setDevices] = useState<AudioDeviceItem[]>([])
  const [isTesting, setIsTesting] = useState(false)
  const [testResult, setTestResult] = useState<AudioTestResult | null>(null)
  const [troubleshootOpen, setTroubleshootOpen] = useState(false)
  const [symptom, setSymptom] = useState('noSound')
  const [troubleshootData, setTroubleshootData] = useState<AudioTroubleshootResult | null>(null)
  const [applyingFixId, setApplyingFixId] = useState<string | null>(null)

  useEffect(() => {
    if (!window.gmac) {
      return
    }
    void window.gmac
      .getAudioStatus(isManagedPc ? bottlePath : undefined)
      .then((res) => setDevices(res.devices))
      .catch(() => {})
  }, [bottlePath, isManagedPc])

  const handleRunTest = async () => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    setIsTesting(true)
    try {
      const result = await window.gmac.runAudioTest(bottlePath)
      setTestResult(result)
    } finally {
      setIsTesting(false)
    }
  }

  const handleRunTroubleshoot = async (targetSymptom: string) => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    setTroubleshootOpen(true)
    const res = await window.gmac.troubleshootAudio(bottlePath, targetSymptom)
    setTroubleshootData(res)
  }

  const handleApplyFix = async (fixId: string) => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    setApplyingFixId(fixId)
    try {
      const res = await window.gmac.applyAudioFix(bottlePath, fixId)
      onExternalConfigUpdate(res.config)
      const refreshed = await window.gmac.troubleshootAudio(bottlePath, symptom)
      setTroubleshootData(refreshed)
    } finally {
      setApplyingFixId(null)
    }
  }

  return (
    <div className="gm-card p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="gm-label">Audio</h3>
        {isManagedPc && (
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={isTesting}
              onClick={() => void handleRunTest()}
              className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
            >
              {isTesting && <SpinnerIcon className="h-3 w-3" />}
              <span>{isTesting ? 'Testing...' : 'Test Audio'}</span>
            </button>
            <button
              type="button"
              onClick={() => void handleRunTroubleshoot(symptom)}
              className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px] text-[var(--accent-ink)]"
            >
              Audio Troubleshooter
            </button>
          </div>
        )}
      </div>

      <div className="mt-4 space-y-4">
        <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
          <div>
            <label
              htmlFor="pc-audio-driver"
              className="text-[13.5px] font-medium text-[var(--ink)]"
            >
              Wine Audio Driver
            </label>
            <div className="mt-0.5 text-[12px] text-[var(--muted)]">
              Choose CoreAudio directly or defer to Wine driver auto-detection.
            </div>
          </div>
          <select
            id="pc-audio-driver"
            value={config.audioDriver}
            onChange={(event) =>
              onUpdate({
                audioDriver: event.target.value as BottleConfig['audioDriver']
              })
            }
            className="app-no-drag gm-select"
          >
            <option value="auto">Automatic</option>
            <option value="coreaudio">CoreAudio</option>
            <option value="disabled">Disabled</option>
          </select>
        </div>

        <div className="flex flex-col justify-between gap-2 border-t border-[var(--line)] pt-3 sm:flex-row sm:items-center">
          <div>
            <label
              htmlFor="pc-audio-latency"
              className="text-[13.5px] font-medium text-[var(--ink)]"
            >
              Audio Buffer Latency
            </label>
            <div className="mt-0.5 text-[12px] text-[var(--muted)]">
              Use Stable buffer if Bluetooth headphones or USB DACs crackle.
            </div>
          </div>
          <select
            id="pc-audio-latency"
            value={config.audioLatencyPreset}
            onChange={(event) =>
              onUpdate({
                audioLatencyPreset: event.target.value as BottleConfig['audioLatencyPreset']
              })
            }
            className="app-no-drag gm-select"
          >
            <option value="defaultPreset">Default</option>
            <option value="lowLatency">Low Latency</option>
            <option value="stable">Stable (Anti-Crackling)</option>
          </select>
        </div>

        <div className="flex flex-col justify-between gap-3 border-t border-[var(--line)] pt-3 sm:flex-row sm:items-center">
          <div className="min-w-0">
            <label
              htmlFor="pc-output-mode"
              className="text-[13.5px] font-medium text-[var(--ink)]"
            >
              Output Device Routing
            </label>
            <div className="mt-0.5 text-[12px] text-[var(--muted)]">
              Follow macOS default output or lock this Space to a specific device.
            </div>
          </div>
          <div className="flex shrink-0 flex-wrap items-center gap-2">
            <select
              id="pc-output-mode"
              value={config.outputDeviceMode}
              onChange={(event) =>
                onUpdate({
                  outputDeviceMode: event.target.value as BottleConfig['outputDeviceMode']
                })
              }
              className="app-no-drag gm-select shrink-0 whitespace-nowrap"
            >
              <option value="followSystem">Follow System</option>
              <option value="pinned">Pin Device</option>
            </select>

            {config.outputDeviceMode === 'pinned' && (
              <select
                aria-label="Pinned audio output device"
                value={config.pinnedDeviceName ?? ''}
                onChange={(event) =>
                  onUpdate({
                    pinnedDeviceName: event.target.value || null
                  })
                }
                className="app-no-drag gm-select"
              >
                <option value="">Select output device...</option>
                {devices.map((dev) => (
                  <option key={dev.id} value={dev.name}>
                    {dev.name} ({dev.transportType})
                  </option>
                ))}
              </select>
            )}
          </div>
        </div>
      </div>

      {testResult && (
        <div className="gm-card-alt mt-4 p-3.5">
          <div className="text-[12.5px] font-semibold text-[var(--ink)]">
            Audio Test: {testResult.summary}
          </div>
          {testResult.evidence.length > 0 && (
            <ul className="mt-1.5 space-y-0.5 font-mono text-[11px] text-[var(--muted)]">
              {testResult.evidence.map((line) => (
                <li key={line}>{line}</li>
              ))}
            </ul>
          )}
        </div>
      )}

      {troubleshootOpen && troubleshootData && (
        <div className="gm-card-alt mt-4 space-y-3 p-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="text-[13px] font-semibold text-[var(--ink)]">
              Audio Troubleshooter
            </div>
            <div className="flex items-center gap-2">
              <select
                aria-label="Audio symptom"
                value={symptom}
                onChange={(event) => {
                  const next = event.target.value
                  setSymptom(next)
                  void handleRunTroubleshoot(next)
                }}
                className="app-no-drag gm-select py-1 text-[12px]"
              >
                <option value="noSound">No sound at all</option>
                <option value="crackling">Crackling or popping</option>
                <option value="stutter">Audio stutter or desync</option>
                <option value="wrongDevice">Wrong output device</option>
                <option value="menusOnly">Sound in menus only</option>
              </select>
              <button
                type="button"
                onClick={() => setTroubleshootOpen(false)}
                className="app-no-drag cursor-pointer text-[12px] font-medium text-[var(--muted)] hover:text-[var(--ink)]"
              >
                Close
              </button>
            </div>
          </div>

          {troubleshootData.findings.length > 0 && (
            <div className="space-y-1.5">
              {troubleshootData.findings.map((finding) => (
                <div
                  key={finding.id}
                  className="rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface)] px-3 py-2 text-[12px]"
                >
                  <span className="font-semibold text-[var(--ink)]">{finding.description}</span>
                  <div className="mt-0.5 text-[var(--muted)]">{finding.evidence}</div>
                </div>
              ))}
            </div>
          )}

          <div className="space-y-2">
            {troubleshootData.suggestedFixes.map((fix) => (
              <div
                key={fix.id}
                className="flex flex-wrap items-center justify-between gap-2 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface)] px-3 py-2"
              >
                <div className="min-w-0 flex-1">
                  <div className="text-[12.5px] font-medium text-[var(--ink)]">{fix.title}</div>
                  <div className="text-[11.5px] text-[var(--muted)]">{fix.description}</div>
                </div>
                <button
                  type="button"
                  disabled={applyingFixId !== null}
                  onClick={() => void handleApplyFix(fix.id)}
                  className="app-no-drag gm-btn-primary px-3 py-1 text-[12px]"
                >
                  {applyingFixId === fix.id ? 'Applying...' : 'Apply Fix'}
                </button>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  )
}
