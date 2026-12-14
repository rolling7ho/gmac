import { memo, useMemo } from 'react'
import type {
  BottleSummary,
  HomeGameItem,
  HomeLauncherItem,
  HomeSummary,
  LiveStatusSummary
} from '../../../../shared/ipc'
import { LauncherBrandImage } from '../icons/LauncherLogos'
import { GameControllerIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { PcGlyph } from '../icons/PcIcons'
import { PlayTriangleIcon, PlusIcon } from '../icons/SidebarIcons'
import { DisclosureSection } from '../shared/UiPrimitives'
import {
  findLiveSpace,
  findLiveSpaceFromIndex,
  formatBytesCompact,
  formatLastPlayedCompact,
  formatPlaytimeCompact,
  isGameLikelyRunning,
  type LiveStatusIndex
} from '../../utils/liveStatus'

interface HomeDashboardProps {
  summary: HomeSummary | null
  pcs: BottleSummary[]
  liveStatus: LiveStatusSummary | null
  liveStatusIndex?: LiveStatusIndex | null
  favoriteGames: HomeGameItem[]
  isLoading: boolean
  launchingId: string | null
  errorMessage: string | null
  onPlayGame: (game: HomeGameItem) => void
  onOpenGame: (gameId: string) => void
  onOpenLauncher: (launcher: HomeLauncherItem) => void
  onSetupLauncher: (launcher: HomeLauncherItem) => void
  onOpenLibrary: () => void
  onOpenCreatePc: () => void
  onOpenPc: (path: string) => void
  onStopSpace: (path: string) => Promise<void>
  onOpenFolder: (path: string) => Promise<void>
}

export const HomeDashboard = memo(function HomeDashboard({
  summary,
  pcs,
  liveStatus,
  liveStatusIndex,
  favoriteGames,
  isLoading,
  launchingId,
  errorMessage,
  onPlayGame,
  onOpenGame,
  onOpenLauncher,
  onSetupLauncher,
  onOpenLibrary,
  onOpenCreatePc,
  onOpenPc,
  onStopSpace,
  onOpenFolder
}: HomeDashboardProps) {
  const stats = summary?.stats
  const allGames = summary?.allGames ?? []
  const launchers = summary?.launchers ?? []
  const steamLauncher = launchers.find((entry) => entry.id === 'steam' && entry.installed) ?? null
  const installedLaunchers = useMemo(() => launchers.filter((entry) => entry.installed), [launchers])
  const availableLaunchers = useMemo(
    () => launchers.filter((entry) => !entry.installed),
    [launchers]
  )
  const runningSpaces = liveStatus?.spaces.filter((space) => space.isRunning) ?? []
  const downloads = liveStatus?.downloads ?? []
  const totalRunningSpaces = liveStatus?.totalRunningSpaces ?? 0

  const totalHoursText = `${((stats?.totalPlaytimeSeconds ?? 0) / 3_600).toFixed(1)}h`
  const twoWeekHoursText = `${((stats?.lastTwoWeeksSeconds ?? 0) / 3_600).toFixed(1)}h`
  const gamesCount = stats?.gamesInstalled ?? allGames.length

  const featuredGame = summary?.continuePlaying ?? favoriteGames[0] ?? allGames[0] ?? null
  const featuredLiveSpace = featuredGame
    ? (findLiveSpaceFromIndex(liveStatusIndex, featuredGame.bottlePath) ??
        findLiveSpace(liveStatus, featuredGame.bottlePath))
    : null
  const featuredRunning = featuredGame
    ? liveStatusIndex
      ? liveStatusIndex.runningGameIds.has(featuredGame.id)
      : isGameLikelyRunning(featuredGame, featuredLiveSpace, allGames)
    : false
  const featuredLaunching = featuredGame ? launchingId === featuredGame.id : false
  const featuredArtwork =
    featuredGame?.artworkDataUrl ?? featuredGame?.portraitArtworkDataUrl ?? null

  const visibleGames = useMemo(() => {
    const favoriteIdSet = new Set(favoriteGames.map((f) => f.id))
    const orderedGames =
      favoriteGames.length > 0
        ? [...favoriteGames, ...allGames.filter((g) => !favoriteIdSet.has(g.id))]
        : allGames
    return (
      featuredGame && orderedGames.length > 1
        ? orderedGames.filter((g) => g.id !== featuredGame.id)
        : orderedGames
    ).slice(0, 8)
  }, [favoriteGames, allGames, featuredGame])

  const gameCountByBottle = useMemo(() => {
    const counts = new Map<string, number>()
    for (const game of allGames) {
      counts.set(game.bottlePath, (counts.get(game.bottlePath) ?? 0) + 1)
    }
    return counts
  }, [allGames])

  const renderLauncherCard = (launcher: HomeLauncherItem) => {
    const actionId = `launcher:${launcher.id}`
    const isBusy = launchingId === actionId
    const spaceLive = launcher.bottlePath
      ? (findLiveSpaceFromIndex(liveStatusIndex, launcher.bottlePath) ??
          findLiveSpace(liveStatus, launcher.bottlePath))
      : null
    const isSteamRunning = launcher.id === 'steam' && Boolean(liveStatus?.steamRunning)
    const exeName = launcher.executablePath
      ? launcher.executablePath.split(/[/\\]/).pop()?.toLowerCase()
      : null
    const isLauncherRunning =
      isSteamRunning ||
      Boolean(exeName && spaceLive?.activeProcesses.some((p) => p.toLowerCase() === exeName))

    return (
      <div
        key={launcher.id}
        className="gm-card-link flex items-center justify-between gap-3 px-3.5 py-3"
        style={isLauncherRunning ? { borderColor: 'var(--ok-border)' } : undefined}
      >
        <div className="flex min-w-0 items-center gap-3">
          <LauncherBrandImage
            id={launcher.id}
            className="h-8 w-8 shrink-0 rounded-[var(--r-sm)]"
          />
          <div className="min-w-0">
            <div className="flex items-center gap-1.5">
              <span className="truncate text-[13px] font-semibold text-[var(--ink)]">
                {launcher.name}
              </span>
              {isLauncherRunning && (
                <span
                  className="inline-flex items-center gap-1 rounded-full px-1.5 py-0.5 text-[10.5px] font-medium"
                  style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
                >
                  <span
                    className="gm-live-dot h-1.5 w-1.5 rounded-full"
                    style={{ backgroundColor: 'var(--ok)' }}
                  />
                  Running
                </span>
              )}
            </div>
            <div className="truncate text-[11.5px] text-[var(--muted)]">
              {launcher.installed ? launcher.bottleName ?? 'Installed' : 'Ready to set up'}
            </div>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            disabled={isBusy}
            onClick={() =>
              launcher.installed ? onOpenLauncher(launcher) : onSetupLauncher(launcher)
            }
            className="app-no-drag gm-btn-secondary px-3 py-1 text-[12px]"
          >
            {isBusy && <SpinnerIcon className="h-3 w-3" />}
            <span>
              {isBusy
                ? 'Opening'
                : launcher.installed
                  ? isLauncherRunning
                    ? 'Show'
                    : 'Open'
                  : 'Set up'}
            </span>
          </button>
          {isLauncherRunning && launcher.bottlePath && (
            <button
              type="button"
              onClick={() => {
                if (launcher.bottlePath) {
                  void onStopSpace(launcher.bottlePath)
                }
              }}
              className="app-no-drag gm-btn-danger px-2.5 py-1 text-[12px]"
            >
              Stop
            </button>
          )}
        </div>
      </div>
    )
  }

  return (
    <main className="flex-1 overflow-y-auto bg-[var(--g-page)]">
      <div className="mx-auto w-full max-w-[1060px] space-y-8 px-6 pt-6 pb-14">
        {errorMessage && (
          <div
            role="alert"
            className="app-no-drag rounded-[var(--r-md)] border px-4 py-2.5 text-[13px] font-medium"
            style={{
              backgroundColor: 'var(--danger-bg)',
              borderColor: 'var(--danger-border)',
              color: 'var(--danger)'
            }}
          >
            {errorMessage}
          </div>
        )}

        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h1 className="gm-display text-[26px] font-semibold text-[var(--ink)]">Home</h1>
          <p className="text-[12.5px] text-[var(--muted)] tabular-nums">
            {isLoading && !stats ? (
              'Scanning Spaces...'
            ) : (
              <>
                {gamesCount} {gamesCount === 1 ? 'game' : 'games'} &middot; {pcs.length}{' '}
                {pcs.length === 1 ? 'Space' : 'Spaces'} &middot; {totalHoursText} played
                {stats && stats.lastTwoWeeksSeconds > 0 ? ` (${twoWeekHoursText} recent)` : ''}
              </>
            )}
          </p>
        </div>

        {featuredGame ? (
          <section aria-label="Continue playing">
            <div className="gm-card group relative overflow-hidden rounded-[var(--r-xl)]">
              <div className="grid grid-cols-1 md:grid-cols-[1.35fr_1fr]">
                <button
                  type="button"
                  onClick={() => onOpenGame(featuredGame.id)}
                  className="app-no-drag relative aspect-[16/9] w-full cursor-pointer overflow-hidden bg-[#141418] text-left md:aspect-auto md:min-h-[244px]"
                >
                  {featuredArtwork ? (
                    <img
                      src={featuredArtwork}
                      alt={featuredGame.name}
                      className="gm-media-zoom h-full w-full object-cover"
                    />
                  ) : (
                    <div className="flex h-full w-full items-center justify-center bg-gradient-to-br from-[#1d1d22] to-[#2a1a1b] text-white/30">
                      <GameControllerIcon className="h-12 w-12" />
                    </div>
                  )}
                  <div className="pointer-events-none absolute inset-0 bg-gradient-to-t from-black/75 via-black/15 to-transparent" />
                  {featuredGame.logoDataUrl && (
                    <div className="pointer-events-none absolute inset-x-0 bottom-0 px-6 pb-5">
                      <img
                        src={featuredGame.logoDataUrl}
                        alt=""
                        aria-hidden="true"
                        className="max-h-11 max-w-[220px] object-contain object-left drop-shadow-[0_2px_10px_rgba(0,0,0,0.65)]"
                      />
                    </div>
                  )}
                </button>

                <div className="flex flex-col justify-between gap-6 p-6 lg:p-7">
                  <div>
                    <div className="flex items-center gap-2">
                      {featuredRunning ? (
                        <span
                          className="inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-[11.5px] font-medium"
                          style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
                        >
                          <span
                            className="gm-live-dot h-1.5 w-1.5 rounded-full"
                            style={{ backgroundColor: 'var(--ok)' }}
                          />
                          Running now
                        </span>
                      ) : (
                        <span className="gm-label uppercase tracking-wider text-[11px]">
                          {summary?.continuePlaying?.id === featuredGame.id
                            ? 'Continue playing'
                            : 'Featured title'}
                        </span>
                      )}
                    </div>

                    <h2 className="gm-display mt-2.5 text-[26px] leading-tight font-semibold text-[var(--ink)]">
                      {featuredGame.name}
                    </h2>

                    <p className="mt-2 text-[13px] text-[var(--muted)]">
                      {featuredGame.bottleName} &middot;{' '}
                      {formatPlaytimeCompact(featuredGame.totalPlaytimeSeconds)} played &middot;
                      Last played {formatLastPlayedCompact(featuredGame.lastPlayedIso)}
                    </p>
                  </div>

                  <div className="flex flex-wrap items-center gap-2.5">
                    {featuredRunning ? (
                      <button
                        type="button"
                        onClick={() => void onStopSpace(featuredGame.bottlePath)}
                        className="app-no-drag gm-btn-danger rounded-full px-5 py-2 text-[13px]"
                      >
                        Stop
                      </button>
                    ) : (
                      <button
                        type="button"
                        disabled={featuredLaunching}
                        onClick={() => onPlayGame(featuredGame)}
                        className="app-no-drag gm-btn-primary rounded-full px-5 py-2 text-[13px]"
                      >
                        {featuredLaunching ? (
                          <SpinnerIcon className="h-3.5 w-3.5" />
                        ) : (
                          <PlayTriangleIcon className="h-3 w-3" />
                        )}
                        <span>{featuredLaunching ? 'Starting...' : 'Play'}</span>
                      </button>
                    )}

                    <button
                      type="button"
                      onClick={() => onOpenGame(featuredGame.id)}
                      className="app-no-drag gm-btn-secondary rounded-full px-4 py-2 text-[13px]"
                    >
                      Details
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </section>
        ) : (
          <section aria-label="Welcome" className="gm-card rounded-[var(--r-xl)] px-6 py-8">
            <h2 className="gm-display text-[20px] font-semibold text-[var(--ink)]">
              {isLoading ? 'Scanning your Spaces...' : 'Ready for your first Windows game'}
            </h2>
            <p className="mt-1.5 max-w-lg text-[13px] leading-relaxed text-[var(--muted)]">
              {isLoading
                ? 'Checking installed launchers and Windows containers on this Mac.'
                : 'Create a Space or install a storefront launcher below to start playing.'}
            </p>
            {!isLoading && (
              <div className="mt-4 flex flex-wrap items-center gap-2.5">
                <button
                  type="button"
                  onClick={onOpenCreatePc}
                  className="app-no-drag gm-btn-primary rounded-full px-4 py-2 text-[12.5px]"
                >
                  <PlusIcon className="h-3.5 w-3.5" />
                  <span>Create Space</span>
                </button>
                <button
                  type="button"
                  onClick={onOpenLibrary}
                  className="app-no-drag gm-btn-secondary rounded-full px-4 py-2 text-[12.5px]"
                >
                  Browse Library
                </button>
              </div>
            )}
          </section>
        )}

        {(runningSpaces.length > 0 || downloads.length > 0) && (
          <section
            aria-label="Live Activity and Downloads"
            className="gm-pill-enter gm-card space-y-3 p-4"
          >
            <div className="flex items-center justify-between">
              <h2 className="text-[14px] font-semibold text-[var(--ink)]">Live activity</h2>
              <span className="text-[12px] text-[var(--muted)] tabular-nums">
                {totalRunningSpaces > 0
                  ? `${totalRunningSpaces} active ${totalRunningSpaces === 1 ? 'Space' : 'Spaces'}`
                  : `${downloads.length} pending ${downloads.length === 1 ? 'download' : 'downloads'}`}
              </span>
            </div>

            {runningSpaces.length > 0 && (
              <div className="grid gap-2.5 md:grid-cols-2">
                {runningSpaces.map((space) => (
                  <div
                    key={space.bottlePath}
                    className="gm-card-alt flex items-center justify-between gap-3 px-3.5 py-2.5"
                  >
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span
                          className="gm-live-dot h-2 w-2 shrink-0 rounded-full"
                          style={{ backgroundColor: 'var(--ok)' }}
                        />
                        <button
                          type="button"
                          onClick={() => onOpenPc(space.bottlePath)}
                          className="app-no-drag cursor-pointer truncate text-[13px] font-semibold text-[var(--ink)] hover:text-[var(--accent-ink)]"
                        >
                          {space.name}
                        </button>
                        <span
                          className="shrink-0 rounded-full px-2 py-0.5 text-[11px] font-medium tabular-nums"
                          style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
                        >
                          {space.activeProcessCount}{' '}
                          {space.activeProcessCount === 1 ? 'proc' : 'procs'}
                        </span>
                      </div>
                      <div className="mt-0.5 truncate font-mono text-[11px] text-[var(--muted)]">
                        {space.activeProcesses.length > 0
                          ? space.activeProcesses.join(', ')
                          : 'wineserver active'}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void onStopSpace(space.bottlePath)}
                      className="app-no-drag gm-btn-danger shrink-0 px-2.5 py-1 text-[12px]"
                    >
                      Stop
                    </button>
                  </div>
                ))}
              </div>
            )}

            {downloads.length > 0 && (
              <div className="space-y-2">
                {downloads.map((download) => {
                  const pct = Math.round(download.progress * 100)
                  return (
                    <div
                      key={`${download.bottlePath}:${download.appId}`}
                      className="gm-card-alt px-3.5 py-2.5"
                    >
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <div className="flex min-w-0 items-center gap-2">
                          <span className="truncate text-[13px] font-semibold text-[var(--ink)]">
                            {download.name}
                          </span>
                          <span
                            className="rounded-full px-2 py-0.5 text-[11px] font-medium"
                            style={
                              download.isPaused
                                ? { backgroundColor: 'var(--warn-bg)', color: 'var(--warn)' }
                                : { backgroundColor: 'var(--info-bg)', color: 'var(--info)' }
                            }
                          >
                            {download.isPaused ? 'Paused' : 'Downloading'}
                          </span>
                          <span className="truncate text-[12px] text-[var(--muted)]">
                            in {download.bottleName}
                          </span>
                        </div>
                        <div className="flex shrink-0 items-center gap-2">
                          <span className="font-mono text-[12px] text-[var(--ink-2)] tabular-nums">
                            {formatBytesCompact(download.bytesDownloaded)} /{' '}
                            {formatBytesCompact(download.bytesToDownload)} ({pct}%)
                          </span>
                          {steamLauncher && (
                            <button
                              type="button"
                              onClick={() => onOpenLauncher(steamLauncher)}
                              className="app-no-drag gm-btn-secondary px-2 py-0.5 text-[11.5px]"
                            >
                              Show Steam
                            </button>
                          )}
                        </div>
                      </div>
                      <div className="mt-2 h-1.5 w-full overflow-hidden rounded-full bg-[var(--line)]">
                        <div
                          className="h-full rounded-full transition-[width] duration-300 ease-[var(--ease-spring)]"
                          style={{
                            width: `${Math.max(2, Math.min(100, pct))}%`,
                            backgroundColor: download.isPaused ? 'var(--warn)' : 'var(--accent)'
                          }}
                        />
                      </div>
                    </div>
                  )
                })}
              </div>
            )}
          </section>
        )}

        {visibleGames.length > 0 && (
          <section aria-label="Games">
            <div className="flex items-center justify-between pb-3.5">
              <h2 className="gm-display text-[17px] font-semibold text-[var(--ink)]">
                {favoriteGames.length > 0 ? 'Pinned & recent' : 'Jump back in'}
              </h2>
              <button
                type="button"
                onClick={onOpenLibrary}
                className="app-no-drag cursor-pointer text-[12.5px] font-medium text-[var(--accent-ink)] hover:underline"
              >
                All games ({allGames.length})
              </button>
            </div>

            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-4">
              {visibleGames.map((game) => {
                const thumb = game.artworkDataUrl ?? game.portraitArtworkDataUrl
                const isLaunchingGame = launchingId === game.id
                const spaceLive =
                  findLiveSpaceFromIndex(liveStatusIndex, game.bottlePath) ??
                  findLiveSpace(liveStatus, game.bottlePath)
                const gameRunning = liveStatusIndex
                  ? liveStatusIndex.runningGameIds.has(game.id)
                  : isGameLikelyRunning(game, spaceLive, allGames)

                return (
                  <div key={game.id} className="gm-card-link group flex flex-col overflow-hidden">
                    <button
                      type="button"
                      onClick={() => onOpenGame(game.id)}
                      className="app-no-drag relative aspect-[16/10] w-full cursor-pointer overflow-hidden bg-[#141418] text-left"
                    >
                      {thumb ? (
                        <img
                          src={thumb}
                          alt={game.name}
                          loading="lazy"
                          decoding="async"
                          className="gm-media-zoom h-full w-full object-cover"
                        />
                      ) : (
                        <div className="flex h-full w-full items-center justify-center bg-[#1c1c21] text-white/35">
                          <GameControllerIcon className="h-7 w-7" />
                        </div>
                      )}
                      {gameRunning && (
                        <span
                          className="absolute top-2.5 left-2.5 inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[10.5px] font-medium backdrop-blur-sm"
                          style={{ backgroundColor: 'rgba(10, 26, 20, 0.85)', color: '#6ee7b7' }}
                        >
                          <span className="gm-live-dot h-1.5 w-1.5 rounded-full bg-emerald-400" />
                          Running
                        </span>
                      )}
                    </button>

                    <div className="flex flex-1 flex-col justify-between gap-3 p-3.5">
                      <div className="min-w-0">
                        <button
                          type="button"
                          onClick={() => onOpenGame(game.id)}
                          className="app-no-drag block w-full cursor-pointer truncate text-left text-[13.5px] font-semibold text-[var(--ink)] transition-colors hover:text-[var(--accent-ink)]"
                        >
                          {game.name}
                        </button>
                        <div className="mt-0.5 truncate text-[12px] text-[var(--muted)]">
                          {game.bottleName} &middot; {formatPlaytimeCompact(game.totalPlaytimeSeconds)}
                        </div>
                      </div>

                      {gameRunning ? (
                        <button
                          type="button"
                          onClick={() => void onStopSpace(game.bottlePath)}
                          className="app-no-drag gm-btn-danger w-full px-3 py-1.5 text-[12px]"
                        >
                          Stop
                        </button>
                      ) : (
                        <button
                          type="button"
                          disabled={isLaunchingGame}
                          onClick={() => onPlayGame(game)}
                          className="app-no-drag gm-btn-secondary w-full px-3 py-1.5 text-[12px] hover:border-[var(--accent-border)] hover:text-[var(--accent-ink)]"
                        >
                          {isLaunchingGame ? (
                            <SpinnerIcon className="h-3 w-3" />
                          ) : (
                            <PlayTriangleIcon className="h-2.5 w-2.5" />
                          )}
                          <span>{isLaunchingGame ? 'Starting...' : 'Play'}</span>
                        </button>
                      )}
                    </div>
                  </div>
                )
              })}
            </div>
          </section>
        )}

        {launchers.length > 0 && (
          <section aria-label="Launchers" className="space-y-3">
            <h2 className="gm-display text-[17px] font-semibold text-[var(--ink)]">Launchers</h2>

            {installedLaunchers.length > 0 && (
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
                {installedLaunchers.map(renderLauncherCard)}
              </div>
            )}

            {availableLaunchers.length > 0 && (
              <DisclosureSection
                title="Add another launcher"
                description="Set up Epic Games, Battle.net, EA App, Rockstar, or Ubisoft in a dedicated Space."
                badge={`${availableLaunchers.length} available`}
                defaultOpen={installedLaunchers.length === 0}
              >
                <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  {availableLaunchers.map(renderLauncherCard)}
                </div>
              </DisclosureSection>
            )}
          </section>
        )}

        <section aria-label="Spaces">
          <div className="flex items-center justify-between pb-3.5">
            <h2 className="gm-display text-[17px] font-semibold text-[var(--ink)]">Spaces</h2>
            <button
              type="button"
              onClick={onOpenCreatePc}
              className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12px]"
            >
              <PlusIcon className="h-3 w-3" />
              <span>New Space</span>
            </button>
          </div>

          {pcs.length > 0 ? (
            <div className="gm-card overflow-hidden">
              <div className="divide-y divide-[var(--line)]">
                {pcs.map((pc) => {
                  const spaceLive =
                    findLiveSpaceFromIndex(liveStatusIndex, pc.path) ??
                    findLiveSpace(liveStatus, pc.path)
                  const isRunning = spaceLive?.isRunning ?? false
                  const isLaunching = spaceLive?.isLaunching ?? false
                  const procCount = spaceLive?.activeProcessCount ?? 0
                  const spaceGames = gameCountByBottle.get(pc.path) ?? 0

                  return (
                    <div
                      key={pc.path}
                      className="flex flex-wrap items-center justify-between gap-3 px-4 py-3 transition-colors hover:bg-[var(--g-hover)]"
                    >
                      <div className="flex min-w-0 flex-1 items-center gap-3">
                        <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] text-[var(--ink-2)]">
                          <PcGlyph icon={pc.icon} className="h-4 w-4" />
                        </span>
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <button
                              type="button"
                              onClick={() => onOpenPc(pc.path)}
                              className="app-no-drag cursor-pointer truncate text-[13.5px] font-semibold text-[var(--ink)] hover:text-[var(--accent-ink)]"
                            >
                              {pc.name}
                            </button>
                            {isRunning ? (
                              <span
                                className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium tabular-nums"
                                style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
                              >
                                <span
                                  className="gm-live-dot h-1.5 w-1.5 rounded-full"
                                  style={{ backgroundColor: 'var(--ok)' }}
                                />
                                Running &middot; {procCount}
                              </span>
                            ) : isLaunching ? (
                              <span
                                className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
                                style={{ backgroundColor: 'var(--warn-bg)', color: 'var(--warn)' }}
                              >
                                Starting...
                              </span>
                            ) : null}
                          </div>
                          <div className="mt-0.5 truncate text-[12px] text-[var(--muted)]">
                            {spaceGames} {spaceGames === 1 ? 'game' : 'games'} &middot;{' '}
                            {pc.windowsVersion}
                            {spaceLive && spaceLive.activeProcesses.length > 0
                              ? ` · ${spaceLive.activeProcesses.join(', ')}`
                              : ''}
                          </div>
                        </div>
                      </div>

                      <div className="flex shrink-0 items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => onOpenPc(pc.path)}
                          className="app-no-drag gm-btn-secondary px-3 py-1 text-[12px]"
                        >
                          Open
                        </button>
                        <button
                          type="button"
                          onClick={() => void onOpenFolder(pc.path)}
                          className="app-no-drag gm-btn-secondary px-2.5 py-1 text-[12px] text-[var(--muted)]"
                        >
                          Finder
                        </button>
                        {isRunning && (
                          <button
                            type="button"
                            onClick={() => void onStopSpace(pc.path)}
                            className="app-no-drag gm-btn-danger px-2.5 py-1 text-[12px]"
                          >
                            Stop
                          </button>
                        )}
                      </div>
                    </div>
                  )
                })}
              </div>
            </div>
          ) : (
            <div className="gm-card px-5 py-7 text-center">
              <p className="text-[13.5px] font-medium text-[var(--ink)]">No Spaces created yet</p>
              <p className="mt-1 text-[12.5px] text-[var(--muted)]">
                Create a Space to install Windows launchers or run standalone executables.
              </p>
              <button
                type="button"
                onClick={onOpenCreatePc}
                className="app-no-drag gm-btn-primary mt-3.5 px-4 py-1.5 text-[12.5px]"
              >
                <PlusIcon className="h-3.5 w-3.5" />
                <span>Create Space</span>
              </button>
            </div>
          )}
        </section>
      </div>
    </main>
  )
})
