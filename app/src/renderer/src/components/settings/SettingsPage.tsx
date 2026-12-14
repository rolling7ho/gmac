import { useEffect, useRef, useState } from 'react'
import type {
  AppInfo,
  AppSettingsData,
  AudioStatusResult,
  SystemStatus,
  ThemePreference,
  UpdateCheckResult
} from '../../../../shared/ipc'
import { THEME_CHANGED_EVENT, getThemePreference, setThemePreference } from '../../theme'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import { ExternalLinkIcon, FolderOpenIcon, SettingsGearIcon } from '../icons/SidebarIcons'
import { DisclosureSection, SettingSwitchRow, TabBar } from '../shared/UiPrimitives'
import { WhiskyMigrationModal } from './WhiskyMigrationModal'

interface SettingsPageProps {
  onOpenOnboarding?: () => void
  onResetFavorites?: () => void
}

const APP_SETTINGS_KEY = 'gmac.appSettings'
const DEFAULT_PCS_LOCATION = '~/Library/Containers/com.rolling7ho.Gmac/Bottles'
const DEFAULT_LOGS_LOCATION = '~/Library/Logs/com.rolling7ho.Gmac'

const DEFAULT_APP_SETTINGS: AppSettingsData = {
  openAtLogin: false,
  askBeforeQuitting: true,
  showMenuBarExtra: false,
  preferredTerminal: 'terminal',
  defaultWinVersion: 'Windows 10',
  defaultPcsLocation: DEFAULT_PCS_LOCATION,
  logsFolder: DEFAULT_LOGS_LOCATION,
  openSteamAtLaunch: false,
  gameModeEnabled: true,
  fitBelowNotch: false,
  defaultGraphicsBackend: 'recommended',
  logRetentionDays: 7,
  autoCheckAppUpdates: true,
  autoCheckEngineUpdates: true
}

function loadAppSettings(): AppSettingsData {
  try {
    const raw = window.localStorage.getItem(APP_SETTINGS_KEY)
    if (!raw) {
      return { ...DEFAULT_APP_SETTINGS }
    }
    return { ...DEFAULT_APP_SETTINGS, ...(JSON.parse(raw) as Partial<AppSettingsData>) }
  } catch {
    return { ...DEFAULT_APP_SETTINGS }
  }
}

function StatusBadge({ installed }: { installed: boolean }) {
  return (
    <span
      className={`shrink-0 whitespace-nowrap rounded-full px-2.5 py-0.5 text-[11.5px] font-medium ${
        installed
          ? 'bg-[var(--ok-soft)] text-[var(--ok)]'
          : 'bg-[var(--g-surface-alt)] text-[var(--muted)]'
      }`}
    >
      {installed ? 'Installed' : 'Not installed'}
    </span>
  )
}

type SettingsTab = 'general' | 'gaming' | 'graphics' | 'storage' | 'updates'

