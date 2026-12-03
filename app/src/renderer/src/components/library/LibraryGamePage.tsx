import { useEffect, useRef, useState } from 'react'
import type { HomeGameItem, SpaceLiveStatus } from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import { HeartIcon, PcIcon, PlayTriangleIcon, SettingsGearIcon } from '../icons/SidebarIcons'
import { isGameLikelyRunning } from '../../utils/liveStatus'
import { GameDbPresetCard } from './GameDbPresetCard'

interface LibraryGamePageProps {
  game: HomeGameItem
  allGames?: HomeGameItem[]
  isFavorite: boolean
  isLaunching: boolean
  liveSpace?: SpaceLiveStatus | null
  errorMessage: string | null
  onToggleFavorite: () => void
  onPlay: (game: HomeGameItem) => void
  onStopSpace?: (path: string) => Promise<void>
  onOpenPc: (bottlePath: string) => void
}

type DetailTab = 'overview' | 'settings' | 'pc'

type GameGraphicsBackend = 'inherit' | 'recommended' | 'd3dMetal' | 'dxmt' | 'dxvk' | 'wined3d'
type EnhancedSyncMode = 'inherit' | 'msync' | 'esync' | 'off'

interface GameSettingsState {
  graphicsBackend: GameGraphicsBackend
  metal4Enabled: boolean
  shaderCacheEnabled: boolean
  metalHud: boolean
  launchArguments: string
  locale: string
  enhancedSync: EnhancedSyncMode
  virtualDesktop: boolean
  virtualDesktopResolution: '1920x1080' | '2560x1440' | '3840x2160'
  controllerCompatMode: boolean
}

const DEFAULT_GAME_SETTINGS: GameSettingsState = {
  graphicsBackend: 'inherit',
  metal4Enabled: true,
  shaderCacheEnabled: true,
  metalHud: false,
  launchArguments: '',
  locale: 'auto',
  enhancedSync: 'inherit',
  virtualDesktop: false,
  virtualDesktopResolution: '1920x1080',
  controllerCompatMode: false
}

const LOCALE_OPTIONS = [
  { value: 'auto', label: 'System Default' },
  { value: 'en_US', label: 'English' },
  { value: 'ja_JP', label: 'Japanese' },
  { value: 'ko_KR', label: 'Korean' },
  { value: 'zh_CN', label: 'Simplified Chinese' },
  { value: 'zh_TW', label: 'Traditional Chinese' },
  { value: 'de_DE', label: 'German' },
  { value: 'fr_FR', label: 'French' },
  { value: 'es_ES', label: 'Spanish' }
] as const

function loadGameSettings(gameId: string): GameSettingsState {
  try {
    const raw = window.localStorage.getItem(`gmac.gameSettings.${gameId}`)
    if (!raw) {
      return { ...DEFAULT_GAME_SETTINGS }
    }
    const parsed = JSON.parse(raw) as Partial<GameSettingsState>
    return { ...DEFAULT_GAME_SETTINGS, ...parsed }
  } catch {
    return { ...DEFAULT_GAME_SETTINGS }
  }
}

function formatDetailPlaytime(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '0 min'
  }
  if (seconds < 60) {
    return '< 1 min'
  }
  const minutes = Math.round(seconds / 60)
  if (minutes < 60) {
    return `${minutes} min`
  }
  const hours = seconds / 3600
  if (hours < 100) {
    return `${hours.toFixed(1)} hrs`
  }
  return `${Math.round(hours)} hrs`
}

function formatLastPlayed(iso: string | null): string {
  if (!iso) {
    return 'Never'
  }
  const timestamp = Date.parse(iso)
  if (Number.isNaN(timestamp)) {
    return 'Recently'
  }
  const diffHours = (Date.now() - timestamp) / 3_600_000
  if (diffHours < 24) {
    return 'Today'
  }
  if (diffHours < 48) {
    return 'Yesterday'
  }
  return new Intl.DateTimeFormat(undefined, {
    month: 'short',
    day: 'numeric',
    year: 'numeric'
  }).format(new Date(timestamp))
}

interface SettingToggleRowProps {
  label: string
  description: string
  checked: boolean
  onToggle: () => void
}

