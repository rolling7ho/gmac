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
import { findLiveSpace } from '../../utils/liveStatus'
import type { PcIconId } from '../icons/PcIcons'
import { SidebarToggleIcon } from '../icons/SidebarIcons'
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
  const [activeDestination, setActiveDestination] = useState<SidebarDestination>({ kind: 'home' })
  const [sidebarWidth, setSidebarWidth] = useState(DEFAULT_SIDEBAR_WIDTH)
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(false)
  const [isResizing, setIsResizing] = useState(false)
  const [isCreateModalOpen, setIsCreateModalOpen] = useState(false)
  const [createModalDefaults, setCreateModalDefaults] = useState<{
    name: string
    icon: PcIconId
  }>({ name: '', icon: 'pc' })
  const [iconModalPc, setIconModalPc] = useState<BottleSummary | null>(null)
  const [deleteModalPc, setDeleteModalPc] = useState<BottleSummary | null>(null)
  const dragStartWidthRef = useRef(DEFAULT_SIDEBAR_WIDTH)
  const mockActionTimerRef = useRef<number | null>(null)
  const steamPollTimerRef = useRef<number | null>(null)
  const completionClearTimerRef = useRef<number | null>(null)
  const lastSteamRefreshRef = useRef(0)
  const lastSummaryRefreshRef = useRef(0)
  const isMountedRef = useRef(true)

  const refreshLiveStatus = async () => {
    if (isMockMode || !window.gmac) {
      return
    }
    try {
      const next = await window.gmac.getLiveStatus()
      if (isMountedRef.current) {
        setLiveStatus(next)
      }
    } catch {
      // Ignore transient live status errors.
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
  }) => {
    stopSteamPolling()
    const startedAt = Date.now()
    steamPollTimerRef.current = window.setInterval(() => {
      if (!window.gmac || !isMountedRef.current) {
        stopSteamPolling()
        return
      }
      if (document.hidden) {
        return
      }
      void window.gmac
        .getLauncherStatus(config.bottlePath, config.programName)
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
            if (config.kind === 'game' && status.steamRunning && !status.steamUiReady) {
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
                      progressPct: Math.min(92, 64 + Math.floor(elapsed / 1200))
                    }
                  : current
              )
            }
          }

          if (elapsed >= 90_000) {
            stopSteamPolling()
            setLaunchingId((current) => (current === config.id ? null : current))
            setLaunchProgress((current) => (current?.id === config.id ? null : current))
          }
        })
        .catch(() => {
          if (!isMountedRef.current) {
            return
          }
          if (Date.now() - startedAt >= 90_000) {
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
    const hasOpenModal = isCreateModalOpen || iconModalPc !== null || deleteModalPc !== null
    const handleKeyDown = (event: globalThis.KeyboardEvent) => {
      if (!event.metaKey || event.ctrlKey || event.altKey || hasOpenModal) {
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
  }, [isCreateModalOpen, iconModalPc, deleteModalPc])

  const handleResizeStart = (event: ReactPointerEvent<HTMLDivElement>) => {
    event.preventDefault()
    dragStartWidthRef.current = sidebarWidth
    setIsResizing(true)
  }

  const handleSelectDestination = (next: SidebarDestination) => {
    setActiveDestination(next)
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
    setActiveDestination({ kind: 'pc', path: created.path })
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
    setActiveDestination((current) =>
      current.kind === 'pc' && current.path === pc.path ? { kind: 'home' } : current
    )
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

  const handlePlayGame = async (game: HomeGameItem) => {
    setHomeError(null)
    if (isMockMode) {
      runMockTransientFeedback(game.id)
      return
    }
    if (!window.gmac) {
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
      programName: exeName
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
    if (!window.gmac || !launcher.bottlePath || !launcher.executablePath) {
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
    if (!window.gmac) {
      return
    }
    const exeName = programPath.split(/[/\\]/).pop() ?? 'Program'
    const runId = `run:${pc.path}`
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

  useEffect(() => {
    if (isMockMode || !window.gmac) {
      return
    }
    void refreshSteamStatus(steamBottlePath, true)
    void refreshLiveStatus()
    const pollTimer = window.setInterval(() => {
      if (!document.hidden) {
        void refreshLiveStatus()
      }
    }, 3000)
    const refreshOnReturn = () => {
      if (document.hidden) {
        return
      }
      void refreshSteamStatus(steamBottlePath)
      void refreshLiveStatus()
      if (Date.now() - lastSummaryRefreshRef.current >= 5000) {
        void refreshHomeSummary()
      }
    }
    window.addEventListener('focus', refreshOnReturn)
    document.addEventListener('visibilitychange', refreshOnReturn)
    return () => {
      window.clearInterval(pollTimer)
      window.removeEventListener('focus', refreshOnReturn)
      document.removeEventListener('visibilitychange', refreshOnReturn)
    }
  }, [isMockMode, steamBottlePath])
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
  const totalRunningSpaces = liveStatus?.totalRunningSpaces ?? 0
  const totalActiveProcesses = liveStatus?.totalActiveProcesses ?? 0
  const currentBreadcrumb = (() => {
    switch (activeDestination.kind) {
      case 'home':
        return 'Overview'
      case 'library':
        return 'Library'
      case 'game':
        return activeGame ? `Library / ${activeGame.name}` : 'Library'
      case 'pc':
        return resolvedPc ? `Spaces / ${resolvedPc.name}` : 'Spaces'
      case 'tools':
        return 'Tools & Support'
      case 'settings':
        return 'Settings'
    }
  })()

  return (
    <div className="relative flex h-screen w-full overflow-hidden bg-white text-[#161212] select-none">
      <a href="#main-content" className="skip-to-content">
        Skip to content
      </a>
      <button
        type="button"
        onClick={() => setIsSidebarCollapsed((collapsed) => !collapsed)}
        aria-label={isSidebarCollapsed ? 'Show sidebar' : 'Hide sidebar'}
        aria-expanded={!isSidebarCollapsed}
        title={isSidebarCollapsed ? 'Show Sidebar' : 'Hide Sidebar'}
        style={{
          transform: `translate3d(${toggleX}px, 0, 0)`,
          willChange: isResizing ? 'auto' : 'transform',
          transition: isResizing
            ? 'none'
            : `transform ${toggleTiming}, background-color 150ms, color 150ms`
        }}
        className={`app-no-drag group fixed top-[6px] left-0 z-30 inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-md text-[#5e5454] transition-colors hover:text-[#713131] focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#713131]/60 ${
          isSidebarCollapsed
            ? 'border border-[#161212]/[0.1] bg-white hover:bg-[#FAF9F8]'
            : 'hover:bg-[#161212]/[0.06]'
        }`}
      >
        <SidebarToggleIcon className="h-[18px] w-[18px]" />
      </button>

      <Sidebar
        activeDestination={activeDestination}
        pcs={pcs}
        games={allGames}
        liveStatus={liveStatus}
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
        className="flex min-w-0 flex-1 flex-col bg-white focus:outline-none"
      >
        <header
          className={`app-drag flex h-10 shrink-0 items-center justify-between border-b border-[#161212]/[0.08] bg-[#FAF9F8] pr-4 ${
            isSidebarCollapsed ? 'pl-[126px]' : 'pl-5'
          }`}
        >
          <div className="min-w-0 truncate text-[12.5px] font-medium text-[#4a4242]">
            {currentBreadcrumb}
          </div>
          <div className="app-no-drag flex shrink-0 items-center gap-2">
            {totalRunningSpaces > 0 ? (
              <div className="inline-flex items-center gap-1.5 rounded-md border border-emerald-500/30 bg-emerald-500/10 px-2 py-0.5 text-[11.5px] font-medium text-emerald-800">
                <span className="h-2 w-2 rounded-full bg-emerald-500" aria-hidden="true" />
                <span className="tabular-nums">
                  {totalRunningSpaces} running · {totalActiveProcesses}{' '}
                  {totalActiveProcesses === 1 ? 'proc' : 'procs'}
                </span>
              </div>
            ) : (
              <div className="inline-flex items-center gap-1.5 rounded-md border border-[#161212]/[0.08] bg-white px-2 py-0.5 text-[11.5px] font-medium text-[#5e5454]">
                <span className="h-1.5 w-1.5 rounded-full bg-[#5e5454]/40" aria-hidden="true" />
                <span>Idle</span>
              </div>
            )}
            {totalRunningSpaces > 0 && (
              <button
                type="button"
                disabled={isStoppingAll}
                onClick={() => void handleStopAllSpaces()}
                className="cursor-pointer rounded-md border border-red-500/25 bg-white px-2 py-0.5 text-[11.5px] font-medium text-red-700 transition-colors hover:bg-red-50 disabled:opacity-50"
              >
                {isStoppingAll ? 'Stopping...' : 'Stop All'}
              </button>
            )}
            <button
              type="button"
              onClick={() => {
                void refreshHomeSummary()
                void refreshLiveStatus()
              }}
              className="cursor-pointer rounded-md border border-[#161212]/[0.1] bg-white px-2 py-0.5 text-[11.5px] font-medium text-[#4a4242] transition-colors hover:bg-[#F3EFEF] hover:text-[#161212]"
            >
              Refresh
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
                liveStatus={liveStatus}
                launchingId={launchingId}
                errorMessage={homeError}
                onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                onPlayGame={handlePlayGame}
                onStopSpace={handleStopSpace}
                onOpenCreatePc={() => openCreatePcModal()}
              />
            ) : activeDestination.kind === 'game' ? (
              activeGame ? (
                <LibraryGamePage
                  key={activeGame.id}
                  game={activeGame}
                  isFavorite={favoriteGameIds.includes(activeGame.id)}
                  isLaunching={launchingId === activeGame.id}
                  liveSpace={findLiveSpace(liveStatus, activeGame.bottlePath)}
                  errorMessage={homeError}
                  onToggleFavorite={() => handleToggleFavorite(activeGame.id)}
                  onPlay={handlePlayGame}
                  onStopSpace={handleStopSpace}
                  onOpenPc={(bottlePath) => handleSelectDestination({ kind: 'pc', path: bottlePath })}
                />
              ) : (
                <LibraryView
                  games={allGames}
                  liveStatus={liveStatus}
                  launchingId={launchingId}
                  errorMessage={homeError}
                  onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                  onPlayGame={handlePlayGame}
                  onStopSpace={handleStopSpace}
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
                liveSpace={findLiveSpace(liveStatus, resolvedPc.path)}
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
              <ToolsPage pcs={pcs} />
            ) : activeDestination.kind === 'settings' ? (
              <SettingsPage
                onOpenOnboarding={onOpenOnboarding}
                onResetFavorites={handleResetFavorites}
              />
            ) : (
              <main className="flex flex-1 flex-col items-center justify-center px-8 pb-12 text-center">
                <h1 className="text-[20px] font-semibold tracking-[-0.02em] text-[#161212]">
                  Space unavailable
                </h1>
                <p className="mt-1.5 max-w-sm text-[13px] text-[#5e5454]">
                  This Space could not be found. It may have been moved or deleted.
                </p>
                <button
                  type="button"
                  onClick={() => handleSelectDestination({ kind: 'home' })}
                  className="app-no-drag mt-5 cursor-pointer rounded-md bg-[#713131] px-4 py-1.5 text-[12.5px] font-medium text-white transition-colors hover:bg-[#5E2828]"
                >
                  Back to Home
                </button>
              </main>
            )}
          </Suspense>
        )}
      </div>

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
    </div>
  )
}
