import { useEffect, useMemo, useRef, useState, type FormEvent } from 'react'
import type {
  BottleConfig,
  BottleSummary,
  HomeGameItem,
  HomeLauncherItem,
  SpaceLiveStatus
} from '../../../../shared/ipc'
import { LauncherBrandImage } from '../icons/LauncherLogos'
import { GameControllerIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { PcGlyph } from '../icons/PcIcons'
import {
  FolderOpenIcon,
  PencilIcon,
  PlayTriangleIcon,
  SearchIcon,
  TrashIcon
} from '../icons/SidebarIcons'
import { DisclosureSection, SettingSwitchRow, TabBar } from '../shared/UiPrimitives'
import { AudioConfigCard } from './AudioConfigCard'
import { DllOverridesEditor } from './DllOverridesEditor'
import { PinsPanel } from './PinsPanel'
import { ProcessesPanel } from './ProcessesPanel'
import { WinetricksPanel } from './WinetricksPanel'

interface PcPageProps {
  pc: BottleSummary
  games: HomeGameItem[]
  launchers: HomeLauncherItem[]
  launchingId: string | null
  steamRunning?: boolean
  liveSpace?: SpaceLiveStatus | null
  errorMessage: string | null
  isManagedPc: boolean
  onPlayGame: (game: HomeGameItem) => void
  onOpenGame: (gameId: string) => void
  onOpenLauncher: (launcher: HomeLauncherItem) => void
  onRunExecutable: (pc: BottleSummary, programPath: string) => Promise<void>
  onStopSpace?: (path: string) => Promise<void>
  onRequestChangeIcon: (pc: BottleSummary) => void
  onRenamePc: (path: string, newName: string) => Promise<void>
  onRequestDeletePc: (pc: BottleSummary) => void
}

type PcTab = 'overview' | 'configuration' | 'processes' | 'winetricks' | 'pins' | 'games'

type PcConfigState = BottleConfig

function buildDefaultPcConfig(pc: BottleSummary): PcConfigState {
  const validBackends = ['recommended', 'd3dMetal', 'dxmt', 'dxvk', 'wined3d'] as const
  const backend = validBackends.includes(pc.graphicsBackend as PcConfigState['graphicsBackend'])
    ? (pc.graphicsBackend as PcConfigState['graphicsBackend'])
    : 'recommended'

  const validVersions = ['Windows 11', 'Windows 10', 'Windows 8.1', 'Windows 7'] as const
  const winVersion = validVersions.includes(pc.windowsVersion as PcConfigState['windowsVersion'])
    ? (pc.windowsVersion as PcConfigState['windowsVersion'])
    : 'Windows 10'

  return {
    windowsVersion: winVersion,
    enhancedSync: 'msync',
    avxEnabled: true,
    graphicsBackend: backend,
    metalHud: false,
    dxrEnabled: true,
    shaderCacheEnabled: true,
    retinaMode: false,
    virtualDesktop: false,
    virtualDesktopResolution: '1920x1080',
    controllerCompatMode: false,
    dxvk: false,
    dxvkAsync: true,
    dxvkHud: 'off',
    dpi: 96,
    dllOverrides: [],
    audioDriver: 'auto',
    audioLatencyPreset: 'defaultPreset',
    outputDeviceMode: 'followSystem',
    pinnedDeviceName: null
  }
}

function loadPcConfig(pc: BottleSummary): PcConfigState {
  const defaults = buildDefaultPcConfig(pc)
  try {
    const raw = window.localStorage.getItem(`gmac.pcConfig.${pc.path}`)
    if (!raw) {
      return defaults
    }
    return { ...defaults, ...(JSON.parse(raw) as Partial<PcConfigState>) }
  } catch {
    return defaults
  }
}

function formatTotalPlaytime(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '0 hrs'
  }
  if (seconds < 3600) {
    return `${Math.max(1, Math.round(seconds / 60))} min`
  }
  const hours = seconds / 3600
  return hours < 100 ? `${hours.toFixed(1)} hrs` : `${Math.round(hours)} hrs`
}

function formatBackendLabel(backend: string): string {
  switch (backend) {
    case 'd3dMetal':
      return 'D3DMetal'
    case 'dxmt':
      return 'DXMT'
    case 'dxvk':
      return 'DXVK'
    case 'wined3d':
      return 'WineD3D'
    case 'recommended':
    default:
      return 'Recommended'
  }
}

