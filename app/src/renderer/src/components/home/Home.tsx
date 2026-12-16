import {
  Suspense,
  lazy,
  useEffect,
  useMemo,
  useRef,
  useState,
  type PointerEvent as ReactPointerEvent
} from 'react'
import type {
  BottleSummary,
  HomeGameItem,
  HomeLauncherItem,
  HomeSummary,
  LauncherStatus,
  LiveStatusSummary
} from '../../../../shared/ipc'
import { THEME_CHANGED_EVENT, isEffectiveDarkTheme, setThemePreference } from '../../theme'
import {
  buildCommandPaletteItems,
  type CommandPaletteItem,
  type ToolsTabId
} from '../../utils/commandPalette'
import {
  buildLiveStatusIndex,
  findLiveSpace,
  findLiveSpaceFromIndex,
  liveStatusEquals
} from '../../utils/liveStatus'
import {
  canGoBack,
  canGoForward,
  createNavigationHistory,
  currentDestination,
  goBack,
  goForward,
  pushDestination,
  type NavigationHistoryState
} from '../../utils/navigationHistory'
import { ArrowLeftIcon } from '../icons/ArrowLeftIcon'
import { ArrowRightIcon } from '../icons/ArrowRightIcon'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import type { PcIconId } from '../icons/PcIcons'
import { SearchIcon, SidebarToggleIcon } from '../icons/SidebarIcons'
import {
  COLLAPSE_THRESHOLD,
  DEFAULT_SIDEBAR_WIDTH,
  MAX_SIDEBAR_WIDTH,
  MIN_SIDEBAR_WIDTH,
  SIDEBAR_COLLAPSE_EASING,
  SIDEBAR_EXPAND_EASING,
  Sidebar,
  type SidebarDestination
} from '../sidebar/Sidebar'
import { CommandPalette } from '../shared/CommandPalette'
import { LaunchProgressBanner, type LaunchProgressState } from '../shared/LaunchProgressBanner'
import { HomeDashboard } from './HomeDashboard'

const CreatePcModal = lazy(() =>
  import('../sidebar/PcModals').then((m) => ({ default: m.CreatePcModal }))
)
const ChangePcIconModal = lazy(() =>
  import('../sidebar/PcModals').then((m) => ({ default: m.ChangePcIconModal }))
)
const DeletePcModal = lazy(() =>
  import('../sidebar/PcModals').then((m) => ({ default: m.DeletePcModal }))
)
const LibraryGamePage = lazy(() =>
  import('../library/LibraryGamePage').then((m) => ({ default: m.LibraryGamePage }))
)
const LibraryView = lazy(() =>
  import('../library/LibraryView').then((m) => ({ default: m.LibraryView }))
)
const PcPage = lazy(() => import('../pc/PcPage').then((m) => ({ default: m.PcPage })))
const SettingsPage = lazy(() =>
  import('../settings/SettingsPage').then((m) => ({ default: m.SettingsPage }))
)
const ToolsPage = lazy(() =>
  import('../tools/ToolsPage').then((m) => ({ default: m.ToolsPage }))
)

interface HomeProps {
  onOpenOnboarding?: () => void
}

const COLLAPSED_TOGGLE_X = 90

function resolveInitialMockMode(): boolean {
  return new URLSearchParams(window.location.search).get('mock') === '1'
}

const FAVORITE_GAMES_STORAGE_KEY = 'gmac.favoriteGameIds'
const SIDEBAR_WIDTH_STORAGE_KEY = 'gmac.sidebarWidth'
const SIDEBAR_COLLAPSED_STORAGE_KEY = 'gmac.sidebarCollapsed'

function loadSidebarWidth(): number {
  try {
    const raw = window.localStorage.getItem(SIDEBAR_WIDTH_STORAGE_KEY)
    if (raw) {
      const parsed = Number(raw)
      if (Number.isFinite(parsed) && parsed >= MIN_SIDEBAR_WIDTH && parsed <= MAX_SIDEBAR_WIDTH) {
        return Math.round(parsed)
      }
    }
  } catch {
    // Ignore storage errors.
  }
  return DEFAULT_SIDEBAR_WIDTH
}

function loadSidebarCollapsed(): boolean {
  try {
    return window.localStorage.getItem(SIDEBAR_COLLAPSED_STORAGE_KEY) === '1'
  } catch {
    return false
  }
}

function loadFavoriteGameIds(): string[] {
  try {
    const raw = window.localStorage.getItem(FAVORITE_GAMES_STORAGE_KEY)
    if (!raw) {
      return []
    }
    const parsed = JSON.parse(raw)
    return Array.isArray(parsed) ? parsed.filter((item): item is string => typeof item === 'string') : []
  } catch {
    return []
  }
}

function launcherToPcIcon(id: string): PcIconId {
  switch (id) {
    case 'steam':
      return 'steam'
    case 'epicGames':
      return 'epic'
    case 'battleNet':
      return 'battleNet'
    case 'eaApp':
      return 'ea'
    case 'rockstar':
      return 'rockstar'
    case 'ubisoft':
      return 'ubisoft'
    default:
      return 'pc'
  }
}