export function SettingsPage({ onOpenOnboarding, onResetFavorites }: SettingsPageProps) {
  const [activeTab, setActiveTab] = useState<SettingsTab>('general')
  const [themePref, setThemePref] = useState<ThemePreference>(getThemePreference)
  const [settings, setSettings] = useState<AppSettingsData>(loadAppSettings)
  const [systemStatus, setSystemStatus] = useState<SystemStatus | null>(null)
  const [appInfo, setAppInfo] = useState<AppInfo | null>(null)
  const [isInstallingEngine, setIsInstallingEngine] = useState(false)
  const [isInstallingToolkit, setIsInstallingToolkit] = useState(false)
  const [statusError, setStatusError] = useState<string | null>(null)
  const [statusNotice, setStatusNotice] = useState<string | null>(null)
  const [confirmClearShaders, setConfirmClearShaders] = useState(false)
  const [confirmResetPrefs, setConfirmResetPrefs] = useState(false)
  const [savedNoticeVisible, setSavedNoticeVisible] = useState(false)
  const [audioStatus, setAudioStatus] = useState<AudioStatusResult | null>(null)
  const [updateStatus, setUpdateStatus] = useState<UpdateCheckResult | null>(null)
  const [isCheckingUpdates, setIsCheckingUpdates] = useState(false)
  const [showWhiskyModal, setShowWhiskyModal] = useState(false)

  const savedTimerRef = useRef<number | null>(null)
  const noticeTimerRef = useRef<number | null>(null)

  const refreshSystemStatus = async () => {
    try {
      const nextStatus = await window.gmac?.getSystemStatus()
      if (nextStatus) {
        setSystemStatus(nextStatus)
      }
    } catch {
      // Keep last known status.
    }
  }

  useEffect(() => {
    let cancelled = false
    Promise.all([
      window.gmac?.getAppInfo().catch(() => null) ?? Promise.resolve(null),
      window.gmac?.getAppSettings().catch(() => null) ?? Promise.resolve(null)
    ]).then(([info, loadedSettings]) => {
      if (cancelled) {
        return
      }
      if (info) {
        setAppInfo(info)
      }
      if (loadedSettings) {
        setSettings(loadedSettings)
      }
    })

    const unsubscribeUpdates = window.gmac?.onUpdateStatus((status) => {
      setUpdateStatus(status)
    })
    const handleThemeEvent = (event: Event) => {
      const next = (event as CustomEvent<ThemePreference>).detail
      if (next) {
        setThemePref(next)
      }
    }
    window.addEventListener(THEME_CHANGED_EVENT, handleThemeEvent)

    return () => {
      cancelled = true
      unsubscribeUpdates?.()
      window.removeEventListener(THEME_CHANGED_EVENT, handleThemeEvent)
      if (savedTimerRef.current !== null) {
        window.clearTimeout(savedTimerRef.current)
      }
      if (noticeTimerRef.current !== null) {
        window.clearTimeout(noticeTimerRef.current)
      }
    }
  }, [])

  useEffect(() => {
    if (
      (activeTab === 'graphics' || activeTab === 'storage' || showWhiskyModal) &&
      systemStatus === null &&
      window.gmac?.getSystemStatus
    ) {
      let cancelled = false
      void window.gmac
        .getSystemStatus()
        .then((status) => {
          if (!cancelled) {
            setSystemStatus(status)
          }
        })
        .catch(() => {})
      return () => {
        cancelled = true
      }
    }
    return undefined
  }, [activeTab, showWhiskyModal, systemStatus])

  useEffect(() => {
    if (activeTab === 'gaming' && audioStatus === null && window.gmac?.getAudioStatus) {
      let cancelled = false
      void window.gmac
        .getAudioStatus()
        .then((audio) => {
          if (!cancelled) {
            setAudioStatus(audio)
          }
        })
        .catch(() => {})
      return () => {
        cancelled = true
      }
    }
    return undefined
  }, [activeTab, audioStatus])

  const showSavedBadge = () => {
    setSavedNoticeVisible(true)
    if (savedTimerRef.current !== null) {
      window.clearTimeout(savedTimerRef.current)
    }
    savedTimerRef.current = window.setTimeout(() => {
      savedTimerRef.current = null
      setSavedNoticeVisible(false)
    }, 1500)
  }

  const showTransientNotice = (message: string) => {
    setStatusNotice(message)
    if (noticeTimerRef.current !== null) {
      window.clearTimeout(noticeTimerRef.current)
    }
    noticeTimerRef.current = window.setTimeout(() => {
      noticeTimerRef.current = null
      setStatusNotice(null)
    }, 2600)
  }

  const updateSettings = async (patch: Partial<AppSettingsData>) => {
    setStatusError(null)
    setSettings((previous) => {
      const next = { ...previous, ...patch }
      try {
        window.localStorage.setItem(APP_SETTINGS_KEY, JSON.stringify(next))
      } catch {
        // Ignore storage errors.
      }
      return next
    })
    if (window.gmac) {
      try {
        await window.gmac.updateAppSettings(patch)
        showSavedBadge()
      } catch (err) {
        setStatusError(err instanceof Error ? err.message : 'Unable to save settings.')
      }
      return
    }
    showSavedBadge()
  }

  const handleThemeChange = (pref: ThemePreference) => {
    setThemePref(pref)
    setThemePreference(pref)
    showSavedBadge()
  }

  const handleChoosePcsFolder = async () => {
    setStatusError(null)
    try {
      const picked = await window.gmac?.pickFolder(
        settings.defaultPcsLocation.startsWith('/') ? settings.defaultPcsLocation : undefined
      )
      if (picked) {
        updateSettings({ defaultPcsLocation: picked })
      }
    } catch (err) {
      setStatusError(err instanceof Error ? err.message : 'Unable to select folder.')
    }
  }

  const handleShowInFinder = async (targetPath: string) => {
    setStatusError(null)
    try {
      const result = await window.gmac?.showInFinder(targetPath)
      if (!result?.opened) {
        showTransientNotice(`Location unavailable on disk in this mode: ${targetPath}`)
      }
    } catch (err) {
      setStatusError(err instanceof Error ? err.message : 'Unable to open location in Finder.')
    }
  }

  const handleGraphicsBackendChange = async (
    value: AppSettingsData['defaultGraphicsBackend']
  ) => {
    updateSettings({ defaultGraphicsBackend: value })
    try {
      await window.gmac?.setDefaultGraphics(value)
    } catch {
      // Local setting stays updated even if bridge declines in offline mode.
    }
  }

  const handleInstallEngine = async () => {
    if (!window.gmac || isInstallingEngine) {
      return
    }
    setStatusError(null)
    setIsInstallingEngine(true)
    try {
      await window.gmac.installEngine()
      await refreshSystemStatus()
      showTransientNotice('Gmac Windows Engine is ready.')
    } catch (err) {
      setStatusError(err instanceof Error ? err.message : 'Unable to install Windows Engine.')
    } finally {
      setIsInstallingEngine(false)
    }
  }

  const handleImportToolkit = async () => {
    if (!window.gmac || isInstallingToolkit) {
      return
    }
    setStatusError(null)
    try {
      const toolkitPath = await window.gmac.pickToolkitFile()
      if (!toolkitPath) {
        return
      }
      setIsInstallingToolkit(true)
      const result = await window.gmac.installToolkit(toolkitPath)
      await refreshSystemStatus()
      showTransientNotice(
        result.version
          ? `Game Porting Toolkit ${result.version} imported.`
          : 'Game Porting Toolkit imported.'
      )
    } catch (err) {
      setStatusError(
        err instanceof Error ? err.message : 'Unable to import Game Porting Toolkit.'
      )
    } finally {
      setIsInstallingToolkit(false)
    }
  }

  const handleConfirmClearShaders = async () => {
    setConfirmClearShaders(false)
    setStatusError(null)
    try {
      await window.gmac?.clearShaderCaches()
      showTransientNotice('Shader caches cleared for installed Spaces.')
    } catch (err) {
      setStatusError(err instanceof Error ? err.message : 'Unable to clear shader caches.')
    }
  }

  const handleConfirmResetPrefs = () => {
    setConfirmResetPrefs(false)
    try {
      const keysToRemove: string[] = []
      for (let i = 0; i < window.localStorage.length; i++) {
        const key = window.localStorage.key(i)
        if (
          key &&
          (key === APP_SETTINGS_KEY ||
            key.startsWith('gmac.gameSettings.') ||
            key.startsWith('gmac.pcConfig.'))
        ) {
          keysToRemove.push(key)
        }
      }
      for (const key of keysToRemove) {
        window.localStorage.removeItem(key)
      }
    } catch {
      // Ignore storage errors.
    }
    setSettings({ ...DEFAULT_APP_SETTINGS })
    onResetFavorites?.()
    showTransientNotice('Local UI preferences and favorites cleared.')
  }

  const handleOpenGitHub = async () => {
    try {
      await window.gmac?.openExternalUrl('https://github.com/rolling7ho/gmac')
    } catch {
      // Ignore external link errors.
    }
  }

  const advancedGeneralCount =
    (settings.preferredTerminal !== 'terminal' ? 1 : 0) +
    (settings.defaultWinVersion !== 'Windows 10' ? 1 : 0)

  return (
    <div className="flex-1 overflow-y-auto bg-[var(--g-page)]">
      <div className="mx-auto w-full max-w-[960px] px-6 pt-6 pb-14">
        <div className="flex items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <h1 className="gm-display text-[26px] leading-tight font-semibold text-[var(--ink)]">
              Settings
            </h1>
          </div>

          {savedNoticeVisible && (
            <span className="gm-pill-enter rounded-full bg-[var(--ok-soft)] px-3 py-1 text-[12px] font-medium text-[var(--ok)]">
              Saved
            </span>
          )}
        </div>

        {statusError && (
          <div
            role="alert"
            className="mt-4 rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2.5 text-[13px] text-[var(--danger)]"
          >
            {statusError}
          </div>
        )}

        {statusNotice && !statusError && (
          <div
            role="status"
            className="gm-pill-enter gm-card-alt mt-4 px-4 py-2.5 text-[13px] text-[var(--ink-2)]"
          >
            {statusNotice}
          </div>
        )}

        <TabBar
          ariaLabel="Settings sections"
          className="mt-6"
          tabs={
            [
              { id: 'general', label: 'General' },
              { id: 'gaming', label: 'Gaming' },
              { id: 'graphics', label: 'Graphics & Engine' },
              { id: 'storage', label: 'Storage' },
              { id: 'updates', label: 'Updates & About' }
            ] as const
          }
          activeTab={activeTab}
          onSelect={setActiveTab}
        />

        <div key={activeTab} className="gm-tab-enter mt-6 max-w-[760px] space-y-5">
          {activeTab === 'general' && (
            <>
              <div className="gm-card p-5">
                <h2 className="gm-label">Appearance</h2>
                <p className="mt-1 text-[12px] text-[var(--muted)]">
                  Follow macOS appearance or lock Gmac to light or dark mode.
                </p>
                <div className="mt-3.5 grid grid-cols-3 gap-3">
                  {(
                    [
                      { id: 'system', label: 'System' },
                      { id: 'light', label: 'Light' },
                      { id: 'dark', label: 'Dark' }
                    ] as const
                  ).map((option) => {
                    const selected = themePref === option.id
                    return (
                      <button
                        key={option.id}
                        type="button"
                        aria-pressed={selected}
                        onClick={() => handleThemeChange(option.id)}
                        className={`app-no-drag group flex cursor-pointer flex-col items-start rounded-[var(--r-md)] border p-2.5 text-left transition-all ${
                          selected
                            ? 'border-[var(--accent)] bg-[var(--accent-soft)] ring-2 ring-[var(--accent-soft)]'
                            : 'border-[var(--line)] bg-[var(--g-surface-alt)] hover:border-[var(--line-strong)]'
                        }`}
                      >
                        <div className="mb-2 flex h-12 w-full overflow-hidden rounded-[var(--r-xs)] border border-[var(--line)]">
                          {option.id === 'system' ? (
                            <>
                              <div className="flex w-1/2 bg-[#f5f5f7] p-1.5">
                                <div className="mr-1 w-2.5 rounded-[2px] bg-[#e2e2e6]" />
                                <div
                                  className="flex-1 rounded-[2px] shadow-2xs"
                                  style={{ backgroundColor: '#ffffff' }}
                                />
                              </div>
                              <div className="flex w-1/2 bg-[#0c0c0e] p-1.5">
                                <div className="mr-1 w-2.5 rounded-[2px] bg-[#1a1a1f]" />
                                <div
                                  className="flex-1 rounded-[2px]"
                                  style={{ backgroundColor: '#17171b' }}
                                />
                              </div>
                            </>
                          ) : option.id === 'light' ? (
                            <div className="flex w-full bg-[#f5f5f7] p-1.5">
                              <div className="mr-1.5 w-4 rounded-[2px] bg-[#e5e5ea]" />
                              <div
                                className="flex-1 space-y-1 rounded-[2px] p-1 shadow-2xs"
                                style={{ backgroundColor: '#ffffff' }}
                              >
                                <div className="h-1.5 w-8 rounded-full bg-[#d4d4d8]" />
                                <div className="h-1 w-5 rounded-full bg-[#e4e4e7]" />
                              </div>
                            </div>
                          ) : (
                            <div className="flex w-full bg-[#0c0c0e] p-1.5">
                              <div className="mr-1.5 w-4 rounded-[2px] bg-[#18181c]" />
                              <div
                                className="flex-1 space-y-1 rounded-[2px] p-1"
                                style={{ backgroundColor: '#1e1e24' }}
                              >
                                <div className="h-1.5 w-8 rounded-full bg-[#3f3f46]" />
                                <div className="h-1 w-5 rounded-full bg-[#27272a]" />
                              </div>
                            </div>
                          )}
                        </div>
                        <span
                          className={`text-[12.5px] font-semibold ${
                            selected ? 'text-[var(--accent-ink)]' : 'text-[var(--ink)]'
                          }`}
                        >
                          {option.label}
                        </span>
                      </button>
                    )
                  })}
                </div>
              </div>

              <div className="gm-card p-5">
                <h2 className="gm-label">Startup &amp; Behavior</h2>
                <div className="mt-3 divide-y divide-[var(--line)]">
                  <SettingSwitchRow
                    label="Open Gmac at login"
                    description="Launch Gmac automatically when you sign in to macOS."
                    checked={settings.openAtLogin}
                    onToggle={() => updateSettings({ openAtLogin: !settings.openAtLogin })}
                  />
                  <SettingSwitchRow
                    label="Ask before quitting while games are running"
                    description="Quitting Gmac stops active Windows processes inside your Spaces."
                    checked={settings.askBeforeQuitting}
                    onToggle={() =>
                      updateSettings({ askBeforeQuitting: !settings.askBeforeQuitting })
                    }
                  />
                  <SettingSwitchRow
                    label="Show Gmac in menu bar"
                    description="Keep quick-launch shortcuts available from the macOS menu bar."
                    checked={settings.showMenuBarExtra}
                    onToggle={() =>
                      updateSettings({ showMenuBarExtra: !settings.showMenuBarExtra })
                    }
                  />
                </div>
              </div>

              <div className="gm-card p-5">
                <h2 className="gm-label">Spaces Folder</h2>
                <p className="mt-1 text-[12px] text-[var(--muted)]">
                  Default location on disk where new Spaces are stored.
                </p>
                <div className="mt-3 flex flex-wrap items-center justify-between gap-2 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3 py-2">
                  <span className="min-w-0 flex-1 truncate font-mono text-[12px] text-[var(--ink-2)]">
                    {settings.defaultPcsLocation}
                  </span>
                  <div className="flex shrink-0 items-center gap-1.5">
                    <button
                      type="button"
                      onClick={() => void handleChoosePcsFolder()}
                      className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                    >
                      Choose...
                    </button>
                    <button
                      type="button"
                      onClick={() => void handleShowInFinder(settings.defaultPcsLocation)}
                      className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                    >
                      <FolderOpenIcon className="h-3.5 w-3.5" />
                      <span>Finder</span>
                    </button>
                  </div>
                </div>
              </div>

              <DisclosureSection
                title="Advanced defaults"
                description="Preferred terminal app for Wine shells and default Windows target for new Spaces."
                badge={advancedGeneralCount > 0 ? `${advancedGeneralCount} customized` : undefined}
              >
                <div className="space-y-4">
                  <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                    <div>
                      <label
                        htmlFor="settings-preferred-terminal"
                        className="text-[13.5px] font-medium text-[var(--ink)]"
                      >
                        Preferred Terminal
                      </label>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Application opened when launching a Wine shell for a Space.
                      </div>
                    </div>
                    <select
                      id="settings-preferred-terminal"
                      value={settings.preferredTerminal}
                      onChange={(event) =>
                        updateSettings({
                          preferredTerminal: event.target
                            .value as AppSettingsData['preferredTerminal']
                        })
                      }
                      className="app-no-drag gm-select"
                    >
                      <option value="terminal">Terminal</option>
                      <option value="iterm">iTerm2</option>
                      <option value="ghostty">Ghostty</option>
                      <option value="warp">Warp</option>
                    </select>
                  </div>

                  <div className="flex flex-col justify-between gap-2 border-t border-[var(--line)] pt-3.5 sm:flex-row sm:items-center">
                    <div>
                      <label
                        htmlFor="settings-default-win"
                        className="text-[13.5px] font-medium text-[var(--ink)]"
                      >
                        Default Windows Version
                      </label>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Initial compatibility target assigned when creating a new Space.
                      </div>
                    </div>
                    <select
                      id="settings-default-win"
                      value={settings.defaultWinVersion}
                      onChange={(event) =>
                        updateSettings({
                          defaultWinVersion: event.target
                            .value as AppSettingsData['defaultWinVersion']
                        })
                      }
                      className="app-no-drag gm-select"
                    >
                      <option value="Windows 11">Windows 11</option>
                      <option value="Windows 10">Windows 10</option>
                      <option value="Windows 8.1">Windows 8.1</option>
                      <option value="Windows 7">Windows 7</option>
                    </select>
                  </div>
                </div>
              </DisclosureSection>
            </>
          )}

          {activeTab === 'gaming' && (
            <>
              <div className="gm-card p-5">
                <h2 className="gm-label">macOS Gaming</h2>
                <div className="mt-2.5 divide-y divide-[var(--line)]">
                  <SettingSwitchRow
                    label="Open Steam when Gmac opens"
                    description="Start Steam in its assigned Space automatically on launch if installed."
                    checked={settings.openSteamAtLaunch}
                    onToggle={() =>
                      updateSettings({ openSteamAtLaunch: !settings.openSteamAtLaunch })
                    }
                  />
                  <SettingSwitchRow
                    label="Game Mode for Windows games"
                    description="Mark Wine processes as games so macOS enables Game Mode in full screen."
                    checked={settings.gameModeEnabled}
                    onToggle={() =>
                      updateSettings({ gameModeEnabled: !settings.gameModeEnabled })
                    }
                  />
                  <SettingSwitchRow
                    label="Fit full-screen games below the notch"
                    description="Expose the display area below the camera notch so UI stays unobstructed."
                    checked={settings.fitBelowNotch}
                    onToggle={() => updateSettings({ fitBelowNotch: !settings.fitBelowNotch })}
                  />
                </div>
              </div>

              <div className="gm-card p-5">
                <h2 className="gm-label">Default Graphics</h2>
                <div className="mt-3 flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                  <div>
                    <label
                      htmlFor="settings-default-graphics"
                      className="text-[13.5px] font-medium text-[var(--ink)]"
                    >
                      Default Graphics Backend
                    </label>
                    <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                      Global DirectX translation layer used for newly created Spaces.
                    </div>
                  </div>
                  <select
                    id="settings-default-graphics"
                    value={settings.defaultGraphicsBackend}
                    onChange={(event) =>
                      void handleGraphicsBackendChange(
                        event.target.value as AppSettingsData['defaultGraphicsBackend']
                      )
                    }
                    className="app-no-drag gm-select"
                  >
                    <option value="recommended">Automatic (Recommended)</option>
                    <option value="d3dMetal">D3DMetal</option>
                    <option value="dxmt">DXMT</option>
                    <option value="dxvk">DXVK</option>
                    <option value="wined3d">WineD3D</option>
                  </select>
                </div>
              </div>

              <div className="gm-card p-5">
                <h2 className="gm-label">macOS Audio Status</h2>
                {audioStatus?.defaultDevice ? (
                  <div className="mt-3 space-y-2">
                    <div className="flex flex-wrap items-center justify-between gap-2 text-[13px]">
                      <span className="font-medium text-[var(--ink)]">
                        Default Output: {audioStatus.defaultDevice.name}
                      </span>
                      <span className="text-[12px] text-[var(--muted)] tabular-nums">
                        {audioStatus.defaultDevice.transportType} &middot;{' '}
                        {Math.round(audioStatus.defaultDevice.sampleRate / 1000)} kHz &middot;{' '}
                        {audioStatus.defaultDevice.outputChannelCount} ch
                      </span>
                    </div>
                    {audioStatus.devices.length > 1 && (
                      <div className="text-[12px] text-[var(--muted)]">
                        {audioStatus.devices.length} output devices detected on this Mac. Configure per-Space device pinning under Space Settings &gt; Audio.
                      </div>
                    )}
                  </div>
                ) : (
                  <div className="mt-2 text-[12.5px] text-[var(--muted)]">
                    Unable to query CoreAudio output devices.
                  </div>
                )}
              </div>
            </>
          )}

          {activeTab === 'graphics' && (
            <>
              <div className="gm-card p-5">
                <h2 className="gm-label">Runtime Components</h2>
                <div className="mt-3 divide-y divide-[var(--line)]">
                  <div className="flex items-center justify-between gap-4 py-3 first:pt-0">
                    <div className="min-w-0 flex-1">
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">Rosetta 2</div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        macOS x86_64 instruction translation required by Windows titles.
                      </div>
                    </div>
                    <StatusBadge installed={systemStatus?.rosettaInstalled ?? false} />
                  </div>

                  <div className="flex items-center justify-between gap-4 py-3">
                    <div className="min-w-0 flex-1">
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Gmac Windows Engine
                      </div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Core compatibility runtime powering every Windows Space.
                      </div>
                    </div>
                    <div className="flex shrink-0 items-center gap-2.5">
                      <StatusBadge installed={systemStatus?.engineInstalled ?? false} />
                      {!systemStatus?.engineInstalled && (
                        <button
                          type="button"
                          disabled={isInstallingEngine}
                          onClick={() => void handleInstallEngine()}
                          className="app-no-drag gm-btn-primary shrink-0 whitespace-nowrap px-3 py-1.5 text-[12.5px]"
                        >
                          {isInstallingEngine && <SpinnerIcon className="h-3.5 w-3.5" />}
                          <span>{isInstallingEngine ? 'Installing...' : 'Install Engine'}</span>
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="flex items-center justify-between gap-4 pt-3">
                    <div className="min-w-0 flex-1">
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Apple Game Porting Toolkit (DirectX 12)
                      </div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        {systemStatus?.detectedToolkitFile
                          ? `Detected disk image: ${systemStatus.detectedToolkitFile}`
                          : 'Required for DirectX 12 titles via Apple D3DMetal.'}
                      </div>
                    </div>
                    <div className="flex shrink-0 items-center gap-2.5">
                      <StatusBadge installed={systemStatus?.toolkitInstalled ?? false} />
                      <button
                        type="button"
                        disabled={isInstallingToolkit}
                        onClick={() => void handleImportToolkit()}
                        className="app-no-drag gm-btn-secondary shrink-0 whitespace-nowrap px-3 py-1.5 text-[12.5px]"
                      >
                        {isInstallingToolkit && <SpinnerIcon className="h-3.5 w-3.5" />}
                        <span>
                          {isInstallingToolkit
                            ? 'Importing...'
                            : systemStatus?.toolkitInstalled
                              ? 'Re-import (.dmg)'
                              : 'Import Toolkit (.dmg)'}
                        </span>
                      </button>
                    </div>
                  </div>
                </div>
              </div>

              {onOpenOnboarding && (
                <div className="gm-card flex flex-wrap items-center justify-between gap-4 p-5">
                  <div>
                    <div className="text-[13.5px] font-semibold text-[var(--ink)]">Setup Wizard</div>
                    <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                      Re-run first-time setup to inspect engine downloads, GPTK import, or Space migration.
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={onOpenOnboarding}
                    className="app-no-drag gm-btn-secondary px-3.5 py-1.5 text-[12.5px]"
                  >
                    <SettingsGearIcon className="h-4 w-4" />
                    <span>Open Setup Wizard</span>
                  </button>
                </div>
              )}
            </>
          )}

          {activeTab === 'storage' && (
            <>
              <div className="gm-card p-5">
                <h2 className="gm-label">Spaces &amp; Maintenance</h2>
                <div className="mt-3 divide-y divide-[var(--line)]">
                  <div className="flex items-center justify-between gap-4 py-3 first:pt-0">
                    <div className="min-w-0">
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Spaces Folder
                      </div>
                      <div className="mt-0.5 truncate font-mono text-[12px] text-[var(--muted)]">
                        {settings.defaultPcsLocation}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void handleShowInFinder(settings.defaultPcsLocation)}
                      className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12.5px]"
                    >
                      <FolderOpenIcon className="h-3.5 w-3.5" />
                      <span>Show in Finder</span>
                    </button>
                  </div>

                  <div className="flex items-center justify-between gap-4 py-3">
                    <div>
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">Shader Caches</div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Games rebuild shaders as they run, so the first minutes after clearing may stutter.
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setConfirmClearShaders(true)}
                      className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12.5px]"
                    >
                      Clear...
                    </button>
                  </div>

                  <div className="flex items-center justify-between gap-4 pt-3">
                    <div>
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Migrate from Original Whisky
                      </div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        {systemStatus && systemStatus.legacyWhiskyBottles.length > 0
                          ? `${systemStatus.legacyWhiskyBottles.length} unimported Whisky bottle(s) detected.`
                          : 'Import existing Whisky containers into Gmac in place.'}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setShowWhiskyModal(true)}
                      className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12.5px]"
                    >
                      Migrate...
                    </button>
                  </div>
                </div>
              </div>

              <DisclosureSection
                title="Advanced storage, logs, and reset"
                description="Diagnostic log retention, logs directory, and local preference reset."
              >
                <div className="divide-y divide-[var(--line)]">
                  <div className="flex flex-col justify-between gap-2 pb-3 sm:flex-row sm:items-center">
                    <div>
                      <label
                        htmlFor="settings-log-retention"
                        className="text-[13.5px] font-medium text-[var(--ink)]"
                      >
                        Keep Wine Logs For
                      </label>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Older launch diagnostic logs are cleaned up automatically.
                      </div>
                    </div>
                    <select
                      id="settings-log-retention"
                      value={settings.logRetentionDays}
                      onChange={(event) =>
                        void updateSettings({
                          logRetentionDays: Number(
                            event.target.value
                          ) as AppSettingsData['logRetentionDays']
                        })
                      }
                      className="app-no-drag gm-select"
                    >
                      <option value={1}>1 day</option>
                      <option value={7}>1 week</option>
                      <option value={30}>1 month</option>
                      <option value={0}>Forever</option>
                    </select>
                  </div>

                  <div className="flex items-center justify-between gap-4 py-3">
                    <div className="min-w-0">
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Logs Folder
                      </div>
                      <div className="mt-0.5 truncate font-mono text-[12px] text-[var(--muted)]">
                        {settings.logsFolder}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void handleShowInFinder(settings.logsFolder)}
                      className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12.5px]"
                    >
                      <FolderOpenIcon className="h-3.5 w-3.5" />
                      <span>Show in Finder</span>
                    </button>
                  </div>

                  <div className="flex items-center justify-between gap-4 pt-3">
                    <div>
                      <div className="text-[13.5px] font-medium text-[var(--ink)]">
                        Reset Local UI Preferences
                      </div>
                      <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                        Restore Gmac settings, per-game overrides, Space configurations, and favorites.
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setConfirmResetPrefs(true)}
                      className="app-no-drag gm-btn-danger shrink-0 px-3 py-1.5 text-[12.5px]"
                    >
                      Reset...
                    </button>
                  </div>
                </div>
              </DisclosureSection>
            </>
          )}

          {activeTab === 'updates' && (
            <>
              <div className="gm-card p-5">
                <h2 className="gm-label">Automatic Updates</h2>
                <div className="mt-3 divide-y divide-[var(--line)]">
                  <SettingSwitchRow
                    label="Check for Gmac updates automatically"
                    description="Download and prompt when new desktop releases are published."
                    checked={settings.autoCheckAppUpdates}
                    onToggle={() =>
                      void updateSettings({ autoCheckAppUpdates: !settings.autoCheckAppUpdates })
                    }
                  />
                  <SettingSwitchRow
                    label="Check for Gmac Windows Engine updates automatically"
                    description="Keep Wine compatibility and graphics translation payloads up to date."
                    checked={settings.autoCheckEngineUpdates}
                    onToggle={() =>
                      void updateSettings({ autoCheckEngineUpdates: !settings.autoCheckEngineUpdates })
                    }
                  />
                </div>
              </div>

              <div className="gm-card p-5">
                <div className="flex flex-wrap items-start justify-between gap-4">
                  <div>
                    <h2 className="text-[15px] font-semibold text-[var(--ink)]">
                      {appInfo?.name ?? 'Gmac'}
                    </h2>
                    <div className="mt-0.5 text-[12.5px] text-[var(--muted)] tabular-nums">
                      Version {appInfo?.version ?? '0.4.0'} &middot; macOS ({appInfo?.arch ?? 'arm64'})
                    </div>
                  </div>
                  <div className="flex flex-wrap items-center gap-2">
                    <button
                      type="button"
                      disabled={isCheckingUpdates}
                      onClick={() => {
                        setIsCheckingUpdates(true)
                        void window.gmac
                          ?.checkUpdates()
                          .then((res) => {
                            setUpdateStatus(res)
                            if (!res.appUpdateAvailable && !res.engineUpdateAvailable) {
                              showTransientNotice('Gmac and Wine engine are up to date.')
                            }
                          })
                          .finally(() => setIsCheckingUpdates(false))
                      }}
                      className="app-no-drag gm-btn-primary px-3 py-1.5 text-[12.5px]"
                    >
                      {isCheckingUpdates && <SpinnerIcon className="h-3.5 w-3.5" />}
                      <span>{isCheckingUpdates ? 'Checking...' : 'Check for Updates'}</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => void handleOpenGitHub()}
                      className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
                    >
                      <span>View on GitHub</span>
                      <ExternalLinkIcon className="h-3.5 w-3.5" />
                    </button>
                  </div>
                </div>

                {updateStatus && (
                  <div className="gm-pill-enter gm-card-alt mt-4 space-y-2 p-3.5 text-[12.5px]">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="font-medium text-[var(--ink)]">
                        {updateStatus.appUpdateAvailable
                          ? `App update available: ${updateStatus.appReleaseTitle ?? updateStatus.latestAppVersion}`
                          : `App is up to date (${updateStatus.currentAppVersion})`}
                      </span>
                      {updateStatus.appUpdateAvailable && updateStatus.appReleaseUrl && (
                        <button
                          type="button"
                          onClick={() =>
                            void window.gmac?.openExternalUrl(updateStatus.appReleaseUrl!)
                          }
                          className="app-no-drag cursor-pointer font-semibold text-[var(--accent-ink)] underline"
                        >
                          Download Release
                        </button>
                      )}
                    </div>
                    <div className="flex flex-wrap items-center justify-between gap-2 text-[var(--muted)]">
                      <span>
                        Engine:{' '}
                        {updateStatus.engineUpdateAvailable
                          ? `Update available (${updateStatus.currentEngineVersion ?? 'none'} -> ${updateStatus.latestEngineVersion})`
                          : `Up to date (${updateStatus.currentEngineVersion ?? updateStatus.latestEngineVersion})`}
                      </span>
                      {updateStatus.engineUpdateAvailable && (
                        <button
                          type="button"
                          onClick={() => void handleInstallEngine()}
                          className="app-no-drag cursor-pointer font-semibold text-[var(--accent-ink)] underline"
                        >
                          Update Engine
                        </button>
                      )}
                    </div>
                  </div>
                )}

                <p className="mt-4 border-t border-[var(--line)] pt-3 text-[12px] text-[var(--muted)]">
                  Released under the GNU General Public License v3.0. Fork of Whisky.
                </p>
              </div>

              {appInfo && (
                <DisclosureSection
                  title="Technical version details"
                  description="Underlying desktop shell, rendering engine, and runtime versions."
                >
                  <dl className="grid grid-cols-3 gap-3 text-[12.5px]">
                    <div>
                      <dt className="text-[var(--muted)]">Electron</dt>
                      <dd className="mt-0.5 font-medium text-[var(--ink)] tabular-nums">
                        {appInfo.versions.electron}
                      </dd>
                    </div>
                    <div>
                      <dt className="text-[var(--muted)]">Chromium</dt>
                      <dd className="mt-0.5 font-medium text-[var(--ink)] tabular-nums">
                        {appInfo.versions.chrome}
                      </dd>
                    </div>
                    <div>
                      <dt className="text-[var(--muted)]">Node.js</dt>
                      <dd className="mt-0.5 font-medium text-[var(--ink)] tabular-nums">
                        {appInfo.versions.node}
                      </dd>
                    </div>
                  </dl>
                </DisclosureSection>
              )}
            </>
          )}
        </div>
      </div>

      {confirmClearShaders && (
        <div
          className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
          onClick={() => setConfirmClearShaders(false)}
        >
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby="clear-shaders-title"
            className="gm-modal-panel w-full max-w-sm rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
            onClick={(event) => event.stopPropagation()}
          >
            <h2 id="clear-shaders-title" className="text-[17px] font-semibold text-[var(--ink)]">
              Clear shader caches?
            </h2>
            <p className="mt-1.5 text-[13px] leading-relaxed text-[var(--muted)]">
              Running Spaces will be stopped before clearing compiled graphics caches.
            </p>
            <div className="mt-5 flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setConfirmClearShaders(false)}
                className="gm-btn-secondary px-3.5 py-1.5 text-[13px]"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={() => void handleConfirmClearShaders()}
                className="gm-btn-danger px-3.5 py-1.5 text-[13px]"
              >
                Stop Spaces and Clear
              </button>
            </div>
          </div>
        </div>
      )}

      {confirmResetPrefs && (
        <div
          className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
          onClick={() => setConfirmResetPrefs(false)}
        >
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby="reset-prefs-title"
            className="gm-modal-panel w-full max-w-sm rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
            onClick={(event) => event.stopPropagation()}
          >
            <h2 id="reset-prefs-title" className="text-[17px] font-semibold text-[var(--ink)]">
              Reset local UI preferences?
            </h2>
            <p className="mt-1.5 text-[13px] leading-relaxed text-[var(--muted)]">
              This restores default app settings, per-game overrides, Space configurations, and clears Home favorites.
            </p>
            <div className="mt-5 flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setConfirmResetPrefs(false)}
                className="gm-btn-secondary px-3.5 py-1.5 text-[13px]"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleConfirmResetPrefs}
                className="gm-btn-danger px-3.5 py-1.5 text-[13px]"
              >
                Reset Preferences
              </button>
            </div>
          </div>
        </div>
      )}

      {showWhiskyModal && (
        <WhiskyMigrationModal
          bottles={systemStatus?.legacyWhiskyBottles ?? []}
          onClose={() => setShowWhiskyModal(false)}
          onImported={(count) => {
            showTransientNotice(`Imported ${count} Space(s) from Whisky.`)
            void refreshSystemStatus()
          }}
        />
      )}
    </div>
  )
}