export function PcPage({
  pc,
  games,
  launchers,
  launchingId,
  steamRunning = false,
  liveSpace = null,
  errorMessage,
  isManagedPc,
  onPlayGame,
  onOpenGame,
  onOpenLauncher,
  onRunExecutable,
  onStopSpace,
  onRequestChangeIcon,
  onRenamePc,
  onRequestDeletePc
}: PcPageProps) {
  const [activeTab, setActiveTab] = useState<PcTab>('overview')
  const [config, setConfig] = useState<PcConfigState>(() => loadPcConfig(pc))
  const [searchQuery, setSearchQuery] = useState('')
  const [isRenaming, setIsRenaming] = useState(false)
  const [renameDraft, setRenameDraft] = useState(pc.name)
  const [copiedPath, setCopiedPath] = useState(false)
  const [savedNoticeVisible, setSavedNoticeVisible] = useState(false)
  const [isMoreMenuOpen, setIsMoreMenuOpen] = useState(false)
  const [actionNotice, setActionNotice] = useState<string | null>(null)
  const [configError, setConfigError] = useState<string | null>(null)

  const renameInputRef = useRef<HTMLInputElement>(null)
  const moreMenuRef = useRef<HTMLDivElement>(null)
  const savedTimerRef = useRef<number | null>(null)
  const copyTimerRef = useRef<number | null>(null)
  const noticeTimerRef = useRef<number | null>(null)
  const dpiTimerRef = useRef<number | null>(null)
  const pendingDpiRef = useRef<number | null>(null)
  const latestPcRef = useRef(pc)
  latestPcRef.current = pc

  useEffect(() => {
    const currentPc = latestPcRef.current
    setConfig(loadPcConfig(currentPc))
    setRenameDraft(currentPc.name)
    setIsRenaming(false)
    setSearchQuery('')
    setActionNotice(null)
    pendingDpiRef.current = null
    if (dpiTimerRef.current !== null) {
      window.clearTimeout(dpiTimerRef.current)
      dpiTimerRef.current = null
    }

    if (!isManagedPc || !window.gmac) {
      return
    }
    let cancelled = false
    void window.gmac
      .getBottleConfig(pc.path)
      .then((loaded) => {
        if (!cancelled) {
          setConfig(loaded)
        }
      })
      .catch(() => {
        // Fall back to cached local config.
      })

    return () => {
      cancelled = true
    }
  }, [pc.path, isManagedPc])

  useEffect(() => {
    if (!isRenaming) {
      return
    }
    requestAnimationFrame(() => {
      renameInputRef.current?.focus()
      renameInputRef.current?.select()
    })
  }, [isRenaming])

  useEffect(() => {
    if (!isMoreMenuOpen) {
      return
    }
    const handlePointerDown = (event: globalThis.PointerEvent) => {
      if (!moreMenuRef.current?.contains(event.target as Node)) {
        setIsMoreMenuOpen(false)
      }
    }
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setIsMoreMenuOpen(false)
      }
    }
    window.addEventListener('pointerdown', handlePointerDown)
    window.addEventListener('keydown', handleKeyDown)
    return () => {
      window.removeEventListener('pointerdown', handlePointerDown)
      window.removeEventListener('keydown', handleKeyDown)
    }
  }, [isMoreMenuOpen])

  useEffect(() => {
    return () => {
      if (savedTimerRef.current !== null) {
        window.clearTimeout(savedTimerRef.current)
      }
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current)
      }
      if (noticeTimerRef.current !== null) {
        window.clearTimeout(noticeTimerRef.current)
      }
      if (dpiTimerRef.current !== null) {
        window.clearTimeout(dpiTimerRef.current)
      }
    }
  }, [])

  const pcGames = useMemo(
    () =>
      games.filter(
        (game) => game.bottlePath === pc.path || game.bottleName === pc.name
      ),
    [games, pc.path, pc.name]
  )

  const pcLaunchers = useMemo(
    () =>
      launchers.filter(
        (launcher) =>
          launcher.installed &&
          (launcher.bottlePath === pc.path || launcher.bottleName === pc.name)
      ),
    [launchers, pc.path, pc.name]
  )

  const filteredPcGames = useMemo(() => {
    const query = searchQuery.trim().toLowerCase()
    const base = [...pcGames].sort((a, b) => a.name.localeCompare(b.name))
    if (!query) {
      return base
    }
    return base.filter((game) => game.name.toLowerCase().includes(query))
  }, [pcGames, searchQuery])

  const totalPlaytimeSeconds = useMemo(
    () => pcGames.reduce((sum, game) => sum + game.totalPlaytimeSeconds, 0),
    [pcGames]
  )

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

  const updateConfig = async (patch: Partial<PcConfigState>) => {
    setConfigError(null)
    setConfig((previous) => {
      const next = { ...previous, ...patch }
      try {
        window.localStorage.setItem(`gmac.pcConfig.${pc.path}`, JSON.stringify(next))
      } catch {
        // Ignore storage errors.
      }
      return next
    })
    if (isManagedPc && window.gmac) {
      try {
        await window.gmac.updateBottleConfig(pc.path, patch)
        showSavedNotice()
      } catch (err) {
        setConfigError(err instanceof Error ? err.message : 'Unable to save Space configuration.')
      }
      return
    }
    showSavedNotice()
  }

  const flushPendingDpi = () => {
    if (dpiTimerRef.current !== null) {
      window.clearTimeout(dpiTimerRef.current)
      dpiTimerRef.current = null
    }
    const pendingDpi = pendingDpiRef.current
    if (pendingDpi !== null) {
      pendingDpiRef.current = null
      void updateConfig({ dpi: pendingDpi })
    }
  }

  const scheduleDpiUpdate = (nextDpi: number) => {
    setConfig((previous) => {
      const next = { ...previous, dpi: nextDpi }
      try {
        window.localStorage.setItem(`gmac.pcConfig.${pc.path}`, JSON.stringify(next))
      } catch {
        // Ignore storage errors.
      }
      return next
    })
    pendingDpiRef.current = nextDpi
    if (dpiTimerRef.current !== null) {
      window.clearTimeout(dpiTimerRef.current)
    }
    dpiTimerRef.current = window.setTimeout(() => {
      dpiTimerRef.current = null
      flushPendingDpi()
    }, 300)
  }

  const handleRenameSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const trimmed = renameDraft.trim()
    setIsRenaming(false)
    if (!trimmed || trimmed === pc.name) {
      setRenameDraft(pc.name)
      return
    }
    await onRenamePc(pc.path, trimmed)
  }

  const showTransientNotice = (message: string) => {
    setActionNotice(message)
    if (noticeTimerRef.current !== null) {
      window.clearTimeout(noticeTimerRef.current)
    }
    noticeTimerRef.current = window.setTimeout(() => {
      noticeTimerRef.current = null
      setActionNotice(null)
    }, 2400)
  }

  const handleCopyPath = async () => {
    try {
      await navigator.clipboard.writeText(pc.path)
      setCopiedPath(true)
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current)
      }
      copyTimerRef.current = window.setTimeout(() => {
        copyTimerRef.current = null
        setCopiedPath(false)
      }, 1400)
    } catch {
      // Clipboard unavailable.
    }
  }

  const handleRunProgramClick = async () => {
    if (!pc.isAvailable || launchingId !== null) {
      return
    }
    const picked = await window.gmac?.pickExecutableFile(`${pc.path}/drive_c`)
    if (picked) {
      await onRunExecutable(pc, picked)
    }
  }

  const handleShowInFinder = async (targetPath: string) => {
    const result = await window.gmac?.showInFinder(targetPath)
    if (!result?.opened) {
      showTransientNotice(`Folder not available on disk: ${targetPath}`)
    }
  }

  const handleResetPcConfig = async () => {
    const fresh = buildDefaultPcConfig(pc)
    setConfig(fresh)
    setConfigError(null)
    try {
      window.localStorage.removeItem(`gmac.pcConfig.${pc.path}`)
    } catch {
      // Ignore storage errors.
    }
    if (isManagedPc && window.gmac) {
      try {
        await window.gmac.updateBottleConfig(pc.path, fresh)
        showTransientNotice('Space configuration restored to defaults.')
      } catch (err) {
        setConfigError(err instanceof Error ? err.message : 'Unable to reset Space configuration.')
      }
      return
    }
    showTransientNotice('Space configuration restored to defaults.')
  }

  const renderGameCard = (game: HomeGameItem) => {
    const isLaunching = launchingId === game.id
    return (
      <div
        key={game.id}
        role="button"
        tabIndex={0}
        aria-label={`Open ${game.name} in Library`}
        onClick={() => onOpenGame(game.id)}
        onKeyDown={(event) => {
          if (event.key === 'Enter' || event.key === ' ') {
            event.preventDefault()
            onOpenGame(game.id)
          }
        }}
        className="app-no-drag gm-card-link group relative aspect-video overflow-hidden bg-[#141418]"
      >
        {game.artworkDataUrl ? (
          <img
            src={game.artworkDataUrl}
            alt=""
            aria-hidden="true"
            loading="lazy"
            decoding="async"
            className="gm-media-zoom pointer-events-none absolute inset-0 h-full w-full object-cover"
          />
        ) : (
          <div className="pointer-events-none absolute inset-0 flex items-center justify-center bg-gradient-to-br from-[#19191f] to-[#28191b] text-white/30">
            <GameControllerIcon className="h-9 w-9" />
          </div>
        )}

        <div className="pointer-events-none absolute inset-0 bg-gradient-to-t from-black/82 via-black/15 to-transparent" />

        {!game.artworkDataUrl && (
          <div className="pointer-events-none absolute top-3.5 left-3.5 z-10 max-w-[180px]">
            {game.logoDataUrl ? (
              <img
                src={game.logoDataUrl}
                alt={game.name}
                className="max-h-10 max-w-full object-contain object-left drop-shadow-[0_2px_8px_rgba(0,0,0,0.6)]"
              />
            ) : (
              <span className="block truncate text-[15px] leading-tight font-bold tracking-[-0.02em] text-white drop-shadow-[0_2px_6px_rgba(0,0,0,0.65)]">
                {game.name}
              </span>
            )}
          </div>
        )}

        <div className="pointer-events-none absolute right-14 bottom-3 left-3.5 z-10 min-w-0">
          {game.artworkDataUrl && (
            <div className="truncate text-[13.5px] leading-tight font-semibold text-white">
              {game.name}
            </div>
          )}
          <div className="mt-0.5 truncate text-[11.5px] font-medium text-white/75 tabular-nums">
            {formatTotalPlaytime(game.totalPlaytimeSeconds)} played
          </div>
        </div>

        <button
          type="button"
          disabled={launchingId !== null}
          aria-label={`Play ${game.name}`}
          onClick={(event) => {
            event.stopPropagation()
            onPlayGame(game)
          }}
          className="app-no-drag gm-btn-primary absolute right-3 bottom-3 z-10 h-9 w-9 rounded-full p-0 shadow-[0_6px_18px_rgba(113,49,49,0.42)]"
        >
          {isLaunching ? (
            <SpinnerIcon className="h-4 w-4" />
          ) : (
            <PlayTriangleIcon className="h-4 w-4" />
          )}
        </button>
      </div>
    )
  }

  const isSpaceRunning = liveSpace?.isRunning ?? false
  const isSpaceLaunching = liveSpace?.isLaunching ?? false
  const spaceProcCount = liveSpace?.activeProcessCount ?? 0
  const advancedCustomizedCount =
    (config.windowsVersion !== 'Windows 10' ? 1 : 0) +
    (config.enhancedSync !== 'msync' ? 1 : 0) +
    (!config.avxEnabled ? 1 : 0) +
    (!config.dxrEnabled ? 1 : 0) +
    (!config.shaderCacheEnabled ? 1 : 0) +
    (config.dxvk ? 1 : 0) +
    (config.dpi !== 96 ? 1 : 0) +
    (config.controllerCompatMode ? 1 : 0) +
    (config.dllOverrides.length > 0 ? 1 : 0)

  return (
    <div className="flex-1 overflow-y-auto bg-[var(--g-page)]">
      <div className="mx-auto w-full max-w-[1040px] px-6 pt-6 pb-14">
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="flex min-w-0 items-center gap-3.5">
            <button
              type="button"
              disabled={!isManagedPc}
              onClick={() => onRequestChangeIcon(pc)}
              aria-label={`Change icon for ${pc.name}`}
              title={isManagedPc ? 'Change icon' : pc.name}
              className={`app-no-drag flex h-12 w-12 shrink-0 items-center justify-center rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface)] text-[var(--accent-ink)] shadow-[var(--shadow-card)] ${
                isManagedPc ? 'cursor-pointer transition-colors hover:bg-[var(--g-hover)]' : ''
              }`}
            >
              <PcGlyph icon={pc.icon} className="h-5 w-5" />
            </button>

            <div className="min-w-0">
              {isRenaming ? (
                <form onSubmit={(event) => void handleRenameSubmit(event)}>
                  <input
                    ref={renameInputRef}
                    type="text"
                    value={renameDraft}
                    onChange={(event) => setRenameDraft(event.target.value)}
                    onBlur={() => void handleRenameSubmit({ preventDefault() {} } as FormEvent)}
                    onKeyDown={(event) => {
                      if (event.key === 'Escape') {
                        setIsRenaming(false)
                        setRenameDraft(pc.name)
                      }
                    }}
                    aria-label="Rename Space"
                    className="app-no-drag gm-input text-[20px] font-semibold tracking-[-0.02em]"
                  />
                </form>
              ) : (
                <div className="flex flex-wrap items-center gap-2">
                  <h1 className="gm-display truncate text-[26px] leading-tight font-semibold text-[var(--ink)]">
                    {pc.name}
                  </h1>
                  {isSpaceRunning ? (
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-[var(--ok-border)] bg-[var(--ok-soft)] px-2.5 py-0.5 text-[11.5px] font-semibold text-[var(--ok)] tabular-nums">
                      <span className="gm-live-dot h-2 w-2 rounded-full bg-[var(--ok)]" />
                      Running · {spaceProcCount} {spaceProcCount === 1 ? 'proc' : 'procs'}
                    </span>
                  ) : isSpaceLaunching ? (
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-[var(--warn-border)] bg-[var(--warn-soft)] px-2.5 py-0.5 text-[11.5px] font-medium text-[var(--warn)]">
                      Launching...
                    </span>
                  ) : null}
                  {isManagedPc && (
                    <button
                      type="button"
                      aria-label={`Rename ${pc.name}`}
                      onClick={() => setIsRenaming(true)}
                      className="app-no-drag inline-flex h-6 w-6 cursor-pointer items-center justify-center rounded-md text-[var(--muted)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]"
                    >
                      <PencilIcon className="h-3.5 w-3.5" />
                    </button>
                  )}
                </div>
              )}

              <div className="mt-1 flex flex-wrap items-center gap-2 text-[12px] text-[var(--muted)]">
                <span>{config.windowsVersion}</span>
                <span>&middot;</span>
                <span>{formatBackendLabel(config.graphicsBackend)}</span>
                <span>&middot;</span>
                <span className="tabular-nums">
                  {pcGames.length} {pcGames.length === 1 ? 'game' : 'games'}
                </span>
                <span>&middot;</span>
                <span className="tabular-nums">{formatTotalPlaytime(totalPlaytimeSeconds)} played</span>
                {liveSpace && liveSpace.activeProcesses.length > 0 && (
                  <span className="truncate font-mono text-[11px] text-[var(--ink-2)]">
                    · {liveSpace.activeProcesses.join(', ')}
                  </span>
                )}
              </div>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {isSpaceRunning && onStopSpace && (
              <button
                type="button"
                onClick={() => void onStopSpace(pc.path)}
                className="app-no-drag gm-btn-danger rounded-full px-3.5 py-1.5 text-[12.5px]"
              >
                Stop Space
              </button>
            )}
            <button
              type="button"
              disabled={!pc.isAvailable || launchingId !== null}
              onClick={() => void handleRunProgramClick()}
              className="app-no-drag gm-btn-primary rounded-full px-4 py-1.5 text-[12.5px]"
            >
              {launchingId === `run:${pc.path}` ? (
                <SpinnerIcon className="h-3.5 w-3.5" />
              ) : (
                <PlayTriangleIcon className="h-3 w-3" />
              )}
              <span>{launchingId === `run:${pc.path}` ? 'Running...' : 'Run .exe...'}</span>
            </button>
            <button
              type="button"
              onClick={() => void handleShowInFinder(pc.path)}
              className="app-no-drag gm-btn-secondary rounded-full px-3.5 py-1.5 text-[12.5px]"
            >
              <FolderOpenIcon className="h-3.5 w-3.5" />
              <span>Open Folder</span>
            </button>

            <div ref={moreMenuRef} className="relative">
              <button
                type="button"
                aria-label="More Space actions"
                aria-haspopup="menu"
                aria-expanded={isMoreMenuOpen}
                onClick={() => setIsMoreMenuOpen((open) => !open)}
                className="app-no-drag gm-btn-secondary h-8 w-8 rounded-full p-0"
              >
                <svg viewBox="0 0 16 16" className="h-4 w-4" fill="currentColor" aria-hidden="true">
                  <circle cx="3.5" cy="8" r="1.25" />
                  <circle cx="8" cy="8" r="1.25" />
                  <circle cx="12.5" cy="8" r="1.25" />
                </svg>
              </button>

              {isMoreMenuOpen && (
                <div
                  role="menu"
                  aria-label="More Space actions"
                  className="app-no-drag animate-context-in absolute right-0 z-40 mt-1.5 w-52 origin-top-right rounded-[var(--r-lg)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-1 shadow-[0_14px_36px_rgba(0,0,0,0.22)]"
                >
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setIsMoreMenuOpen(false)
                      void handleShowInFinder(`${pc.path}/drive_c`)
                    }}
                    className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink)] transition-colors hover:bg-[var(--g-hover)]"
                  >
                    <FolderOpenIcon className="h-3.5 w-3.5 text-[var(--muted)]" />
                    <span>Open C: Drive</span>
                  </button>
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setIsMoreMenuOpen(false)
                      void handleCopyPath()
                    }}
                    className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink)] transition-colors hover:bg-[var(--g-hover)]"
                  >
                    <span className="inline-block w-3.5 text-center font-mono text-[11px] text-[var(--muted)]">
                      #
                    </span>
                    <span>{copiedPath ? 'Path Copied' : 'Copy Container Path'}</span>
                  </button>
                  {isManagedPc && (
                    <>
                      <button
                        type="button"
                        role="menuitem"
                        onClick={() => {
                          setIsMoreMenuOpen(false)
                          onRequestChangeIcon(pc)
                        }}
                        className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink)] transition-colors hover:bg-[var(--g-hover)]"
                      >
                        <PencilIcon className="h-3.5 w-3.5 text-[var(--muted)]" />
                        <span>Change Icon...</span>
                      </button>
                      <button
                        type="button"
                        role="menuitem"
                        onClick={() => {
                          setIsMoreMenuOpen(false)
                          void handleResetPcConfig()
                        }}
                        className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink)] transition-colors hover:bg-[var(--g-hover)]"
                      >
                        <span className="inline-block w-3.5 text-center text-[12px] text-[var(--muted)]">
                          ↺
                        </span>
                        <span>Reset Configuration</span>
                      </button>
                      <div className="my-1 h-px bg-[var(--line)]" role="separator" />
                      <button
                        type="button"
                        role="menuitem"
                        onClick={() => {
                          setIsMoreMenuOpen(false)
                          onRequestDeletePc(pc)
                        }}
                        className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[12.5px] text-[var(--danger)] transition-colors hover:bg-[var(--danger-soft)]"
                      >
                        <TrashIcon className="h-3.5 w-3.5" />
                        <span>Delete Space...</span>
                      </button>
                    </>
                  )}
                </div>
              )}
            </div>
          </div>
        </div>

        {!pc.isAvailable && (
          <div
            role="status"
            className="mt-4 rounded-[var(--r-md)] border border-[var(--warn-border)] bg-[var(--warn-soft)] px-4 py-2 text-[12.5px] text-[var(--warn)]"
          >
            This Space is currently unavailable on disk. Reconnect its drive or remove it from the sidebar.
          </div>
        )}

        {actionNotice && (
          <div
            role="status"
            className="gm-pill-enter gm-card-alt mt-4 px-4 py-2 text-[12.5px] text-[var(--ink-2)]"
          >
            {actionNotice}
          </div>
        )}

        {(errorMessage || configError) && (
          <div
            role="alert"
            className="mt-4 rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2 text-[12.5px] text-[var(--danger)]"
          >
            {configError ?? errorMessage}
          </div>
        )}

        <TabBar
          ariaLabel="Space sections"
          className="mt-6"
          tabs={
            [
              { id: 'overview', label: 'Overview' },
              { id: 'games', label: 'Games', badge: pcGames.length },
              { id: 'configuration', label: 'Settings' }
            ] as const
          }
          secondaryTabs={
            [
              { id: 'pins', label: 'Pins' },
              {
                id: 'processes',
                label: 'Processes',
                badge: spaceProcCount > 0 ? spaceProcCount : undefined
              },
              { id: 'winetricks', label: 'Winetricks' }
            ] as const
          }
          activeTab={activeTab}
          onSelect={setActiveTab}
        />

        <div key={activeTab} className="gm-tab-enter">
        {activeTab === 'overview' && (
          <div className="mt-6 space-y-7">
            <section aria-label="Installed games in this Space">
              <div className="mb-3.5 flex items-center justify-between">
                <h2 className="gm-display text-[17px] font-semibold text-[var(--ink)]">
                  Installed games
                </h2>
                {pcGames.length > 0 && (
                  <button
                    type="button"
                    onClick={() => setActiveTab('games')}
                    className="app-no-drag cursor-pointer text-[12.5px] font-medium text-[var(--accent-ink)] hover:underline"
                  >
                    See all ({pcGames.length})
                  </button>
                )}
              </div>

              {pcGames.length > 0 ? (
                <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
                  {pcGames.map(renderGameCard)}
                </div>
              ) : (
                <div className="gm-card px-6 py-7 text-center text-[13px] text-[var(--muted)]">
                  No games detected inside {pc.name} yet. Open a storefront launcher to install titles.
                </div>
              )}
            </section>

            {pcLaunchers.length > 0 && (
              <section aria-label="Installed launchers in this Space">
                <h2 className="gm-display mb-3.5 text-[17px] font-semibold text-[var(--ink)]">
                  Launchers
                </h2>
                <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  {pcLaunchers.map((launcher) => {
                    const isBusy = launchingId === `launcher:${launcher.id}`
                    return (
                      <button
                        key={launcher.id}
                        type="button"
                        disabled={launchingId !== null}
                        onClick={() => onOpenLauncher(launcher)}
                        className="app-no-drag gm-card-link group flex items-center gap-3 p-3.5 text-left disabled:cursor-not-allowed disabled:opacity-60"
                      >
                        {isBusy ? (
                          <SpinnerIcon className="h-6 w-6 shrink-0 text-[var(--accent-ink)]" />
                        ) : (
                          <LauncherBrandImage
                            id={launcher.id}
                            className="h-7 w-7 shrink-0 object-contain"
                          />
                        )}
                        <div className="min-w-0">
                          <div className="truncate text-[13px] font-semibold text-[var(--ink)] group-hover:text-[var(--accent-ink)]">
                            {launcher.name}
                          </div>
                          <div className="text-[11.5px] text-[var(--muted)]">
                            {isBusy
                              ? launcher.id === 'steam'
                                ? 'Starting...'
                                : 'Opening...'
                              : launcher.id === 'steam' && steamRunning
                                ? 'Show'
                                : 'Open'}
                          </div>
                        </div>
                      </button>
                    )
                  })}
                </div>
              </section>
            )}
          </div>
        )}

        {activeTab === 'configuration' && (
          <div className="mt-6 max-w-[760px] space-y-5">
            <div className="flex items-center justify-between gap-3">
              <div>
                <h2 className="text-[15px] font-semibold text-[var(--ink)]">
                  Space settings
                </h2>
                <p className="mt-0.5 text-[12.5px] text-[var(--muted)]">
                  Defaults applied to games and apps inside {pc.name}.
                </p>
              </div>
              {savedNoticeVisible && (
                <span className="gm-pill-enter rounded-full bg-[var(--ok-soft)] px-2.5 py-1 text-[11.5px] font-medium text-[var(--ok)]">
                  Saved
                </span>
              )}
            </div>

            <div className="gm-card p-5">
              <h3 className="gm-label">Graphics &amp; Display</h3>
              <div className="mt-3.5 space-y-3.5">
                <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                  <div>
                    <label
                      htmlFor="pc-graphics-backend"
                      className="text-[13.5px] font-medium text-[var(--ink)]"
                    >
                      Default Graphics Backend
                    </label>
                    <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                      DirectX translation layer applied unless overridden per game.
                    </div>
                  </div>
                  <select
                    id="pc-graphics-backend"
                    value={config.graphicsBackend}
                    onChange={(event) =>
                      void updateConfig({
                        graphicsBackend: event.target.value as PcConfigState['graphicsBackend']
                      })
                    }
                    className="app-no-drag gm-select"
                  >
                    <option value="recommended">Recommended</option>
                    <option value="d3dMetal">D3DMetal</option>
                    <option value="dxmt">DXMT</option>
                    <option value="dxvk">DXVK</option>
                    <option value="wined3d">WineD3D</option>
                  </select>
                </div>

                <div className="divide-y divide-[var(--line)] border-t border-[var(--line)] pt-3">
                  <SettingSwitchRow
                    label="Metal Performance HUD"
                    description="Show live GPU frame-time metrics across apps in this Space."
                    checked={config.metalHud}
                    onToggle={() => void updateConfig({ metalHud: !config.metalHud })}
                  />
                  <SettingSwitchRow
                    label="Retina Mode"
                    description="Render Windows apps at native high-DPI macOS scaling."
                    checked={config.retinaMode}
                    onToggle={() => void updateConfig({ retinaMode: !config.retinaMode })}
                  />
                  <div className="pt-3">
                    <SettingSwitchRow
                      label="Virtual Desktop"
                      description="Contain fullscreen games inside a resizable macOS window."
                      checked={config.virtualDesktop}
                      onToggle={() => void updateConfig({ virtualDesktop: !config.virtualDesktop })}
                    />
                    {config.virtualDesktop && (
                      <div className="gm-pill-enter mt-2.5 flex items-center justify-between gap-4 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3 py-2">
                        <span className="text-[12.5px] font-medium text-[var(--ink-2)]">
                          Desktop Resolution
                        </span>
                        <select
                          aria-label="Virtual desktop resolution"
                          value={config.virtualDesktopResolution}
                          onChange={(event) =>
                            void updateConfig({
                              virtualDesktopResolution: event.target
                                .value as PcConfigState['virtualDesktopResolution']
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
                </div>
              </div>
            </div>

            <AudioConfigCard
              bottlePath={pc.path}
              isManagedPc={isManagedPc}
              config={config}
              onUpdate={(patch) => void updateConfig(patch)}
              onExternalConfigUpdate={(next) => {
                setConfig(next)
                try {
                  window.localStorage.setItem(`gmac.pcConfig.${pc.path}`, JSON.stringify(next))
                } catch {
                  // Ignore storage errors cleanly.
                }
              }}
            />

            <DisclosureSection
              title="Advanced Wine and container settings"
              description="Windows version, sync backend, DXVK, DPI scaling, DLL overrides, and container path."
              badge={
                advancedCustomizedCount > 0 ? `${advancedCustomizedCount} customized` : undefined
              }
            >
              <div className="space-y-6">
                <div>
                  <h4 className="gm-label">Windows &amp; Sync</h4>
                  <div className="mt-3 space-y-3.5">
                    <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                      <div>
                        <label
                          htmlFor="pc-windows-version"
                          className="text-[13.5px] font-medium text-[var(--ink)]"
                        >
                          Windows Version
                        </label>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Target Windows compatibility profile reported to installers.
                        </div>
                      </div>
                      <select
                        id="pc-windows-version"
                        value={config.windowsVersion}
                        onChange={(event) =>
                          void updateConfig({
                            windowsVersion: event.target.value as PcConfigState['windowsVersion']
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

                    <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                      <div>
                        <div className="text-[13.5px] font-medium text-[var(--ink)]">
                          Enhanced Sync
                        </div>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Synchronization backend for multi-threaded games.
                        </div>
                      </div>
                      <div className="gm-segmented">
                        {(
                          [
                            { id: 'msync', label: 'MSync' },
                            { id: 'esync', label: 'ESync' },
                            { id: 'off', label: 'Off' }
                          ] as const
                        ).map((mode) => (
                          <button
                            key={mode.id}
                            type="button"
                            aria-pressed={config.enhancedSync === mode.id}
                            onClick={() => void updateConfig({ enhancedSync: mode.id })}
                            data-active={config.enhancedSync === mode.id}
                            className="app-no-drag gm-segmented-btn"
                          >
                            {mode.label}
                          </button>
                        ))}
                      </div>
                    </div>

                    <div className="divide-y divide-[var(--line)] border-t border-[var(--line)] pt-3">
                      <SettingSwitchRow
                        label="AVX Instruction Support"
                        description="Expose AVX extensions through Rosetta 2 for newer titles."
                        checked={config.avxEnabled}
                        onToggle={() => void updateConfig({ avxEnabled: !config.avxEnabled })}
                      />
                      <SettingSwitchRow
                        label="DXR Ray Tracing"
                        description="Enable hardware ray tracing translation on Apple Silicon GPUs."
                        checked={config.dxrEnabled}
                        onToggle={() => void updateConfig({ dxrEnabled: !config.dxrEnabled })}
                      />
                      <SettingSwitchRow
                        label="Shader Cache"
                        description="Store compiled shaders inside this container to shorten load times."
                        checked={config.shaderCacheEnabled}
                        onToggle={() =>
                          void updateConfig({ shaderCacheEnabled: !config.shaderCacheEnabled })
                        }
                      />
                      <SettingSwitchRow
                        label="Enable DXVK Translation"
                        description="Route Direct3D 10/11 calls through DXVK + MoltenVK instead of DXMT."
                        checked={config.dxvk}
                        onToggle={() => void updateConfig({ dxvk: !config.dxvk })}
                      />
                      {config.dxvk && (
                        <div className="gm-pill-enter space-y-3 py-3">
                          <SettingSwitchRow
                            label="DXVK Async Shaders"
                            description="Compile shaders asynchronously to minimize in-game stutter."
                            checked={config.dxvkAsync}
                            onToggle={() => void updateConfig({ dxvkAsync: !config.dxvkAsync })}
                          />
                          <div className="flex items-center justify-between gap-4 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3 py-2">
                            <span className="text-[12.5px] font-medium text-[var(--ink-2)]">
                              DXVK HUD
                            </span>
                            <select
                              aria-label="DXVK HUD overlay"
                              value={config.dxvkHud}
                              onChange={(event) =>
                                void updateConfig({
                                  dxvkHud: event.target.value as PcConfigState['dxvkHud']
                                })
                              }
                              className="app-no-drag gm-select py-1 text-[12px]"
                            >
                              <option value="off">Off</option>
                              <option value="fps">FPS Only</option>
                              <option value="partial">Partial</option>
                              <option value="full">Full Diagnostics</option>
                            </select>
                          </div>
                        </div>
                      )}

                      <div className="flex flex-wrap items-center justify-between gap-4 py-3">
                        <div>
                          <label
                            htmlFor="pc-dpi-input"
                            className="text-[13.5px] font-medium text-[var(--ink)]"
                          >
                            Windows DPI Scaling
                          </label>
                          <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                            Adjust LogPixels scaling for small fonts or ultra-high-res screens (96 standard).
                          </div>
                        </div>
                        <div className="flex items-center gap-3">
                          <input
                            type="range"
                            min={72}
                            max={384}
                            step={24}
                            aria-label="Windows DPI slider"
                            value={config.dpi}
                            onChange={(event) => scheduleDpiUpdate(Number(event.target.value))}
                            onMouseUp={flushPendingDpi}
                            onTouchEnd={flushPendingDpi}
                            onBlur={flushPendingDpi}
                            className="app-no-drag w-28 accent-[var(--accent)]"
                          />
                          <input
                            id="pc-dpi-input"
                            type="number"
                            min={72}
                            max={480}
                            value={config.dpi}
                            onChange={(event) => {
                              const val = Number(event.target.value)
                              if (Number.isFinite(val) && val >= 72 && val <= 480) {
                                scheduleDpiUpdate(val)
                              }
                            }}
                            onBlur={flushPendingDpi}
                            className="app-no-drag gm-input w-16 px-2 py-1 text-center text-[12.5px] font-medium tabular-nums"
                          />
                        </div>
                      </div>

                      <SettingSwitchRow
                        label="Controller Compatibility Mode"
                        description="Prefer fallback XInput mapping for older Windows games."
                        checked={config.controllerCompatMode}
                        onToggle={() =>
                          void updateConfig({ controllerCompatMode: !config.controllerCompatMode })
                        }
                      />
                    </div>
                  </div>
                </div>

                <div className="border-t border-[var(--line)] pt-5">
                  <DllOverridesEditor
                    entries={config.dllOverrides}
                    onChange={(dllOverrides) => void updateConfig({ dllOverrides })}
                  />
                </div>

                <div className="border-t border-[var(--line)] pt-5">
                  <h4 className="gm-label">Container Location</h4>
                  <div className="mt-2.5 flex flex-wrap items-center justify-between gap-2 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3 py-2">
                    <span className="min-w-0 flex-1 truncate font-mono text-[12px] text-[var(--ink-2)]">
                      {pc.path}
                    </span>
                    <div className="flex shrink-0 items-center gap-1.5">
                      <button
                        type="button"
                        onClick={() => void handleShowInFinder(pc.path)}
                        className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                      >
                        <FolderOpenIcon className="h-3.5 w-3.5" />
                        <span>Show in Finder</span>
                      </button>
                      <button
                        type="button"
                        onClick={() => void handleCopyPath()}
                        className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px]"
                      >
                        {copiedPath ? 'Copied' : 'Copy Path'}
                      </button>
                    </div>
                  </div>

                  {isManagedPc && (
                    <div className="mt-4 flex flex-wrap items-center justify-between gap-4 border-t border-[var(--line)] pt-4">
                      <div>
                        <div className="text-[13.5px] font-medium text-[var(--ink)]">
                          Reset or Delete Space
                        </div>
                        <div className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Restore Space defaults or permanently remove this container from disk.
                        </div>
                      </div>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          onClick={() => void handleResetPcConfig()}
                          className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12.5px]"
                        >
                          Reset Defaults
                        </button>
                        <button
                          type="button"
                          onClick={() => onRequestDeletePc(pc)}
                          className="app-no-drag gm-btn-danger shrink-0 px-3.5 py-1.5 text-[12.5px]"
                        >
                          Delete Space
                        </button>
                      </div>
                    </div>
                  )}
                </div>
              </div>
            </DisclosureSection>
          </div>
        )}

        {activeTab === 'processes' && (
          <ProcessesPanel bottlePath={pc.path} bottleName={pc.name} isManagedPc={isManagedPc} />
        )}

        {activeTab === 'winetricks' && (
          <WinetricksPanel bottlePath={pc.path} isManagedPc={isManagedPc} />
        )}

        {activeTab === 'pins' && (
          <PinsPanel pc={pc} isManagedPc={isManagedPc} onRunExecutable={onRunExecutable} />
        )}

        {activeTab === 'games' && (
          <div className="mt-6 space-y-4">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="text-[14px] font-semibold text-[var(--ink)]">
                {filteredPcGames.length} {filteredPcGames.length === 1 ? 'Game' : 'Games'} in{' '}
                {pc.name}
              </div>

              <label className="relative flex items-center">
                <SearchIcon className="pointer-events-none absolute left-2.5 h-3.5 w-3.5 text-[var(--muted)]" />
                <input
                  type="search"
                  value={searchQuery}
                  onChange={(event) => setSearchQuery(event.target.value)}
                  placeholder="Search this Space..."
                  aria-label="Search games in this Space"
                  className="app-no-drag gm-input w-52 pl-8"
                />
              </label>
            </div>

            {filteredPcGames.length > 0 ? (
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
                {filteredPcGames.map(renderGameCard)}
              </div>
            ) : (
              <div className="gm-card px-6 py-8 text-center text-[13px] text-[var(--muted)]">
                {pcGames.length === 0
                  ? `No games installed in ${pc.name}.`
                  : 'No matching games in this Space.'}
              </div>
            )}
          </div>
        )}
        </div>
      </div>
    </div>
  )
}