function SettingToggleRow({ label, description, checked, onToggle }: SettingToggleRowProps) {
  return (
    <div className="flex items-center justify-between gap-4 py-3 first:pt-0 last:pb-0">
      <div className="min-w-0">
        <div className="text-[13.5px] font-medium text-[var(--ink)]">{label}</div>
        <div className="mt-0.5 text-[12px] text-[var(--muted)]">{description}</div>
      </div>
      <button
        type="button"
        role="switch"
        aria-checked={checked}
        onClick={onToggle}
        className={`app-no-drag relative inline-flex h-6 w-11 shrink-0 cursor-pointer items-center rounded-full p-0.5 transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--accent)] ${
          checked ? 'bg-[var(--accent)]' : 'bg-[var(--line-strong)]'
        }`}
      >
        <span
          className={`h-5 w-5 rounded-full bg-white shadow-xs transition-transform duration-150 ${
            checked ? 'translate-x-5' : 'translate-x-0'
          }`}
        />
      </button>
    </div>
  )
}

export function LibraryGamePage({
  game,
  allGames,
  isFavorite,
  isLaunching,
  liveSpace = null,
  errorMessage,
  onToggleFavorite,
  onPlay,
  onStopSpace,
  onOpenPc
}: LibraryGamePageProps) {
  const [activeTab, setActiveTab] = useState<DetailTab>('overview')
  const [settings, setSettings] = useState<GameSettingsState>(() => loadGameSettings(game.id))
  const [savedNoticeVisible, setSavedNoticeVisible] = useState(false)
  const [saveError, setSaveError] = useState<string | null>(null)
  const savedTimerRef = useRef<number | null>(null)
  const launchArgsTimerRef = useRef<number | null>(null)
  const pendingLaunchArgsRef = useRef<string | null>(null)

  const flushLaunchArgs = () => {
    if (launchArgsTimerRef.current !== null) {
      window.clearTimeout(launchArgsTimerRef.current)
      launchArgsTimerRef.current = null
    }
    const pending = pendingLaunchArgsRef.current
    if (pending !== null) {
      pendingLaunchArgsRef.current = null
      void updateSettings({ launchArguments: pending })
    }
  }

  useEffect(() => {
    setSettings(loadGameSettings(game.id))
    setSavedNoticeVisible(false)
    setSaveError(null)
    pendingLaunchArgsRef.current = null
    if (launchArgsTimerRef.current !== null) {
      window.clearTimeout(launchArgsTimerRef.current)
      launchArgsTimerRef.current = null
    }

    if (!window.gmac || game.id.startsWith('mock:')) {
      return
    }
    let cancelled = false
    void window.gmac
      .getGameSettings({
        bottlePath: game.bottlePath,
        launchKind: game.launchKind,
        steamAppId: game.steamAppId ?? null,
        programPath: game.programPath ?? null
      })
      .then((loaded) => {
        if (!cancelled) {
          setSettings(loaded)
        }
      })
      .catch(() => {
        // Fall back to local cache.
      })

    return () => {
      cancelled = true
    }
  }, [game.id, game.bottlePath, game.launchKind, game.steamAppId, game.programPath])

  useEffect(() => {
    return () => {
      if (savedTimerRef.current !== null) {
        window.clearTimeout(savedTimerRef.current)
      }
      if (launchArgsTimerRef.current !== null) {
        window.clearTimeout(launchArgsTimerRef.current)
      }
    }
  }, [])

  const showSavedNotice = () => {
    setSavedNoticeVisible(true)
    if (savedTimerRef.current !== null) {
      window.clearTimeout(savedTimerRef.current)
    }
    savedTimerRef.current = window.setTimeout(() => {
      savedTimerRef.current = null
      setSavedNoticeVisible(false)
    }, 1500)
  }

  const updateSettings = async (patch: Partial<GameSettingsState>) => {
    setSaveError(null)
    setSettings((previous) => {
      const next = { ...previous, ...patch }
      try {
        window.localStorage.setItem(`gmac.gameSettings.${game.id}`, JSON.stringify(next))
      } catch {
        // Ignore storage quota errors in restricted modes.
      }
      return next
    })
    if (window.gmac && !game.id.startsWith('mock:')) {
      try {
        await window.gmac.updateGameSettings(
          {
            bottlePath: game.bottlePath,
            launchKind: game.launchKind,
            steamAppId: game.steamAppId ?? null,
            programPath: game.programPath ?? null
          },
          patch
        )
        showSavedNotice()
      } catch (err) {
        setSaveError(err instanceof Error ? err.message : 'Unable to save game settings.')
      }
      return
    }
    showSavedNotice()
  }

  const resetSettings = async () => {
    const fresh = { ...DEFAULT_GAME_SETTINGS }
    setSaveError(null)
    setSettings(fresh)
    try {
      window.localStorage.removeItem(`gmac.gameSettings.${game.id}`)
    } catch {
      // Ignore storage errors.
    }
    if (window.gmac && !game.id.startsWith('mock:')) {
      try {
        await window.gmac.updateGameSettings(
          {
            bottlePath: game.bottlePath,
            launchKind: game.launchKind,
            steamAppId: game.steamAppId ?? null,
            programPath: game.programPath ?? null
          },
          { reset: true }
        )
        showSavedNotice()
      } catch (err) {
        setSaveError(err instanceof Error ? err.message : 'Unable to reset game settings.')
      }
      return
    }
    showSavedNotice()
  }

  const gameRunning = isGameLikelyRunning(game, liveSpace, allGames)

  return (
    <div className="flex-1 overflow-y-auto bg-[var(--g-page)]">
      <div className="relative flex min-h-[192px] w-full flex-col justify-end overflow-hidden border-b border-[var(--line)] bg-[#141212]">
        {game.artworkDataUrl ? (
          <>
            <img
              src={game.artworkDataUrl}
              alt=""
              aria-hidden="true"
              className="pointer-events-none absolute inset-0 h-full w-full object-cover object-center opacity-80"
            />
            <div className="pointer-events-none absolute inset-0 bg-gradient-to-t from-[#121010]/95 via-[#121010]/45 to-[#121010]/25" />
          </>
        ) : (
          <div className="pointer-events-none absolute inset-0 bg-[#1f1919]" />
        )}

        <div className="relative z-10 mx-auto flex w-full max-w-[1040px] flex-wrap items-end justify-between gap-4 px-6 py-6">
          <div className="min-w-0">
            <h1 className="gm-display truncate text-[26px] leading-tight font-semibold text-white">
              {game.name}
            </h1>
            <div className="mt-1 flex flex-wrap items-center gap-2 text-[12.5px] text-white/80">
              <span>{game.launchKind === 'steam' ? 'Steam app' : 'Windows executable'}</span>
              <span>&middot;</span>
              <span>Space: {game.bottleName}</span>
            </div>
          </div>
          {gameRunning && (
            <span
              className="inline-flex items-center gap-1.5 rounded-[var(--r-xs)] border px-2.5 py-1 text-[12px] font-medium"
              style={{
                backgroundColor: 'rgba(10, 26, 20, 0.85)',
                borderColor: 'rgba(110, 231, 183, 0.35)',
                color: '#6ee7b7'
              }}
            >
              <span className="h-2 w-2 rounded-full bg-emerald-400" />
              Running
            </span>
          )}
        </div>
      </div>

      <div className="border-b border-[var(--line)] bg-[var(--g-surface)] px-6 py-3.5">
        <div className="mx-auto flex w-full max-w-[1040px] flex-wrap items-center justify-between gap-4">
          <div className="flex flex-wrap items-center gap-6">
            <div className="flex items-center gap-2">
              {gameRunning && onStopSpace ? (
                <button
                  type="button"
                  onClick={() => void onStopSpace(game.bottlePath)}
                  className="app-no-drag gm-btn-danger px-5 py-1.5 text-[13px]"
                >
                  Stop
                </button>
              ) : (
                <button
                  type="button"
                  disabled={isLaunching}
                  onClick={() => onPlay(game)}
                  className="app-no-drag gm-btn-primary px-5 py-1.5 text-[13px]"
                >
                  {isLaunching ? (
                    <SpinnerIcon className="h-3.5 w-3.5" />
                  ) : (
                    <PlayTriangleIcon className="h-3.5 w-3.5" />
                  )}
                  <span>{isLaunching ? 'Launching...' : 'Play'}</span>
                </button>
              )}
              {game.programPath && (
                <button
                  type="button"
                  onClick={() => {
                    if (game.programPath) {
                      void window.gmac?.showInFinder(game.programPath)
                    }
                  }}
                  className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
                >
                  Reveal in Finder
                </button>
              )}
            </div>

            <div className="flex flex-wrap items-center gap-6 text-[12.5px]">
              <div>
                <div className="gm-label text-[11.5px]">Last played</div>
                <div className="mt-0.5 font-medium text-[var(--ink)]">
                  {formatLastPlayed(game.lastPlayedIso)}
                </div>
              </div>

              <div>
                <div className="gm-label text-[11.5px]">Playtime</div>
                <div className="mt-0.5 font-medium text-[var(--ink)] tabular-nums">
                  {formatDetailPlaytime(game.totalPlaytimeSeconds)}
                </div>
              </div>

              <button
                type="button"
                onClick={() => onOpenPc(game.bottlePath)}
                className="app-no-drag group cursor-pointer text-left"
              >
                <div className="gm-label text-[11.5px]">Space</div>
                <div className="mt-0.5 font-medium text-[var(--accent-ink)] group-hover:underline">
                  {game.bottleName}
                </div>
              </button>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="button"
              aria-label="Game settings"
              title="Game settings"
              aria-pressed={activeTab === 'settings'}
              onClick={() => setActiveTab((tab) => (tab === 'settings' ? 'overview' : 'settings'))}
              className="app-no-drag inline-flex h-8 w-8 cursor-pointer items-center justify-center rounded-[var(--r-sm)] border transition-colors"
              style={
                activeTab === 'settings'
                  ? {
                      borderColor: 'var(--accent-border)',
                      backgroundColor: 'var(--accent-soft)',
                      color: 'var(--accent-ink)'
                    }
                  : {
                      borderColor: 'var(--line-strong)',
                      backgroundColor: 'var(--g-surface)',
                      color: 'var(--ink-2)'
                    }
              }
            >
              <SettingsGearIcon className="h-4 w-4" />
            </button>

            <button
              type="button"
              aria-label={isFavorite ? 'Remove from favorites' : 'Add to favorites'}
              aria-pressed={isFavorite}
              onClick={onToggleFavorite}
              className="app-no-drag inline-flex h-8 w-8 cursor-pointer items-center justify-center rounded-[var(--r-sm)] border transition-colors"
              style={
                isFavorite
                  ? {
                      borderColor: 'var(--accent-border)',
                      backgroundColor: 'var(--accent-soft)',
                      color: 'var(--accent-ink)'
                    }
                  : {
                      borderColor: 'var(--line-strong)',
                      backgroundColor: 'var(--g-surface)',
                      color: 'var(--ink-2)'
                    }
              }
            >
              <HeartIcon className="h-4 w-4" filled={isFavorite} />
            </button>
          </div>
        </div>
      </div>

      <div className="mx-auto w-full max-w-[1040px] px-6 pt-4 pb-12">
        {(errorMessage || saveError) && (
          <div
            role="alert"
            className="mb-4 rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2 text-[12.5px] text-[var(--danger)]"
          >
            {saveError ?? errorMessage}
          </div>
        )}

        <nav
          aria-label="Game sections"
          className="mt-1 flex items-center gap-6 border-b border-[var(--line)]"
        >
          {(
            [
              { id: 'overview', label: 'Overview' },
              { id: 'settings', label: 'Settings' },
              { id: 'pc', label: 'Space Details' }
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

        <div className="mt-6 grid grid-cols-1 gap-6 md:grid-cols-3">
          <div className="space-y-6 md:col-span-2">
            {activeTab === 'overview' && (
              <div>
                <h2 className="gm-label">Activity</h2>
                <div className="mt-2.5 space-y-3">
                  <div className="gm-card px-5 py-4">
                    <div className="text-[12px] font-medium text-[var(--accent-ink)]">
                      {formatLastPlayed(game.lastPlayedIso)}
                    </div>
                    <div className="mt-1 text-[14px] font-semibold text-[var(--ink)]">
                      {game.totalPlaytimeSeconds > 0
                        ? `Played ${formatDetailPlaytime(game.totalPlaytimeSeconds)} total in ${game.bottleName}`
                        : `Installed in ${game.bottleName} with no recorded sessions yet`}
                    </div>
                    <p className="mt-1 text-[12.5px] text-[var(--muted)]">
                      {game.launchKind === 'steam'
                        ? 'Launched through Steam inside this Space.'
                        : 'Launched directly as a Windows executable.'}
                    </p>
                  </div>
                </div>
                <GameDbPresetCard game={game} />
              </div>
            )}

            {activeTab === 'settings' && (
              <div className="space-y-5">
                <div className="flex items-center justify-between gap-3">
                  <div>
                    <h2 className="text-[15px] font-semibold text-[var(--ink)]">Game settings</h2>
                    <p className="mt-0.5 text-[12.5px] text-[var(--muted)]">
                      Override Space defaults when launching {game.name}.
                    </p>
                  </div>
                  <div className="flex items-center gap-2.5">
                    {savedNoticeVisible && (
                      <span className="rounded-md bg-[var(--ok-soft)] px-2.5 py-0.5 text-[11.5px] font-medium text-[var(--ok)]">
                        Saved
                      </span>
                    )}
                    <button
                      type="button"
                      onClick={() => void resetSettings()}
                      className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                    >
                      Reset to Space Defaults
                    </button>
                  </div>
                </div>

                <div className="gm-card p-5">
                  <h3 className="gm-label">Graphics &amp; Rendering</h3>
                  <div className="mt-3 space-y-3.5">
                    <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                      <div>
                        <label
                          htmlFor="game-graphics-backend"
                          className="text-[13.5px] font-medium text-[var(--ink)]"
                        >
                          Graphics Backend
                        </label>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Choose which DirectX translation layer this title uses.
                        </div>
                      </div>
                      <select
                        id="game-graphics-backend"
                        value={settings.graphicsBackend}
                        onChange={(event) =>
                          void updateSettings({
                            graphicsBackend: event.target.value as GameGraphicsBackend
                          })
                        }
                        className="app-no-drag gm-select"
                      >
                        <option value="inherit">Inherit from Space</option>
                        <option value="recommended">Automatic</option>
                        <option value="d3dMetal">D3DMetal</option>
                        <option value="dxmt">DXMT</option>
                        <option value="dxvk">DXVK</option>
                        <option value="wined3d">WineD3D</option>
                      </select>
                    </div>

                    <div className="divide-y divide-[var(--line)] border-t border-[var(--line)] pt-3">
                      <SettingToggleRow
                        label="Metal 4 (DirectX 12)"
                        description="Use Metal 4 command encoding for D3D12 titles when supported."
                        checked={settings.metal4Enabled}
                        onToggle={() =>
                          void updateSettings({ metal4Enabled: !settings.metal4Enabled })
                        }
                      />
                      <SettingToggleRow
                        label="Shader Cache"
                        description="Keep compiled shaders on disk to reduce in-game stutter."
                        checked={settings.shaderCacheEnabled}
                        onToggle={() =>
                          void updateSettings({ shaderCacheEnabled: !settings.shaderCacheEnabled })
                        }
                      />
                      <SettingToggleRow
                        label="Metal Performance HUD"
                        description="Show live FPS and GPU timing overlay while playing."
                        checked={settings.metalHud}
                        onToggle={() => void updateSettings({ metalHud: !settings.metalHud })}
                      />
                    </div>
                  </div>
                </div>

                <div className="gm-card p-5">
                  <h3 className="gm-label">Launch Options &amp; Environment</h3>
                  <div className="mt-3.5 space-y-3.5">
                    <div>
                      <label
                        htmlFor="game-launch-args"
                        className="block text-[13.5px] font-medium text-[var(--ink)]"
                      >
                        Launch Arguments
                      </label>
                      <input
                        id="game-launch-args"
                        type="text"
                        value={settings.launchArguments}
                        onChange={(event) => {
                          const value = event.target.value
                          setSettings((previous) => {
                            const next = { ...previous, launchArguments: value }
                            try {
                              window.localStorage.setItem(
                                `gmac.gameSettings.${game.id}`,
                                JSON.stringify(next)
                              )
                            } catch {
                              // Ignore storage quota errors in restricted modes.
                            }
                            return next
                          })
                          pendingLaunchArgsRef.current = value
                          if (launchArgsTimerRef.current !== null) {
                            window.clearTimeout(launchArgsTimerRef.current)
                          }
                          launchArgsTimerRef.current = window.setTimeout(() => {
                            launchArgsTimerRef.current = null
                            flushLaunchArgs()
                          }, 300)
                        }}
                        onBlur={flushLaunchArgs}
                        placeholder="e.g. -windowed -skipintro"
                        className="app-no-drag gm-input mt-1.5 w-full"
                      />
                    </div>

                    <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                      <div>
                        <label
                          htmlFor="game-locale"
                          className="text-[13.5px] font-medium text-[var(--ink)]"
                        >
                          Windows Locale
                        </label>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Locale reported to the game for text and save encoding.
                        </div>
                      </div>
                      <select
                        id="game-locale"
                        value={settings.locale}
                        onChange={(event) => void updateSettings({ locale: event.target.value })}
                        className="app-no-drag gm-select"
                      >
                        {LOCALE_OPTIONS.map((option) => (
                          <option key={option.value} value={option.value}>
                            {option.label}
                          </option>
                        ))}
                      </select>
                    </div>

                    <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                      <div>
                        <div className="text-[13.5px] font-medium text-[var(--ink)]">
                          Enhanced Sync
                        </div>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Thread synchronization method used by the compatibility runtime.
                        </div>
                      </div>
                      <div className="gm-segmented">
                        {(
                          [
                            { id: 'inherit', label: 'Inherit' },
                            { id: 'msync', label: 'MSync' },
                            { id: 'esync', label: 'ESync' },
                            { id: 'off', label: 'Off' }
                          ] as const
                        ).map((mode) => (
                          <button
                            key={mode.id}
                            type="button"
                            aria-pressed={settings.enhancedSync === mode.id}
                            onClick={() => void updateSettings({ enhancedSync: mode.id })}
                            data-active={settings.enhancedSync === mode.id}
                            className="app-no-drag gm-segmented-btn"
                          >
                            {mode.label}
                          </button>
                        ))}
                      </div>
                    </div>
                  </div>
                </div>

                <div className="gm-card p-5">
                  <h3 className="gm-label">Display &amp; Controller</h3>
                  <div className="mt-3 divide-y divide-[var(--line)]">
                    <div className="pb-3">
                      <SettingToggleRow
                        label="Virtual Desktop"
                        description="Run this game inside a fixed-size Windows desktop window."
                        checked={settings.virtualDesktop}
                        onToggle={() =>
                          void updateSettings({ virtualDesktop: !settings.virtualDesktop })
                        }
                      />
                      {settings.virtualDesktop && (
                        <div className="mt-2.5 flex items-center justify-between gap-4 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3 py-2">
                          <span className="text-[12.5px] font-medium text-[var(--ink-2)]">
                            Desktop Resolution
                          </span>
                          <select
                            aria-label="Desktop resolution"
                            value={settings.virtualDesktopResolution}
                            onChange={(event) =>
                              void updateSettings({
                                virtualDesktopResolution: event.target
                                  .value as GameSettingsState['virtualDesktopResolution']
                              })
                            }
                            className="app-no-drag gm-select py-1 text-[12px]"
                          >
                            <option value="1920x1080">1920 x 1080</option>
                            <option value="2560x1440">2560 x 1440</option>
                            <option value="3840x2160">3840 x 2160</option>
                          </select>
                        </div>
                      )}
                    </div>

                    <div className="pt-3">
                      <SettingToggleRow
                        label="Controller Compatibility Mode"
                        description="Force legacy XInput mapping if native controller buttons behave unexpectedly."
                        checked={settings.controllerCompatMode}
                        onToggle={() =>
                          void updateSettings({
                            controllerCompatMode: !settings.controllerCompatMode
                          })
                        }
                      />
                    </div>
                  </div>
                </div>
              </div>
            )}

            {activeTab === 'pc' && (
              <div className="gm-card p-5">
                <div className="flex items-center justify-between gap-4">
                  <h2 className="text-[15px] font-semibold text-[var(--ink)]">Space environment</h2>
                  <button
                    type="button"
                    onClick={() => onOpenPc(game.bottlePath)}
                    className="app-no-drag cursor-pointer text-[12.5px] font-medium text-[var(--accent-ink)] hover:underline"
                  >
                    Open Space &rarr;
                  </button>
                </div>
                <dl className="mt-4 space-y-3 text-[13px]">
                  <div>
                    <dt className="text-[var(--muted)]">Space Name</dt>
                    <dd className="mt-0.5 font-medium text-[var(--ink)]">{game.bottleName}</dd>
                  </div>
                  <div>
                    <dt className="text-[var(--muted)]">Container Path</dt>
                    <dd className="mt-0.5 flex flex-wrap items-center gap-2 font-mono text-[12px] text-[var(--ink-2)]">
                      <span className="break-all">{game.bottlePath}</span>
                      <button
                        type="button"
                        onClick={() => void window.gmac?.showInFinder(game.bottlePath)}
                        className="app-no-drag gm-btn-secondary px-2 py-0.5 font-sans text-[11px]"
                      >
                        Reveal in Finder
                      </button>
                    </dd>
                  </div>
                  {game.steamAppId != null && (
                    <div>
                      <dt className="text-[var(--muted)]">Steam App ID</dt>
                      <dd className="mt-0.5 font-medium text-[var(--ink)] tabular-nums">
                        {game.steamAppId}
                      </dd>
                    </div>
                  )}
                  {game.programPath && (
                    <div>
                      <dt className="text-[var(--muted)]">Executable</dt>
                      <dd className="mt-0.5 flex flex-wrap items-center gap-2 font-mono text-[12px] text-[var(--ink-2)]">
                        <span className="break-all">{game.programPath}</span>
                        <button
                          type="button"
                          onClick={() => {
                            if (game.programPath) {
                              void window.gmac?.showInFinder(game.programPath)
                            }
                          }}
                          className="app-no-drag gm-btn-secondary px-2 py-0.5 font-sans text-[11px]"
                        >
                          Reveal in Finder
                        </button>
                      </dd>
                    </div>
                  )}
                </dl>
              </div>
            )}
          </div>

          <div className="space-y-4">
            <div className="gm-card p-4">
              <div className="flex items-center justify-between">
                <span className="gm-label">Space</span>
                <PcIcon className="h-4 w-4 text-[var(--accent-ink)]" />
              </div>
              <div className="mt-2 text-[15px] font-semibold text-[var(--ink)]">
                {game.bottleName}
              </div>
              <div className="mt-0.5 text-[12.5px] text-[var(--muted)]">
                {game.launchKind === 'steam' ? 'Steam library' : 'Windows executable'}
              </div>
              <button
                type="button"
                onClick={() => onOpenPc(game.bottlePath)}
                className="app-no-drag mt-3 inline-flex cursor-pointer items-center text-[12.5px] font-medium text-[var(--accent-ink)] hover:underline"
              >
                Open Space settings &rarr;
              </button>
            </div>

            <div className="gm-card p-4">
              <div className="gm-label">Session summary</div>
              <dl className="mt-3 space-y-2.5 text-[13px]">
                <div className="flex items-center justify-between">
                  <dt className="text-[var(--muted)]">Total playtime</dt>
                  <dd className="font-semibold text-[var(--ink)] tabular-nums">
                    {formatDetailPlaytime(game.totalPlaytimeSeconds)}
                  </dd>
                </div>
                <div className="flex items-center justify-between">
                  <dt className="text-[var(--muted)]">Past 2 weeks</dt>
                  <dd className="font-medium text-[var(--ink)] tabular-nums">
                    {formatDetailPlaytime(game.lastTwoWeeksSeconds)}
                  </dd>
                </div>
                <div className="flex items-center justify-between">
                  <dt className="text-[var(--muted)]">Last played</dt>
                  <dd className="font-medium text-[var(--ink)]">
                    {formatLastPlayed(game.lastPlayedIso)}
                  </dd>
                </div>
              </dl>
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}
