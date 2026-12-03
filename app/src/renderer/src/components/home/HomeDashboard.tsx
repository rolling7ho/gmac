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
import {
  findLiveSpace,
  formatBytesCompact,
  formatLastPlayedCompact,
  formatPlaytimeCompact,
  isGameLikelyRunning
} from '../../utils/liveStatus'

interface HomeDashboardProps {
  summary: HomeSummary | null
  pcs: BottleSummary[]
  liveStatus: LiveStatusSummary | null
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

export function HomeDashboard({
  summary,
  pcs,
  liveStatus,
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
  const runningSpaces = liveStatus?.spaces.filter((space) => space.isRunning) ?? []
  const downloads = liveStatus?.downloads ?? []
  const totalRunningSpaces = liveStatus?.totalRunningSpaces ?? 0
  const totalActiveProcesses = liveStatus?.totalActiveProcesses ?? 0

  const totalHoursText = `${((stats?.totalPlaytimeSeconds ?? 0) / 3_600).toFixed(1)}h`
  const twoWeekHoursText = `${((stats?.lastTwoWeeksSeconds ?? 0) / 3_600).toFixed(1)}h`
  const visibleGames =
    favoriteGames.length > 0
      ? [...favoriteGames, ...allGames.filter((g) => !favoriteGames.some((f) => f.id === g.id))].slice(
          0,
          8
        )
      : allGames.slice(0, 8)

  return (
    <main className="flex-1 overflow-y-auto bg-white">
      <div className="mx-auto w-full max-w-[1040px] space-y-5 px-6 pt-5 pb-10">
        {errorMessage && (
          <div
            role="alert"
            className="app-no-drag rounded-md border border-red-500/25 bg-red-50/90 px-3.5 py-2 text-[12.5px] text-red-700"
          >
            {errorMessage}
          </div>
        )}

        {(runningSpaces.length > 0 || downloads.length > 0) && (
          <section
            aria-label="Live Activity and Downloads"
            className="space-y-2.5 rounded-lg border border-[#161212]/[0.1] bg-[#FAF9F8] p-3.5"
          >
            <div className="flex items-center justify-between">
              <h2 className="text-[11px] font-semibold tracking-[0.06em] text-[#5e5454] uppercase">
                Live Activity &amp; Downloads
              </h2>
              <span className="text-[11.5px] text-[#5e5454] tabular-nums">
                {runningSpaces.length > 0
                  ? `${runningSpaces.length} active ${runningSpaces.length === 1 ? 'Space' : 'Spaces'}`
                  : `${downloads.length} pending ${downloads.length === 1 ? 'download' : 'downloads'}`}
              </span>
            </div>

            {runningSpaces.length > 0 && (
              <div className="grid gap-2 md:grid-cols-2">
                {runningSpaces.map((space) => (
                  <div
                    key={space.bottlePath}
                    className="flex items-center justify-between gap-3 rounded-md border border-emerald-500/30 bg-white px-3 py-2"
                  >
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span className="h-2 w-2 shrink-0 rounded-full bg-emerald-500" />
                        <button
                          type="button"
                          onClick={() => onOpenPc(space.bottlePath)}
                          className="app-no-drag cursor-pointer truncate text-[13px] font-semibold text-[#161212] hover:text-[#713131]"
                        >
                          {space.name}
                        </button>
                        <span className="shrink-0 rounded bg-emerald-500/12 px-1.5 py-0.5 text-[10.5px] font-medium text-emerald-800 tabular-nums">
                          {space.activeProcessCount}{' '}
                          {space.activeProcessCount === 1 ? 'proc' : 'procs'}
                        </span>
                      </div>
                      <div className="mt-0.5 truncate font-mono text-[11px] text-[#5e5454]">
                        {space.activeProcesses.length > 0
                          ? space.activeProcesses.join(', ')
                          : 'wineserver active'}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void onStopSpace(space.bottlePath)}
                      className="app-no-drag shrink-0 cursor-pointer rounded-md border border-red-500/30 bg-white px-2.5 py-1 text-[11.5px] font-medium text-red-700 transition-colors hover:bg-red-50"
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
                      className="rounded-md border border-[#161212]/[0.08] bg-white px-3 py-2.5"
                    >
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <div className="flex min-w-0 items-center gap-2">
                          <span className="truncate text-[13px] font-semibold text-[#161212]">
                            {download.name}
                          </span>
                          <span
                            className={`rounded px-1.5 py-0.5 text-[10.5px] font-medium ${
                              download.isPaused
                                ? 'bg-amber-500/15 text-amber-800'
                                : 'bg-blue-500/15 text-blue-700'
                            }`}
                          >
                            {download.isPaused ? 'Paused' : 'Downloading'}
                          </span>
                          <span className="truncate text-[11.5px] text-[#5e5454]">
                            in {download.bottleName}
                          </span>
                        </div>
                        <div className="flex shrink-0 items-center gap-2">
                          <span className="font-mono text-[11.5px] text-[#4a4242] tabular-nums">
                            {formatBytesCompact(download.bytesDownloaded)} /{' '}
                            {formatBytesCompact(download.bytesToDownload)} ({pct}%)
                          </span>
                          {steamLauncher && (
                            <button
                              type="button"
                              onClick={() => onOpenLauncher(steamLauncher)}
                              className="app-no-drag cursor-pointer rounded border border-[#161212]/[0.1] bg-[#FAF9F8] px-2 py-0.5 text-[11px] font-medium text-[#161212] hover:bg-[#EFEBEB]"
                            >
                              Show Steam
                            </button>
                          )}
                        </div>
                      </div>
                      <div className="mt-2 h-1.5 w-full overflow-hidden rounded bg-[#161212]/[0.08]">
                        <div
                          className={`h-full ${download.isPaused ? 'bg-amber-500' : 'bg-[#713131]'}`}
                          style={{ width: `${Math.max(2, Math.min(100, pct))}%` }}
                        />
                      </div>
                    </div>
                  )
                })}
              </div>
            )}
          </section>
        )}

        <section
          aria-label="Runtime summary"
          className="grid grid-cols-2 divide-x divide-y divide-[#161212]/[0.08] rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] sm:grid-cols-4 sm:divide-y-0"
        >
          <div className="px-4 py-3">
            <div className="text-[11px] font-medium text-[#5e5454] uppercase">Spaces</div>
            <div className="mt-1 text-[20px] font-semibold tracking-[-0.02em] text-[#161212] tabular-nums">
              {pcs.length}
            </div>
            <div className="mt-0.5 text-[11px] text-[#5e5454]">Configured containers</div>
          </div>

          <div className="px-4 py-3">
            <div className="text-[11px] font-medium text-[#5e5454] uppercase">Running</div>
            <div
              className={`mt-1 flex items-center gap-2 text-[20px] font-semibold tracking-[-0.02em] tabular-nums ${
                totalRunningSpaces > 0 ? 'text-emerald-700' : 'text-[#161212]'
              }`}
            >
              {totalRunningSpaces > 0 && (
                <span className="h-2.5 w-2.5 rounded-full bg-emerald-500" aria-hidden="true" />
              )}
              <span>{totalRunningSpaces}</span>
            </div>
            <div className="mt-0.5 text-[11px] text-[#5e5454] tabular-nums">
              {totalActiveProcesses} active {totalActiveProcesses === 1 ? 'process' : 'processes'}
            </div>
          </div>

          <div className="px-4 py-3">
            <div className="text-[11px] font-medium text-[#5e5454] uppercase">Games Installed</div>
            <div className="mt-1 text-[20px] font-semibold tracking-[-0.02em] text-[#161212] tabular-nums">
              {isLoading && !stats ? '--' : (stats?.gamesInstalled ?? allGames.length)}
            </div>
            <div className="mt-0.5 text-[11px] text-[#5e5454]">Across all Spaces</div>
          </div>

          <div className="px-4 py-3">
            <div className="text-[11px] font-medium text-[#5e5454] uppercase">Playtime</div>
            <div className="mt-1 text-[20px] font-semibold tracking-[-0.02em] text-[#161212] tabular-nums">
              {isLoading && !stats ? '--' : totalHoursText}
            </div>
            <div className="mt-0.5 text-[11px] text-[#5e5454] tabular-nums">
              {twoWeekHoursText} past 2 weeks
            </div>
          </div>
        </section>

        <section aria-label="Spaces">
          <div className="flex items-center justify-between pb-2">
            <h2 className="text-[14px] font-semibold text-[#161212]">Spaces</h2>
            <button
              type="button"
              onClick={onOpenCreatePc}
              className="app-no-drag inline-flex cursor-pointer items-center gap-1 rounded-md border border-[#161212]/[0.1] bg-white px-2.5 py-1 text-[12px] font-medium text-[#161212] transition-colors hover:bg-[#FAF9F8]"
            >
              <PlusIcon className="h-3 w-3" />
              <span>Create Space</span>
            </button>
          </div>

          {pcs.length > 0 ? (
            <div className="overflow-hidden rounded-lg border border-[#161212]/[0.08] bg-white">
              <div className="divide-y divide-[#161212]/[0.06]">
                {pcs.map((pc) => {
                  const spaceLive = findLiveSpace(liveStatus, pc.path)
                  const isRunning = spaceLive?.isRunning ?? false
                  const isLaunching = spaceLive?.isLaunching ?? false
                  const procCount = spaceLive?.activeProcessCount ?? 0

                  return (
                    <div
                      key={pc.path}
                      className="flex flex-wrap items-center justify-between gap-3 px-3.5 py-2.5 transition-colors hover:bg-[#FAF9F8]"
                    >
                      <div className="flex min-w-0 flex-1 items-center gap-3">
                        <span className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-md border border-[#161212]/[0.08] bg-[#FAF9F8] text-[#4a4242]">
                          <PcGlyph icon={pc.icon} className="h-4 w-4" />
                        </span>
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <button
                              type="button"
                              onClick={() => onOpenPc(pc.path)}
                              className="app-no-drag cursor-pointer truncate text-[13.5px] font-semibold text-[#161212] hover:text-[#713131]"
                            >
                              {pc.name}
                            </button>
                            {isRunning ? (
                              <span className="inline-flex items-center gap-1 rounded bg-emerald-500/12 px-1.5 py-0.5 text-[11px] font-medium text-emerald-800 tabular-nums">
                                <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                                Running · {procCount} {procCount === 1 ? 'proc' : 'procs'}
                              </span>
                            ) : isLaunching ? (
                              <span className="inline-flex items-center gap-1 rounded bg-amber-500/12 px-1.5 py-0.5 text-[11px] font-medium text-amber-800">
                                Starting...
                              </span>
                            ) : (
                              <span className="rounded bg-[#161212]/[0.05] px-1.5 py-0.5 text-[11px] font-medium text-[#5e5454]">
                                Idle
                              </span>
                            )}
                          </div>
                          <div className="mt-0.5 truncate text-[11.5px] text-[#5e5454]">
                            {pc.windowsVersion} · {pc.graphicsBackend}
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
                          className="app-no-drag cursor-pointer rounded-md border border-[#161212]/[0.1] bg-white px-2.5 py-1 text-[12px] font-medium text-[#161212] hover:bg-[#FAF9F8]"
                        >
                          Open
                        </button>
                        <button
                          type="button"
                          onClick={() => void onOpenFolder(pc.path)}
                          className="app-no-drag cursor-pointer rounded-md border border-[#161212]/[0.1] bg-white px-2.5 py-1 text-[12px] font-medium text-[#5e5454] hover:bg-[#FAF9F8] hover:text-[#161212]"
                        >
                          Finder
                        </button>
                        {isRunning && (
                          <button
                            type="button"
                            onClick={() => void onStopSpace(pc.path)}
                            className="app-no-drag cursor-pointer rounded-md border border-red-500/30 bg-white px-2.5 py-1 text-[12px] font-medium text-red-700 hover:bg-red-50"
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
            <div className="rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-5 py-6 text-center">
              <p className="text-[13px] font-medium text-[#161212]">No Spaces created yet</p>
              <p className="mt-1 text-[12px] text-[#5e5454]">
                Create a Space to install Windows launchers or run standalone executables.
              </p>
              <button
                type="button"
                onClick={onOpenCreatePc}
                className="app-no-drag mt-3 inline-flex cursor-pointer items-center gap-1.5 rounded-md bg-[#713131] px-3.5 py-1.5 text-[12.5px] font-medium text-white hover:bg-[#5E2828]"
              >
                <PlusIcon className="h-3.5 w-3.5" />
                <span>Create Space</span>
              </button>
            </div>
          )}
        </section>

        {launchers.length > 0 && (
          <section aria-label="Launchers">
            <h2 className="pb-2 text-[14px] font-semibold text-[#161212]">Launchers</h2>
            <div className="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-3">
              {launchers.map((launcher) => {
                const actionId = `launcher:${launcher.id}`
                const isBusy = launchingId === actionId
                const spaceLive = launcher.bottlePath
                  ? findLiveSpace(liveStatus, launcher.bottlePath)
                  : null
                const isSteamRunning =
                  launcher.id === 'steam' && Boolean(liveStatus?.steamRunning)
                const exeName = launcher.executablePath
                  ? launcher.executablePath.split(/[/\\]/).pop()?.toLowerCase()
                  : null
                const isLauncherRunning =
                  isSteamRunning ||
                  Boolean(
                    exeName &&
                      spaceLive?.activeProcesses.some((p) => p.toLowerCase() === exeName)
                  )

                return (
                  <div
                    key={launcher.id}
                    className={`flex items-center justify-between gap-3 rounded-lg border px-3 py-2.5 ${
                      isLauncherRunning
                        ? 'border-emerald-500/35 bg-emerald-500/[0.04]'
                        : 'border-[#161212]/[0.08] bg-[#FAF9F8]'
                    }`}
                  >
                    <div className="flex min-w-0 items-center gap-2.5">
                      <LauncherBrandImage
                        id={launcher.id}
                        className="h-7 w-7 shrink-0 rounded-md"
                      />
                      <div className="min-w-0">
                        <div className="flex items-center gap-1.5">
                          <span className="truncate text-[13px] font-medium text-[#161212]">
                            {launcher.name}
                          </span>
                          {isLauncherRunning && (
                            <span className="inline-flex items-center gap-1 rounded bg-emerald-500/15 px-1.5 py-0.5 text-[10px] font-semibold text-emerald-800">
                              <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                              Running
                            </span>
                          )}
                        </div>
                        <div className="truncate text-[11px] text-[#5e5454]">
                          {launcher.installed
                            ? launcher.bottleName ?? 'Installed'
                            : 'Not installed'}
                        </div>
                      </div>
                    </div>

                    <div className="flex shrink-0 items-center gap-1.5">
                      <button
                        type="button"
                        disabled={isBusy}
                        onClick={() =>
                          launcher.installed
                            ? onOpenLauncher(launcher)
                            : onSetupLauncher(launcher)
                        }
                        className="app-no-drag inline-flex cursor-pointer items-center gap-1 rounded-md border border-[#161212]/[0.1] bg-white px-2.5 py-1 text-[11.5px] font-medium text-[#161212] hover:bg-[#F3EFEF] disabled:opacity-55"
                      >
                        {isBusy && <SpinnerIcon className="h-3 w-3" />}
                        <span>
                          {isBusy
                            ? 'Opening'
                            : launcher.installed
                              ? isLauncherRunning
                                ? 'Show'
                                : 'Open'
                              : 'Set Up'}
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
                          className="app-no-drag cursor-pointer rounded-md border border-red-500/30 bg-white px-2 py-1 text-[11.5px] font-medium text-red-700 hover:bg-red-50"
                        >
                          Stop
                        </button>
                      )}
                    </div>
                  </div>
                )
              })}
            </div>
          </section>
        )}

        <section aria-label="Games">
          <div className="flex items-center justify-between pb-2">
            <h2 className="text-[14px] font-semibold text-[#161212]">
              {favoriteGames.length > 0 ? 'Pinned & Recent Games' : 'Games'}
            </h2>
            <button
              type="button"
              onClick={onOpenLibrary}
              className="app-no-drag cursor-pointer text-[12px] font-medium text-[#713131] hover:underline"
            >
              View All ({allGames.length})
            </button>
          </div>

          {visibleGames.length > 0 ? (
            <div className="overflow-hidden rounded-lg border border-[#161212]/[0.08] bg-white">
              <div className="divide-y divide-[#161212]/[0.06]">
                {visibleGames.map((game) => {
                  const thumb = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                  const isLaunchingGame = launchingId === game.id
                  const spaceLive = findLiveSpace(liveStatus, game.bottlePath)
                  const gameRunning = isGameLikelyRunning(game, spaceLive)

                  return (
                    <div
                      key={game.id}
                      className="flex items-center justify-between gap-3 px-3.5 py-2 transition-colors hover:bg-[#FAF9F8]"
                    >
                      <button
                        type="button"
                        onClick={() => onOpenGame(game.id)}
                        className="app-no-drag flex min-w-0 flex-1 cursor-pointer items-center gap-3 text-left"
                      >
                        {thumb ? (
                          <img
                            src={thumb}
                            alt=""
                            aria-hidden="true"
                            className="h-9 w-9 shrink-0 rounded object-cover ring-1 ring-black/10"
                          />
                        ) : (
                          <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded bg-[#F3EFEF] text-[#5e5454]">
                            <GameControllerIcon className="h-4 w-4" />
                          </span>
                        )}
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <span className="truncate text-[13px] font-medium text-[#161212]">
                              {game.name}
                            </span>
                            {gameRunning && (
                              <span className="inline-flex items-center gap-1 rounded bg-emerald-500/15 px-1.5 py-0.5 text-[10.5px] font-semibold text-emerald-800">
                                <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                                Running
                              </span>
                            )}
                          </div>
                          <div className="mt-0.5 truncate text-[11.5px] text-[#5e5454]">
                            {game.bottleName} · {formatPlaytimeCompact(game.totalPlaytimeSeconds)} ·{' '}
                            {formatLastPlayedCompact(game.lastPlayedIso)}
                          </div>
                        </div>
                      </button>

                      <div className="flex shrink-0 items-center gap-1.5">
                        {gameRunning ? (
                          <button
                            type="button"
                            onClick={() => void onStopSpace(game.bottlePath)}
                            className="app-no-drag cursor-pointer rounded-md border border-red-500/30 bg-white px-2.5 py-1 text-[12px] font-medium text-red-700 hover:bg-red-50"
                          >
                            Stop
                          </button>
                        ) : (
                          <button
                            type="button"
                            disabled={isLaunchingGame}
                            onClick={() => onPlayGame(game)}
                            className="app-no-drag inline-flex cursor-pointer items-center gap-1 rounded-md bg-[#713131] px-2.5 py-1 text-[12px] font-medium text-white hover:bg-[#5E2828] disabled:opacity-55"
                          >
                            {isLaunchingGame ? (
                              <SpinnerIcon className="h-3 w-3" />
                            ) : (
                              <PlayTriangleIcon className="h-2.5 w-2.5" />
                            )}
                            <span>{isLaunchingGame ? 'Starting' : 'Play'}</span>
                          </button>
                        )}
                      </div>
                    </div>
                  )
                })}
              </div>
            </div>
          ) : (
            <div className="rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-4 py-5 text-[12.5px] text-[#5e5454]">
              {isLoading
                ? 'Scanning Spaces for installed games...'
                : 'No games detected yet. Install a game in a Space or pin an executable.'}
            </div>
          )}
        </section>
      </div>
    </main>
  )
}