export function Home({ onOpenOnboarding }: HomeProps) {
  const [pcs, setPcs] = useState<BottleSummary[]>([])
  const [homeSummary, setHomeSummary] = useState<HomeSummary | null>(null)
  const [liveStatus, setLiveStatus] = useState<LiveStatusSummary | null>(null)
  const [isStoppingAll, setIsStoppingAll] = useState(false)
  const [isHomeLoading, setIsHomeLoading] = useState(true)
  const [isMockMode] = useState(resolveInitialMockMode)
  const [launchingId, setLaunchingId] = useState<string | null>(null)
  const [launchProgress, setLaunchProgress] = useState<LaunchProgressState | null>(null)
  const [isStoppingLaunch, setIsStoppingLaunch] = useState(false)
  const [steamStatus, setSteamStatus] = useState<LauncherStatus>({
    steamRunning: false,
    steamUiReady: false,
    steamLaunching: false
  })
  const [homeError, setHomeError] = useState<string | null>(null)
  const [favoriteGameIds, setFavoriteGameIds] = useState<string[]>(loadFavoriteGameIds)
  const [navHistory, setNavHistory] = useState<NavigationHistoryState>(() =>
    createNavigationHistory({ kind: 'home' })
  )
  const activeDestination = currentDestination(navHistory)
  const [sidebarWidth, setSidebarWidth] = useState(loadSidebarWidth)
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(loadSidebarCollapsed)
  const [isResizing, setIsResizing] = useState(false)
  const [isCommandPaletteOpen, setIsCommandPaletteOpen] = useState(false)
  const [isRefreshing, setIsRefreshing] = useState(false)
  const [isDarkTheme, setIsDarkTheme] = useState(() => isEffectiveDarkTheme())
  const [toolsTabRequest, setToolsTabRequest] = useState<{ tab: ToolsTabId; seq: number } | null>(
    null
  )
  const [isCreateModalOpen, setIsCreateModalOpen] = useState(false)
  const [createModalDefaults, setCreateModalDefaults] = useState<{
    name: string
    icon: PcIconId
  }>({ name: '', icon: 'pc' })
  const [iconModalPc, setIconModalPc] = useState<BottleSummary | null>(null)
  const [deleteModalPc, setDeleteModalPc] = useState<BottleSummary | null>(null)
  const dragStartWidthRef = useRef(sidebarWidth)
  const toolsTabSeqRef = useRef(0)
  const mockActionTimerRef = useRef<number | null>(null)
  const steamPollTimerRef = useRef<number | null>(null)
  const completionClearTimerRef = useRef<number | null>(null)
  const lastSteamRefreshRef = useRef(0)
  const lastSummaryRefreshRef = useRef(0)
  const liveStatusInFlightRef = useRef(false)
  const isWindowActiveRef = useRef(!document.hidden && document.hasFocus())
  const steamBottlePathRef = useRef<string | null>(null)
  const isMountedRef = useRef(true)

  const refreshLiveStatus = async () => {
    if (isMockMode || !window.gmac || liveStatusInFlightRef.current) {
      return
    }
    liveStatusInFlightRef.current = true
    try {
      const next = await window.gmac.getLiveStatus()
      if (isMountedRef.current) {
        setLiveStatus((prev) => (liveStatusEquals(prev, next) ? prev : next))
      }
    } catch {
      // Ignore transient live status errors.
    } finally {
      liveStatusInFlightRef.current = false
    }
  }

  const refreshHomeSummary = async () => {
    if (!window.gmac) {
      setIsHomeLoading(false)
      return
    }
    lastSummaryRefreshRef.current = Date.now()
    try {
      const [summary, loadedPcs] = await Promise.all([
        window.gmac.getHomeSummary(),
        window.gmac.listBottles().catch(() => null)
      ])
      if (!isMountedRef.current) {
        return
      }
      setHomeSummary(summary)
      if (loadedPcs) {
        setPcs(loadedPcs)
      }
    } catch {
      // Keep last known summary.
    } finally {
      if (isMountedRef.current) {
        setIsHomeLoading(false)
      }
    }
  }

  const stopSteamPolling = () => {
    if (steamPollTimerRef.current !== null) {
      window.clearInterval(steamPollTimerRef.current)
      steamPollTimerRef.current = null
    }
  }

  const clearLaunchCompletionTimer = () => {
    if (completionClearTimerRef.current !== null) {
      window.clearTimeout(completionClearTimerRef.current)
      completionClearTimerRef.current = null
    }
  }

  const markLaunchCompleted = (id: string, name: string) => {
    stopSteamPolling()
    clearLaunchCompletionTimer()
    setLaunchingId((current) => (current === id ? null : current))
    void refreshLiveStatus()
    setLaunchProgress((current) => {
      if (!current || current.id !== id) {
        return current
      }
      return {
        ...current,
        stage: 'completed',
        detail: `${name} is open and ready.`,
        progressPct: 100,
        completed: true
      }
    })
    completionClearTimerRef.current = window.setTimeout(() => {
      if (isMountedRef.current) {
        setLaunchProgress((current) => (current?.id === id && current.completed ? null : current))
      }
    }, 3500)
  }

  const stageLabelAndProgress = (
    stage: string,
    kind: LaunchProgressState['kind'],
    name: string,
    fallbackMessage?: string
  ): { detail: string; progressPct: number } => {
    switch (stage) {
      case 'preparing':
        return {
          detail: fallbackMessage || 'Preparing Windows prefix and graphics settings...',
          progressPct: 24
        }
      case 'cleaning_launcher':
        return {
          detail: fallbackMessage || 'Waiting for previous launcher session to close...',
          progressPct: 36
        }
      case 'retrying_steam':
        return {
          detail: fallbackMessage || 'Retrying Steam startup after clean reset...',
          progressPct: 48
        }
      case 'starting_wine':
        return {
          detail: fallbackMessage || `Booting Wine engine for ${name}...`,
          progressPct: 45
        }
      case 'starting_steam':
        return {
          detail: fallbackMessage || 'Launching Steam client (initializing interface)...',
          progressPct: 58
        }
      case 'waiting_steam_ready':
        return {
          detail: fallbackMessage || 'Waiting for Steam to finish signing in...',
          progressPct: 64
        }
      case 'launching_game':
        return {
          detail: fallbackMessage || `Handing ${name} launch to Steam...`,
          progressPct: 68
        }
      case 'starting_app':
        return {
          detail: fallbackMessage || `Starting ${name}...`,
          progressPct: 64
        }
      default:
        return {
          detail:
            kind === 'steam'
              ? 'Loading Steam interface...'
              : `Waiting for ${name} to open its window...`,
          progressPct: 80
        }
    }
  }

  const beginLaunchProgress = (config: {
    id: string
    name: string
    kind: LaunchProgressState['kind']
    bottlePath: string
    programName?: string | null
  }) => {
    clearLaunchCompletionTimer()
    setIsStoppingLaunch(false)
    setLaunchProgress({
      id: config.id,
      name: config.name,
      kind: config.kind,
      bottlePath: config.bottlePath,
      programName: config.programName ?? null,
      stage: 'preparing',
      detail: 'Preparing Windows prefix and graphics settings...',
      progressPct: 18,
      startedAt: Date.now()
    })
  }

  const startLaunchStatusPolling = (config: {
    id: string
    name: string
    kind: LaunchProgressState['kind']
    bottlePath: string
    programName?: string | null
    steamAppId?: number | null
  }) => {
    stopSteamPolling()
    const startedAt = Date.now()
    steamPollTimerRef.current = window.setInterval(() => {
      if (!window.gmac || !isMountedRef.current) {
        stopSteamPolling()
        return
      }
      if (Date.now() - startedAt >= 240_000) {
        stopSteamPolling()
        setLaunchingId((current) => (current === config.id ? null : current))
        setLaunchProgress((current) => (current?.id === config.id ? null : current))
        return
      }
      if (document.hidden || !isWindowActiveRef.current) {
        return
      }
      void window.gmac
        .getLauncherStatus(config.bottlePath, config.programName, config.steamAppId)
        .then((status) => {
          if (!isMountedRef.current) {
            return
          }
          lastSteamRefreshRef.current = Date.now()
          setSteamStatus(status)
          const elapsed = Date.now() - startedAt

          if (config.kind === 'steam') {
            if (status.steamUiReady) {
              markLaunchCompleted(config.id, config.name)
              return
            }
            if (status.steamRunning) {
              setLaunchProgress((current) =>
                current?.id === config.id && !current.completed
                  ? {
                      ...current,
                      stage: 'waiting_steam_ui',
                      detail: 'Steam process started; loading store and library interface...',
                      progressPct: Math.min(92, 65 + Math.floor(elapsed / 1200))
                    }
                  : current
              )
            }
            if (!status.steamRunning && !status.steamLaunching && elapsed >= 6_000) {
              stopSteamPolling()
              setLaunchingId((current) => (current === config.id ? null : current))
              setLaunchProgress((current) => (current?.id === config.id ? null : current))
              return
            }
          } else {
            if (status.programRunning) {
              markLaunchCompleted(config.id, config.name)
              return
            }
            if (config.kind === 'game' && status.chainedLauncherRunning) {
              setLaunchProgress((current) =>
                current?.id === config.id && !current.completed
                  ? {
                      ...current,
                      stage: 'preparing_companion_launcher',
                      detail: `Preparing ${config.name} via companion launcher...`,
                      progressPct: Math.min(90, 72 + Math.floor(elapsed / 2500))
                    }
                  : current
              )
            } else if (config.kind === 'game' && status.steamRunning && !status.steamUiReady) {
              setLaunchProgress((current) =>
                current?.id === config.id && !current.completed
                  ? {
                      ...current,
                      stage: 'starting_steam',
                      detail: `Starting Steam client before launching ${config.name}...`,
                      progressPct: Math.min(82, 48 + Math.floor(elapsed / 1500))
                    }
                  : current
              )
            } else if (status.wineserverRunning) {
              setLaunchProgress((current) =>
                current?.id === config.id && !current.completed
                  ? {
                      ...current,
                      stage: 'waiting_app',
                      detail: `Wine engine active; waiting for ${config.name} window...`,
                      progressPct: Math.min(92, 64 + Math.floor(elapsed / 2000))
                    }
                  : current
              )
            }
          }

          if (elapsed >= 240_000) {
            stopSteamPolling()
            setLaunchingId((current) => (current === config.id ? null : current))
            setLaunchProgress((current) => (current?.id === config.id ? null : current))
          }
        })
        .catch(() => {
          if (!isMountedRef.current) {
            return
          }
          if (Date.now() - startedAt >= 240_000) {
            stopSteamPolling()
            setLaunchingId((current) => (current === config.id ? null : current))
            setLaunchProgress((current) => (current?.id === config.id ? null : current))
          }
        })
    }, 1000)
  }

  const refreshSteamStatus = async (bottlePath: string | null, force = false) => {
    if (isMockMode || !window.gmac) {
      return
    }
    const now = Date.now()
    if (!force && now - lastSteamRefreshRef.current < 2000) {
      return
    }
    lastSteamRefreshRef.current = now
    try {
      const status = await window.gmac.getLauncherStatus(bottlePath)
      if (!isMountedRef.current) {
        return
      }
      setSteamStatus(status)
    } catch {
      // Ignore transient status polling failures.
    }
  }

  useEffect(() => {
    isMountedRef.current = true
    let cancelled = false

    const unsubscribeProgress = window.gmac?.onBridgeProgress?.((event) => {
      if (event.requestMethod !== 'home.launch' || event.data.component !== 'launch') {
        return
      }
      const stage = typeof event.data.stage === 'string' ? event.data.stage : ''
      const message = typeof event.data.message === 'string' ? event.data.message : undefined
      if (!stage) {
        return
      }
      setLaunchProgress((current) => {
        if (!current || current.completed) {
          return current
        }
        const mapped = stageLabelAndProgress(stage, current.kind, current.name, message)
        return {
          ...current,
          stage,
          detail: mapped.detail,
          progressPct: Math.max(current.progressPct, mapped.progressPct)
        }
      })
    })

    Promise.all([
      window.gmac?.listBottles().catch(() => [] as BottleSummary[]) ?? Promise.resolve([]),
      window.gmac?.getHomeSummary().catch(() => null) ?? Promise.resolve(null)
    ]).then(([loadedPcs, summary]) => {
      if (cancelled) {
        return
      }
      lastSummaryRefreshRef.current = Date.now()
      setPcs(loadedPcs)
      setHomeSummary(summary)
      setIsHomeLoading(false)
    })

    return () => {
      cancelled = true
      isMountedRef.current = false
      unsubscribeProgress?.()
      stopSteamPolling()
      clearLaunchCompletionTimer()
      if (mockActionTimerRef.current !== null) {
        window.clearTimeout(mockActionTimerRef.current)
      }
    }
  }, [])

  useEffect(() => {
    if (!isResizing) {
      return
    }

    document.body.style.cursor = 'col-resize'
    document.body.style.userSelect = 'none'

    const handlePointerMove = (event: globalThis.PointerEvent) => {
      if (event.clientX < COLLAPSE_THRESHOLD) {
        setIsSidebarCollapsed(true)
        setSidebarWidth(Math.max(MIN_SIDEBAR_WIDTH, dragStartWidthRef.current))
        setIsResizing(false)
        return
      }
      const nextWidth = Math.min(
        MAX_SIDEBAR_WIDTH,
        Math.max(MIN_SIDEBAR_WIDTH, Math.round(event.clientX))
      )
      setSidebarWidth(nextWidth)
    }

    const handlePointerStop = () => {
      setIsResizing(false)
    }

    window.addEventListener('pointermove', handlePointerMove)
    window.addEventListener('pointerup', handlePointerStop)
    window.addEventListener('pointercancel', handlePointerStop)

    return () => {
      document.body.style.cursor = ''
      document.body.style.userSelect = ''
      window.removeEventListener('pointermove', handlePointerMove)
      window.removeEventListener('pointerup', handlePointerStop)
      window.removeEventListener('pointercancel', handlePointerStop)
    }
  }, [isResizing])

  useEffect(() => {
    try {
      window.localStorage.setItem(SIDEBAR_WIDTH_STORAGE_KEY, String(sidebarWidth))
    } catch {
      // Ignore storage errors.
    }
  }, [sidebarWidth])

  useEffect(() => {
    try {
      window.localStorage.setItem(SIDEBAR_COLLAPSED_STORAGE_KEY, isSidebarCollapsed ? '1' : '0')
    } catch {
      // Ignore storage errors.
    }
  }, [isSidebarCollapsed])

  useEffect(() => {
    const syncDark = () => setIsDarkTheme(isEffectiveDarkTheme())
    syncDark()
    const media = window.matchMedia('(prefers-color-scheme: dark)')
    window.addEventListener(THEME_CHANGED_EVENT, syncDark)
    media.addEventListener('change', syncDark)
    return () => {
      window.removeEventListener(THEME_CHANGED_EVENT, syncDark)
      media.removeEventListener('change', syncDark)
    }
  }, [])

  useEffect(() => {
    const hasBlockingModal = isCreateModalOpen || iconModalPc !== null || deleteModalPc !== null
    const handleKeyDown = (event: globalThis.KeyboardEvent) => {
      if (!event.metaKey || event.ctrlKey || event.altKey || hasBlockingModal) {
        return
      }
      if (event.key.toLowerCase() === 'k') {
        event.preventDefault()
        setIsCommandPaletteOpen((open) => !open)
        return
      }
      if (isCommandPaletteOpen) {
        return
      }
      const target = event.target as HTMLElement | null
      if (
        target &&
        (target.tagName === 'INPUT' ||
          target.tagName === 'TEXTAREA' ||
          target.tagName === 'SELECT' ||
          target.isContentEditable)
      ) {
        return
      }

      switch (event.key) {
        case ',':
          event.preventDefault()
          handleSelectDestination({ kind: 'settings' })
          break
        case '1':
          event.preventDefault()
          handleSelectDestination({ kind: 'home' })
          break
        case '2':
          event.preventDefault()
          handleSelectDestination({ kind: 'library' })
          break
        case '3':
          event.preventDefault()
          handleSelectDestination({ kind: 'tools' })
          break
        case '[':
          event.preventDefault()
          handleGoBack()
          break
        case ']':
          event.preventDefault()
          handleGoForward()
          break
        case 'r':
        case 'R':
          event.preventDefault()
          void handleManualRefresh()
          break
        case 'n':
        case 'N':
          event.preventDefault()
          openCreatePcModal()
          break
        case '\\':
          event.preventDefault()
          setIsSidebarCollapsed((collapsed) => !collapsed)
          break
      }
    }

    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [isCreateModalOpen, iconModalPc, deleteModalPc, isCommandPaletteOpen])

  const handleResizeStart = (event: ReactPointerEvent<HTMLDivElement>) => {
    event.preventDefault()
    dragStartWidthRef.current = sidebarWidth
    setIsResizing(true)
  }

  const handleSelectDestination = (next: SidebarDestination) => {
    setNavHistory((prev) => pushDestination(prev, next))
  }

  const handleGoBack = () => {
    setNavHistory((prev) => goBack(prev))
  }

  const handleGoForward = () => {
    setNavHistory((prev) => goForward(prev))
  }

  const handleManualRefresh = async () => {
    setIsRefreshing(true)
    try {
      await Promise.all([refreshHomeSummary(), refreshLiveStatus()])
    } finally {
      if (isMountedRef.current) {
        setIsRefreshing(false)
      }
    }
  }

  const handleToggleTheme = () => {
    setThemePreference(isDarkTheme ? 'light' : 'dark')
  }

  const openCreatePcModal = (defaults?: { name: string; icon: PcIconId }) => {
    setCreateModalDefaults(defaults ?? { name: '', icon: 'pc' })
    setIsCreateModalOpen(true)
  }

  const runMockTransientFeedback = (id: string) => {
    if (mockActionTimerRef.current !== null) {
      window.clearTimeout(mockActionTimerRef.current)
    }
    setLaunchingId(id)
    mockActionTimerRef.current = window.setTimeout(() => {
      setLaunchingId(null)
      mockActionTimerRef.current = null
    }, 700)
  }

  const handleCreatePc = async (name: string, icon: PcIconId) => {
    if (!window.gmac) {
      throw new Error('Gmac IPC bridge is unavailable.')
    }
    const created = await window.gmac.createBottle(name, icon)
    setPcs((prev) => [...prev, created])
    handleSelectDestination({ kind: 'pc', path: created.path })
    void refreshHomeSummary()
  }

  const handleRenamePc = async (path: string, newName: string) => {
    const previousPcs = pcs
    setPcs((prev) => prev.map((pc) => (pc.path === path ? { ...pc, name: newName } : pc)))
    try {
      const updated = await window.gmac?.renameBottle(path, newName)
      if (updated) {
        setPcs((prev) => prev.map((pc) => (pc.path === path ? updated : pc)))
      }
      void refreshHomeSummary()
    } catch {
      setPcs(previousPcs)
    }
  }

  const handleChangePcIcon = async (pc: BottleSummary, icon: PcIconId) => {
    const previousPcs = pcs
    setPcs((prev) => prev.map((entry) => (entry.path === pc.path ? { ...entry, icon } : entry)))
    try {
      await window.gmac?.setBottleIcon(pc.path, icon)
    } catch {
      setPcs(previousPcs)
    }
  }

  const handleDeletePc = async (pc: BottleSummary) => {
    if (!window.gmac) {
      throw new Error('Gmac IPC bridge is unavailable.')
    }
    await window.gmac.deleteBottle(pc.path)
    setPcs((prev) => prev.filter((entry) => entry.path !== pc.path))
    if (activeDestination.kind === 'pc' && activeDestination.path === pc.path) {
      handleSelectDestination({ kind: 'home' })
    }
    void refreshHomeSummary()
  }

  const handleReorderPcs = async (orderedPaths: string[]) => {
    const previousPcs = pcs
    const byPath = new Map(pcs.map((pc) => [pc.path, pc]))
    const reordered = orderedPaths
      .map((entryPath) => byPath.get(entryPath))
      .filter((entry): entry is BottleSummary => entry !== undefined)
    if (reordered.length === pcs.length) {
      setPcs(reordered)
    }
    try {
      await window.gmac?.reorderBottles(orderedPaths)
    } catch {
      setPcs(previousPcs)
    }
  }

  const hasActiveLaunchForBottle = (targetId: string, bottlePath: string): boolean => {
    if (launchingId === targetId) {
      return true
    }
    return launchProgress !== null && !launchProgress.completed && launchProgress.bottlePath === bottlePath
  }

  const handlePlayGame = async (game: HomeGameItem) => {
    setHomeError(null)
    if (isMockMode) {
      runMockTransientFeedback(game.id)
      return
    }
    if (!window.gmac || hasActiveLaunchForBottle(game.id, game.bottlePath)) {
      return
    }
    const exeName = game.programPath
      ? game.programPath.split(/[/\\]/).pop() ?? null
      : null
    const config = {
      id: game.id,
      name: game.name,
      kind: (game.launchKind === 'steam' ? 'game' : 'program') as LaunchProgressState['kind'],
      bottlePath: game.bottlePath,
      programName: exeName,
      steamAppId: game.steamAppId ?? null
    }
    setLaunchingId(game.id)
    beginLaunchProgress(config)
    startLaunchStatusPolling(config)
    try {
      await window.gmac.launchHomeItem({
        bottlePath: game.bottlePath,
        launchKind: game.launchKind,
        steamAppId: game.steamAppId ?? null,
        programPath: game.programPath ?? null
      })
      if (!exeName && game.launchKind !== 'steam') {
        markLaunchCompleted(config.id, config.name)
      }
    } catch (err) {
      stopSteamPolling()
      setLaunchingId(null)
      setLaunchProgress(null)
      setHomeError(err instanceof Error ? err.message : `Unable to launch ${game.name}.`)
    }
  }

  const handleOpenLauncher = async (launcher: HomeLauncherItem) => {
    setHomeError(null)
    const launcherKey = `launcher:${launcher.id}`
    if (isMockMode) {
      runMockTransientFeedback(launcherKey)
      return
    }
    if (
      !window.gmac ||
      !launcher.bottlePath ||
      !launcher.executablePath ||
      hasActiveLaunchForBottle(launcherKey, launcher.bottlePath)
    ) {
      return
    }
    setLaunchingId(launcherKey)

    if (launcher.id === 'steam') {
      const config = {
        id: launcherKey,
        name: launcher.name,
        kind: 'steam' as const,
        bottlePath: launcher.bottlePath,
        programName: 'steam.exe'
      }
      beginLaunchProgress(config)
      try {
        const result = await window.gmac.launchHomeItem({
          bottlePath: launcher.bottlePath,
          launchKind: 'program',
          programPath: launcher.executablePath
        })
        if (result.alreadyRunning) {
          setSteamStatus({ steamRunning: true, steamUiReady: true, steamLaunching: false })
          markLaunchCompleted(launcherKey, launcher.name)
        } else {
          setSteamStatus({ steamRunning: true, steamUiReady: false, steamLaunching: true })
          startLaunchStatusPolling(config)
        }
      } catch (err) {
        stopSteamPolling()
        setLaunchProgress(null)
        setHomeError(err instanceof Error ? err.message : `Unable to open ${launcher.name}.`)
        setLaunchingId(null)
      }
      return
    }

    const exeName = launcher.executablePath.split(/[/\\]/).pop() ?? null
    const config = {
      id: launcherKey,
      name: launcher.name,
      kind: 'launcher' as const,
      bottlePath: launcher.bottlePath,
      programName: exeName
    }
    beginLaunchProgress(config)
    startLaunchStatusPolling(config)
    try {
      await window.gmac.launchHomeItem({
        bottlePath: launcher.bottlePath,
        launchKind: 'program',
        programPath: launcher.executablePath
      })
    } catch (err) {
      stopSteamPolling()
      setLaunchProgress(null)
      setLaunchingId(null)
      setHomeError(err instanceof Error ? err.message : `Unable to open ${launcher.name}.`)
    }
  }

  const handleSetupLauncher = (launcher: HomeLauncherItem) => {
    openCreatePcModal({
      name: launcher.name,
      icon: launcherToPcIcon(launcher.id)
    })
  }

  const handleRunPcExecutable = async (pc: BottleSummary, programPath: string) => {
    setHomeError(null)
    if (isMockMode) {
      runMockTransientFeedback(`run:${pc.path}`)
      return
    }
    const runId = `run:${pc.path}`
    if (!window.gmac || hasActiveLaunchForBottle(runId, pc.path)) {
      return
    }
    const exeName = programPath.split(/[/\\]/).pop() ?? 'Program'
    const config = {
      id: runId,
      name: exeName,
      kind: 'program' as const,
      bottlePath: pc.path,
      programName: exeName
    }
    setLaunchingId(runId)
    beginLaunchProgress(config)
    startLaunchStatusPolling(config)
    try {
      await window.gmac.launchHomeItem({
        bottlePath: pc.path,
        launchKind: 'program',
        programPath
      })
    } catch (err) {
      stopSteamPolling()
      setLaunchProgress(null)
      setLaunchingId(null)
      setHomeError(err instanceof Error ? err.message : `Unable to run ${programPath}.`)
    }
  }

  const handleStopActiveLaunch = async () => {
    if (!launchProgress || !window.gmac) {
      return
    }
    setIsStoppingLaunch(true)
    try {
      await window.gmac.killBottle(launchProgress.bottlePath)
    } catch {
      // Ignore stop errors and clear local launch banner.
    } finally {
      stopSteamPolling()
      clearLaunchCompletionTimer()
      setIsStoppingLaunch(false)
      setLaunchingId(null)
      setLaunchProgress(null)
      void refreshSteamStatus(steamBottlePath, true)
      void refreshLiveStatus()
    }
  }

  const handleStopSpace = async (bottlePath: string) => {
    if (isMockMode || !window.gmac) {
      return
    }
    setHomeError(null)
    try {
      await window.gmac.killBottle(bottlePath)
    } catch (err) {
      setHomeError(err instanceof Error ? err.message : 'Unable to stop Space processes.')
    } finally {
      if (launchProgress?.bottlePath === bottlePath) {
        stopSteamPolling()
        clearLaunchCompletionTimer()
        setLaunchingId(null)
        setLaunchProgress(null)
      }
      await Promise.all([refreshLiveStatus(), refreshSteamStatus(steamBottlePath, true)])
    }
  }

  const handleStopAllSpaces = async () => {
    if (isMockMode || !window.gmac || !liveStatus) {
      return
    }
    const runningPaths = liveStatus.spaces.filter((s) => s.isRunning).map((s) => s.bottlePath)
    if (runningPaths.length === 0) {
      return
    }
    setIsStoppingAll(true)
    setHomeError(null)
    try {
      await Promise.all(runningPaths.map((path) => window.gmac?.killBottle(path)))
    } catch (err) {
      setHomeError(err instanceof Error ? err.message : 'Unable to stop all running Spaces.')
    } finally {
      stopSteamPolling()
      clearLaunchCompletionTimer()
      setLaunchingId(null)
      setLaunchProgress(null)
      setIsStoppingAll(false)
      await Promise.all([refreshLiveStatus(), refreshSteamStatus(steamBottlePath, true)])
    }
  }

  const handleOpenFolder = async (targetPath: string) => {
    try {
      await window.gmac?.showInFinder(targetPath)
    } catch {
      // Ignore Finder errors.
    }
  }

  const handleToggleFavorite = (gameId: string) => {
    setFavoriteGameIds((previous) => {
      const next = previous.includes(gameId)
        ? previous.filter((id) => id !== gameId)
        : [...previous, gameId]
      try {
        window.localStorage.setItem(FAVORITE_GAMES_STORAGE_KEY, JSON.stringify(next))
      } catch {
        // Ignore storage errors.
      }
      return next
    })
  }

  const handleResetFavorites = () => {
    setFavoriteGameIds([])
    try {
      window.localStorage.removeItem(FAVORITE_GAMES_STORAGE_KEY)
    } catch {
      // Ignore storage errors.
    }
  }

  const [mockHomeSummary, setMockHomeSummary] = useState<HomeSummary | null>(null)

  useEffect(() => {
    if (!isMockMode || !(import.meta.env.DEV || import.meta.env.VITE_ENABLE_MOCK_UI === '1')) {
      setMockHomeSummary(null)
      return
    }
    let cancelled = false
    void import('./mockHomeData').then((m) => {
      if (!cancelled) {
        setMockHomeSummary(m.MOCK_HOME_SUMMARY)
      }
    })
    return () => {
      cancelled = true
    }
  }, [isMockMode])

  const displayedSummary = isMockMode ? mockHomeSummary : homeSummary
  const steamBottlePath =
    displayedSummary?.launchers.find((launcher) => launcher.id === 'steam' && launcher.installed)
      ?.bottlePath ?? null
  steamBottlePathRef.current = steamBottlePath

  useEffect(() => {
    if (isMockMode || !window.gmac) {
      return
    }
    void refreshSteamStatus(steamBottlePath, true)
  }, [isMockMode, steamBottlePath])

  useEffect(() => {
    if (isMockMode || !window.gmac) {
      return
    }
    let pollTimer: number | null = null
    const stopPollTimer = () => {
      if (pollTimer !== null) {
        window.clearInterval(pollTimer)
        pollTimer = null
      }
    }
    const syncPollTimer = () => {
      if (document.hidden || !isWindowActiveRef.current) {
        stopPollTimer()
        return
      }
      if (pollTimer === null) {
        pollTimer = window.setInterval(() => {
          if (!document.hidden && isWindowActiveRef.current) {
            void refreshLiveStatus()
          } else {
            stopPollTimer()
          }
        }, 3000)
      }
    }
    if (!document.hidden && isWindowActiveRef.current) {
      void refreshLiveStatus()
    }
    syncPollTimer()
    const refreshOnReturn = () => {
      if (document.hidden || !isWindowActiveRef.current) {
        return
      }
      void refreshSteamStatus(steamBottlePathRef.current)
      void refreshLiveStatus()
      if (Date.now() - lastSummaryRefreshRef.current >= 5000) {
        void refreshHomeSummary()
      }
    }
    const handleFocus = () => {
      isWindowActiveRef.current = true
      syncPollTimer()
      refreshOnReturn()
    }
    const handleBlur = () => {
      isWindowActiveRef.current = false
      syncPollTimer()
    }
    const handleVisibilityChange = () => {
      syncPollTimer()
      if (!document.hidden && isWindowActiveRef.current) {
        refreshOnReturn()
      }
    }
    const unsubscribeActivity = window.gmac.onWindowActivity?.((active) => {
      isWindowActiveRef.current = active
      syncPollTimer()
      if (active) {
        refreshOnReturn()
      }
    })
    window.addEventListener('focus', handleFocus)
    window.addEventListener('blur', handleBlur)
    document.addEventListener('visibilitychange', handleVisibilityChange)
    return () => {
      stopPollTimer()
      unsubscribeActivity?.()
      window.removeEventListener('focus', handleFocus)
      window.removeEventListener('blur', handleBlur)
      document.removeEventListener('visibilitychange', handleVisibilityChange)
    }
  }, [isMockMode])
  const allGames = useMemo(
    () =>
      displayedSummary?.allGames && displayedSummary.allGames.length > 0
        ? displayedSummary.allGames
        : [
            ...(displayedSummary?.continuePlaying ? [displayedSummary.continuePlaying] : []),
            ...(displayedSummary?.recentlyPlayed ?? [])
          ],
    [displayedSummary]
  )
  const favoriteGames = useMemo(
    () => allGames.filter((game) => favoriteGameIds.includes(game.id)),
    [allGames, favoriteGameIds]
  )
  const activeGame =
    activeDestination.kind === 'game'
      ? allGames.find((game) => game.id === activeDestination.gameId) ?? null
      : null
  const managedPc =
    activeDestination.kind === 'pc'
      ? pcs.find((pc) => pc.path === activeDestination.path) ?? null
      : null
  const fallbackPc: BottleSummary | null =
    activeDestination.kind === 'pc' && !managedPc
      ? (() => {
          const matchingGame = allGames.find((game) => game.bottlePath === activeDestination.path)
          const matchingLauncher = (displayedSummary?.launchers ?? []).find(
            (launcher) => launcher.bottlePath === activeDestination.path
          )
          const fallbackName = matchingGame?.bottleName ?? matchingLauncher?.bottleName
          if (!fallbackName) {
            return null
          }
          return {
            name: fallbackName,
            path: activeDestination.path,
            windowsVersion: 'Windows 10',
            graphicsBackend: 'recommended',
            isAvailable: true,
            icon: 'pc'
          }
        })()
      : null
  const resolvedPc = managedPc ?? fallbackPc
  const toggleX = isSidebarCollapsed ? COLLAPSED_TOGGLE_X : sidebarWidth - 39
  const toggleTiming = isSidebarCollapsed ? SIDEBAR_COLLAPSE_EASING : SIDEBAR_EXPAND_EASING
  const liveStatusIndex = useMemo(
    () => buildLiveStatusIndex(liveStatus, allGames),
    [liveStatus, allGames]
  )
  const totalRunningSpaces = liveStatus?.totalRunningSpaces ?? 0
  const totalActiveProcesses = liveStatus?.totalActiveProcesses ?? 0
  const commandPaletteItems = useMemo(
    () =>
      isCommandPaletteOpen
        ? buildCommandPaletteItems({
            games: allGames,
            pcs,
            launchers: displayedSummary?.launchers ?? [],
            liveStatus,
            isSidebarCollapsed
          })
        : [],
    [isCommandPaletteOpen, allGames, pcs, displayedSummary?.launchers, liveStatus, isSidebarCollapsed]
  )

  const handleExecutePaletteItem = (item: CommandPaletteItem) => {
    const action = item.action
    switch (action.kind) {
      case 'navigate':
        if (action.destination.kind === 'tools' && action.toolsTab) {
          toolsTabSeqRef.current += 1
          setToolsTabRequest({ tab: action.toolsTab, seq: toolsTabSeqRef.current })
        }
        handleSelectDestination(action.destination)
        break
      case 'play-game':
        void handlePlayGame(action.game)
        break
      case 'stop-space':
        void handleStopSpace(action.bottlePath)
        break
      case 'stop-all-spaces':
        void handleStopAllSpaces()
        break
      case 'open-launcher':
        void handleOpenLauncher(action.launcher)
        break
      case 'setup-launcher':
        handleSetupLauncher(action.launcher)
        break
      case 'create-space':
        openCreatePcModal()
        break
      case 'refresh-status':
        void handleManualRefresh()
        break
      case 'toggle-sidebar':
        setIsSidebarCollapsed((collapsed) => !collapsed)
        break
      case 'set-theme':
        setThemePreference(action.preference)
        break
    }
  }

  const backEnabled = canGoBack(navHistory)
  const forwardEnabled = canGoForward(navHistory)

  return (
    <div className="relative flex h-screen w-full overflow-hidden bg-[var(--g-page)] text-[var(--ink)] select-none">
      <a href="#main-content" className="skip-to-content">
        Skip to content
      </a>

      <Sidebar
        activeDestination={activeDestination}
        pcs={pcs}
        games={allGames}
        liveStatus={liveStatus}
        liveStatusIndex={liveStatusIndex}
        width={sidebarWidth}
        isCollapsed={isSidebarCollapsed}
        isResizing={isResizing}
        onSelect={handleSelectDestination}
        onResizeStart={handleResizeStart}
        onOpenCreatePc={() => openCreatePcModal()}
        onRenamePc={handleRenamePc}
        onRequestDeletePc={setDeleteModalPc}
        onRequestChangeIcon={setIconModalPc}
        onSelectPcIcon={handleChangePcIcon}
        onReorderPcs={handleReorderPcs}
        onStopSpace={handleStopSpace}
        onStopAllSpaces={handleStopAllSpaces}
      />

      <div
        id="main-content"
        tabIndex={-1}
        className="flex min-w-0 flex-1 flex-col bg-[var(--g-page)] focus:outline-none"
      >
        <header
          className={`app-drag flex h-11 shrink-0 items-center justify-between gap-3 border-b border-[var(--line)] bg-[var(--g-page)] pr-5 ${
            isSidebarCollapsed ? 'pl-[128px]' : 'pl-5'
          }`}
        >
          <div className="flex min-w-0 items-center gap-2.5">
            <div className="app-no-drag flex shrink-0 items-center gap-0.5">
              <button
                type="button"
                disabled={!backEnabled}
                onClick={handleGoBack}
                aria-label="Go back"
                title="Back (⌘[)"
                className="inline-flex h-7 w-7 cursor-pointer items-center justify-center rounded-[var(--r-xs)] text-[var(--ink-2)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--ink)] disabled:cursor-default disabled:opacity-35 disabled:hover:bg-transparent"
              >
                <ArrowLeftIcon className="h-3.5 w-3.5" />
              </button>
              <button
                type="button"
                disabled={!forwardEnabled}
                onClick={handleGoForward}
                aria-label="Go forward"
                title="Forward (⌘])"
                className="inline-flex h-7 w-7 cursor-pointer items-center justify-center rounded-[var(--r-xs)] text-[var(--ink-2)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--ink)] disabled:cursor-default disabled:opacity-35 disabled:hover:bg-transparent"
              >
                <ArrowRightIcon className="h-3.5 w-3.5" />
              </button>
            </div>

            <nav aria-label="Breadcrumb" className="app-no-drag flex min-w-0 items-center gap-1.5 text-[13px] font-medium text-[var(--ink-2)]">
              {activeDestination.kind === 'home' && <span className="truncate text-[var(--ink)]">Overview</span>}
              {activeDestination.kind === 'library' && <span className="truncate text-[var(--ink)]">Library</span>}
              {activeDestination.kind === 'game' && (
                <>
                  <button
                    type="button"
                    onClick={() => handleSelectDestination({ kind: 'library' })}
                    className="cursor-pointer rounded-[var(--r-xs)] px-1.5 py-0.5 text-[var(--muted)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--ink)]"
                  >
                    Library
                  </button>
                  {activeGame && (
                    <>
                      <span className="text-[var(--muted)]/60">/</span>
                      <span className="truncate text-[var(--ink)]">{activeGame.name}</span>
                    </>
                  )}
                </>
              )}
              {activeDestination.kind === 'pc' && (
                <>
                  <button
                    type="button"
                    onClick={() => handleSelectDestination({ kind: 'home' })}
                    className="cursor-pointer rounded-[var(--r-xs)] px-1.5 py-0.5 text-[var(--muted)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--ink)]"
                  >
                    Spaces
                  </button>
                  {resolvedPc && (
                    <>
                      <span className="text-[var(--muted)]/60">/</span>
                      <span className="truncate text-[var(--ink)]">{resolvedPc.name}</span>
                    </>
                  )}
                </>
              )}
              {activeDestination.kind === 'tools' && <span className="truncate text-[var(--ink)]">Tools and support</span>}
              {activeDestination.kind === 'settings' && <span className="truncate text-[var(--ink)]">Settings</span>}
            </nav>
          </div>

          <div className="app-no-drag flex shrink-0 items-center gap-2">
            <button
              type="button"
              onClick={() => setIsCommandPaletteOpen(true)}
              aria-label="Open command palette"
              title="Command Palette (⌘K)"
              className="gm-btn-secondary px-2.5 py-1 text-[12px]"
            >
              <SearchIcon className="h-3.5 w-3.5 text-[var(--muted)]" />
              <span className="hidden text-[var(--muted)] sm:inline">Search</span>
              <kbd className="gm-kbd">⌘K</kbd>
            </button>

            {totalRunningSpaces > 0 ? (
              <div
                className="inline-flex items-center gap-1.5 rounded-[var(--r-sm)] border px-2.5 py-1 text-[12px] font-medium"
                style={{
                  backgroundColor: 'var(--ok-bg)',
                  borderColor: 'var(--ok-border)',
                  color: 'var(--ok)'
                }}
              >
                <span className="h-2 w-2 rounded-full" style={{ backgroundColor: 'var(--ok)' }} aria-hidden="true" />
                <span className="tabular-nums">
                  {totalRunningSpaces} running &middot; {totalActiveProcesses}{' '}
                  {totalActiveProcesses === 1 ? 'proc' : 'procs'}
                </span>
              </div>
            ) : (
              <div className="inline-flex items-center gap-1.5 rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface)] px-2.5 py-1 text-[12px] font-medium text-[var(--muted)]">
                <span className="h-1.5 w-1.5 rounded-full bg-[var(--muted)]/50" aria-hidden="true" />
                <span>Idle</span>
              </div>
            )}
            {totalRunningSpaces > 0 && (
              <button
                type="button"
                disabled={isStoppingAll}
                onClick={() => void handleStopAllSpaces()}
                className="gm-btn-danger px-2.5 py-1 text-[12px]"
              >
                {isStoppingAll ? 'Stopping...' : 'Stop all'}
              </button>
            )}
            <button
              type="button"
              disabled={isRefreshing}
              onClick={() => void handleManualRefresh()}
              aria-label="Refresh"
              title="Refresh (⌘R)"
              className="gm-btn-secondary px-2.5 py-1 text-[12px]"
            >
              {isRefreshing && <SpinnerIcon className="h-3 w-3" />}
              <span>{isRefreshing ? 'Syncing' : 'Refresh'}</span>
            </button>
            <button
              type="button"
              onClick={handleToggleTheme}
              aria-label={isDarkTheme ? 'Switch to light theme' : 'Switch to dark theme'}
              title={isDarkTheme ? 'Switch to light theme' : 'Switch to dark theme'}
              className="gm-btn-secondary h-7 w-7 p-0"
            >
              {isDarkTheme ? (
                <svg viewBox="0 0 24 24" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                  <circle cx="12" cy="12" r="4" />
                  <path d="M12 2v2" />
                  <path d="M12 20v2" />
                  <path d="m4.93 4.93 1.41 1.41" />
                  <path d="m17.66 17.66 1.41 1.41" />
                  <path d="M2 12h2" />
                  <path d="M20 12h2" />
                  <path d="m6.34 17.66-1.41 1.41" />
                  <path d="m19.07 4.93-1.41 1.41" />
                </svg>
              ) : (
                <svg viewBox="0 0 24 24" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                  <path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z" />
                </svg>
              )}
            </button>
          </div>
        </header>

        <LaunchProgressBanner
          launch={launchProgress}
          isStopping={isStoppingLaunch}
          onDismiss={() => {
            clearLaunchCompletionTimer()
            setLaunchProgress(null)
          }}
          onStop={() => void handleStopActiveLaunch()}
        />
        {activeDestination.kind === 'home' ? (
          <HomeDashboard
            summary={displayedSummary}
            pcs={pcs}
            liveStatus={liveStatus}
            liveStatusIndex={liveStatusIndex}
            favoriteGames={favoriteGames}
            isLoading={isHomeLoading}
            launchingId={launchingId}
            errorMessage={homeError}
            onPlayGame={handlePlayGame}
            onOpenGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
            onOpenLauncher={handleOpenLauncher}
            onSetupLauncher={handleSetupLauncher}
            onOpenLibrary={() => handleSelectDestination({ kind: 'library' })}
            onOpenCreatePc={() => openCreatePcModal()}
            onOpenPc={(bottlePath) => handleSelectDestination({ kind: 'pc', path: bottlePath })}
            onStopSpace={handleStopSpace}
            onOpenFolder={handleOpenFolder}
          />
        ) : (
          <Suspense fallback={null}>
            {activeDestination.kind === 'library' ? (
              <LibraryView
                games={allGames}
                pcs={pcs}
                favoriteGameIds={favoriteGameIds}
                liveStatus={liveStatus}
                liveStatusIndex={liveStatusIndex}
                launchingId={launchingId}
                errorMessage={homeError}
                onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                onPlayGame={handlePlayGame}
                onStopSpace={handleStopSpace}
                onToggleFavorite={handleToggleFavorite}
                onOpenCreatePc={() => openCreatePcModal()}
              />
            ) : activeDestination.kind === 'game' ? (
              activeGame ? (
                <LibraryGamePage
                  key={activeGame.id}
                  game={activeGame}
                  allGames={allGames}
                  isFavorite={favoriteGameIds.includes(activeGame.id)}
                  isLaunching={launchingId === activeGame.id}
                  liveSpace={
                    findLiveSpaceFromIndex(liveStatusIndex, activeGame.bottlePath) ??
                    findLiveSpace(liveStatus, activeGame.bottlePath)
                  }
                  errorMessage={homeError}
                  onToggleFavorite={() => handleToggleFavorite(activeGame.id)}
                  onPlay={handlePlayGame}
                  onStopSpace={handleStopSpace}
                  onOpenPc={(bottlePath) => handleSelectDestination({ kind: 'pc', path: bottlePath })}
                />
              ) : (
                <LibraryView
                  games={allGames}
                  pcs={pcs}
                  favoriteGameIds={favoriteGameIds}
                  liveStatus={liveStatus}
                  liveStatusIndex={liveStatusIndex}
                  launchingId={launchingId}
                  errorMessage={homeError}
                  onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                  onPlayGame={handlePlayGame}
                  onStopSpace={handleStopSpace}
                  onToggleFavorite={handleToggleFavorite}
                  onOpenCreatePc={() => openCreatePcModal()}
                />
              )
            ) : activeDestination.kind === 'pc' && resolvedPc ? (
              <PcPage
                key={resolvedPc.path}
                pc={resolvedPc}
                games={allGames}
                launchers={displayedSummary?.launchers ?? []}
                launchingId={launchingId}
                steamRunning={steamStatus.steamRunning}
                liveSpace={
                  findLiveSpaceFromIndex(liveStatusIndex, resolvedPc.path) ??
                  findLiveSpace(liveStatus, resolvedPc.path)
                }
                errorMessage={homeError}
                isManagedPc={managedPc !== null}
                onPlayGame={handlePlayGame}
                onOpenGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                onOpenLauncher={handleOpenLauncher}
                onRunExecutable={handleRunPcExecutable}
                onStopSpace={handleStopSpace}
                onRequestChangeIcon={setIconModalPc}
                onRenamePc={handleRenamePc}
                onRequestDeletePc={setDeleteModalPc}
              />
            ) : activeDestination.kind === 'tools' ? (
              <ToolsPage pcs={pcs} tabRequest={toolsTabRequest} />
            ) : activeDestination.kind === 'settings' ? (
              <SettingsPage
                onOpenOnboarding={onOpenOnboarding}
                onResetFavorites={handleResetFavorites}
              />
            ) : (
              <main className="flex flex-1 flex-col items-center justify-center px-8 pb-12 text-center">
                <h1 className="gm-display text-[22px] text-[var(--ink)]">
                  Space unavailable
                </h1>
                <p className="mt-1.5 max-w-sm text-[13px] text-[var(--muted)]">
                  This Space could not be found. It may have been moved or deleted.
                </p>
                <button
                  type="button"
                  onClick={() => handleSelectDestination({ kind: 'home' })}
                  className="app-no-drag gm-btn-primary mt-5 px-4 py-1.5 text-[12.5px]"
                >
                  Back to Home
                </button>
              </main>
            )}
          </Suspense>
        )}
      </div>

      {/* Render after Sidebar and header so app-no-drag overrides their app-drag regions in DOM order. */}
      <button
        type="button"
        onClick={() => setIsSidebarCollapsed((collapsed) => !collapsed)}
        aria-label={isSidebarCollapsed ? 'Show sidebar' : 'Hide sidebar'}
        aria-expanded={!isSidebarCollapsed}
        title={isSidebarCollapsed ? 'Show Sidebar' : 'Hide Sidebar'}
        style={{
          left: toggleX,
          transition: isResizing
            ? 'none'
            : `left ${toggleTiming}, background-color 150ms, color 150ms`
        }}
        className={`app-no-drag group fixed top-[8px] z-30 inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-[var(--r-xs)] text-[var(--muted)] transition-colors hover:text-[var(--accent-ink)] focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[var(--accent-ink)] ${
          isSidebarCollapsed
            ? 'border border-[var(--line-strong)] bg-[var(--g-surface)] hover:bg-[var(--g-surface-alt)]'
            : 'hover:bg-[var(--g-hover)]'
        }`}
      >
        <SidebarToggleIcon className="h-[18px] w-[18px]" />
      </button>

      {isCreateModalOpen && (
        <Suspense fallback={null}>
          <CreatePcModal
            isOpen={isCreateModalOpen}
            initialName={createModalDefaults.name}
            initialIcon={createModalDefaults.icon}
            onClose={() => setIsCreateModalOpen(false)}
            onCreate={handleCreatePc}
          />
        </Suspense>
      )}

      {iconModalPc !== null && (
        <Suspense fallback={null}>
          <ChangePcIconModal
            pc={iconModalPc}
            onClose={() => setIconModalPc(null)}
            onSelectIcon={handleChangePcIcon}
          />
        </Suspense>
      )}

      {deleteModalPc !== null && (
        <Suspense fallback={null}>
          <DeletePcModal
            pc={deleteModalPc}
            onClose={() => setDeleteModalPc(null)}
            onConfirmDelete={handleDeletePc}
          />
        </Suspense>
      )}

      {isCommandPaletteOpen && (
        <CommandPalette
          isOpen={isCommandPaletteOpen}
          items={commandPaletteItems}
          onClose={() => setIsCommandPaletteOpen(false)}
          onSelect={handleExecutePaletteItem}
        />
      )}
    </div>
  )
}
