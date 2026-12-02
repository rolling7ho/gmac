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
  LauncherStatus
} from '../../../../shared/ipc'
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
  enteredFromOnboarding?: boolean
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

export function Home({ enteredFromOnboarding = false, onOpenOnboarding }: HomeProps) {
  const [pcs, setPcs] = useState<BottleSummary[]>([])
  const [homeSummary, setHomeSummary] = useState<HomeSummary | null>(null)
  const [isHomeLoading, setIsHomeLoading] = useState(true)
  const [isMockMode] = useState(resolveInitialMockMode)
  const [homeVisitKey, setHomeVisitKey] = useState(() => (enteredFromOnboarding ? 2 : 1))
  const [launchingId, setLaunchingId] = useState<string | null>(null)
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
  const lastSteamRefreshRef = useRef(0)
  const isMountedRef = useRef(true)

  const refreshHomeSummary = async () => {
    if (!window.gmac) {
      setIsHomeLoading(false)
      return
    }
    try {
      const summary = await window.gmac.getHomeSummary()
      setHomeSummary(summary)
    } catch {
      // Keep last known summary.
    } finally {
      setIsHomeLoading(false)
    }
  }

  const stopSteamPolling = () => {
    if (steamPollTimerRef.current !== null) {
      window.clearInterval(steamPollTimerRef.current)
      steamPollTimerRef.current = null
    }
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

  const startSteamStatusPolling = (bottlePath: string | null) => {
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
        .getLauncherStatus(bottlePath)
        .then((status) => {
          if (!isMountedRef.current) {
            return
          }
          lastSteamRefreshRef.current = Date.now()
          setSteamStatus(status)
          const elapsed = Date.now() - startedAt
          const settled =
            status.steamUiReady ||
            elapsed >= 30_000 ||
            (!status.steamRunning && !status.steamLaunching && elapsed >= 5_000)
          if (settled) {
            stopSteamPolling()
            setLaunchingId((current) => (current === 'launcher:steam' ? null : current))
          }
        })
        .catch(() => {
          if (!isMountedRef.current) {
            return
          }
          if (Date.now() - startedAt >= 30_000) {
            stopSteamPolling()
            setLaunchingId((current) => (current === 'launcher:steam' ? null : current))
          }
        })
    }, 1500)
  }

  useEffect(() => {
    isMountedRef.current = true
    let cancelled = false

    Promise.all([
      window.gmac?.listBottles().catch(() => [] as BottleSummary[]) ?? Promise.resolve([]),
      window.gmac?.getHomeSummary().catch(() => null) ?? Promise.resolve(null)
    ]).then(([loadedPcs, summary]) => {
      if (cancelled) {
        return
      }
      setPcs(loadedPcs)
      setHomeSummary(summary)
      setIsHomeLoading(false)
    })

    return () => {
      cancelled = true
      isMountedRef.current = false
      stopSteamPolling()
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
    setActiveDestination((current) => {
      if (next.kind === 'home' && current.kind !== 'home') {
        setHomeVisitKey((key) => key + 1)
      }
      return next
    })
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
    setLaunchingId(game.id)
    try {
      await window.gmac.launchHomeItem({
        bottlePath: game.bottlePath,
        launchKind: game.launchKind,
        steamAppId: game.steamAppId ?? null,
        programPath: game.programPath ?? null
      })
    } catch (err) {
      setHomeError(err instanceof Error ? err.message : `Unable to launch ${game.name}.`)
    } finally {
      setLaunchingId(null)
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
      try {
        const result = await window.gmac.launchHomeItem({
          bottlePath: launcher.bottlePath,
          launchKind: 'program',
          programPath: launcher.executablePath
        })
        if (result.alreadyRunning) {
          setSteamStatus({ steamRunning: true, steamUiReady: true, steamLaunching: false })
          window.setTimeout(() => {
            if (isMountedRef.current) {
              setLaunchingId((current) => (current === launcherKey ? null : current))
            }
          }, 400)
        } else {
          setSteamStatus({ steamRunning: true, steamUiReady: false, steamLaunching: true })
          startSteamStatusPolling(launcher.bottlePath)
        }
      } catch (err) {
        stopSteamPolling()
        setHomeError(err instanceof Error ? err.message : `Unable to open ${launcher.name}.`)
        setLaunchingId(null)
      }
      return
    }

    try {
      await window.gmac.launchHomeItem({
        bottlePath: launcher.bottlePath,
        launchKind: 'program',
        programPath: launcher.executablePath
      })
    } catch (err) {
      setHomeError(err instanceof Error ? err.message : `Unable to open ${launcher.name}.`)
    } finally {
      setLaunchingId(null)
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
    setLaunchingId(`run:${pc.path}`)
    try {
      await window.gmac.launchHomeItem({
        bottlePath: pc.path,
        launchKind: 'program',
        programPath
      })
    } catch (err) {
      setHomeError(err instanceof Error ? err.message : `Unable to run ${programPath}.`)
    } finally {
      setLaunchingId(null)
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
    if (!isMockMode) {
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
    const handleFocus = () => {
      if (!document.hidden) {
        void refreshSteamStatus(steamBottlePath)
      }
    }
    const handleVisibilityChange = () => {
      if (!document.hidden) {
        void refreshSteamStatus(steamBottlePath)
      }
    }
    window.addEventListener('focus', handleFocus)
    document.addEventListener('visibilitychange', handleVisibilityChange)
    return () => {
      window.removeEventListener('focus', handleFocus)
      document.removeEventListener('visibilitychange', handleVisibilityChange)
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

  return (
    <div className="relative flex h-screen w-full overflow-hidden bg-white text-[#161212] select-none">
      <a href="#main-content" className="skip-to-content">
        Skip to content
      </a>
      <div className="app-drag fixed inset-x-0 top-0 z-20 h-12">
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
          className={`app-no-drag group absolute top-[10px] left-0 inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-md text-[#5e5454] transition-colors hover:text-[#713131] focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#713131]/60 ${
            isSidebarCollapsed
              ? 'bg-white/88 shadow-[0_1px_6px_rgba(22,18,18,0.1)] ring-1 ring-[#161212]/[0.07] backdrop-blur-md hover:bg-white'
              : 'hover:bg-[#161212]/[0.06]'
          }`}
        >
          <SidebarToggleIcon className="h-[19px] w-[19px] transition-transform duration-150 group-active:scale-90" />
        </button>
      </div>

      <Sidebar
        activeDestination={activeDestination}
        pcs={pcs}
        games={allGames}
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
      />

      <div
        id="main-content"
        tabIndex={-1}
        className="flex min-w-0 flex-1 flex-col bg-white focus:outline-none"
      >
        {activeDestination.kind === 'home' ? (
          <HomeDashboard
            summary={displayedSummary}
            favoriteGames={favoriteGames}
            isLoading={isHomeLoading}
            visitKey={homeVisitKey}
            launchingId={launchingId}
            steamRunning={steamStatus.steamRunning}
            errorMessage={homeError}
            onPlayGame={handlePlayGame}
            onOpenGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
            onOpenLauncher={handleOpenLauncher}
            onSetupLauncher={handleSetupLauncher}
            onOpenLibrary={() => handleSelectDestination({ kind: 'library' })}
            onOpenCreatePc={() => openCreatePcModal()}
          />
        ) : (
          <Suspense fallback={null}>
            {activeDestination.kind === 'library' ? (
              <LibraryView
                games={allGames}
                launchingId={launchingId}
                errorMessage={homeError}
                onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                onPlayGame={handlePlayGame}
                onOpenCreatePc={() => openCreatePcModal()}
              />
            ) : activeDestination.kind === 'game' ? (
              activeGame ? (
                <LibraryGamePage
                  key={activeGame.id}
                  game={activeGame}
                  isFavorite={favoriteGameIds.includes(activeGame.id)}
                  isLaunching={launchingId === activeGame.id}
                  errorMessage={homeError}
                  onToggleFavorite={() => handleToggleFavorite(activeGame.id)}
                  onPlay={handlePlayGame}
                  onOpenPc={(bottlePath) => handleSelectDestination({ kind: 'pc', path: bottlePath })}
                />
              ) : (
                <LibraryView
                  games={allGames}
                  launchingId={launchingId}
                  errorMessage={homeError}
                  onSelectGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                  onPlayGame={handlePlayGame}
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
                errorMessage={homeError}
                isManagedPc={managedPc !== null}
                onPlayGame={handlePlayGame}
                onOpenGame={(gameId) => handleSelectDestination({ kind: 'game', gameId })}
                onOpenLauncher={handleOpenLauncher}
                onRunExecutable={handleRunPcExecutable}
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
                <h1 className="text-[24px] font-bold tracking-[-0.025em] text-[#161212]">
                  PC unavailable
                </h1>
                <p className="mt-2 max-w-sm text-[13.5px] text-[#5e5454]">
                  This PC could not be found. It may have been moved or deleted.
                </p>
                <button
                  type="button"
                  onClick={() => handleSelectDestination({ kind: 'home' })}
                  className="app-no-drag mt-6 cursor-pointer rounded-full bg-[#713131] px-5 py-2 text-[13px] font-medium text-white transition-colors hover:bg-[#5E2828]"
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
