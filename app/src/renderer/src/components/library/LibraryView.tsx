import { useMemo, useState } from 'react'
import type { HomeGameItem, LiveStatusSummary } from '../../../../shared/ipc'
import { GameControllerIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { PlayTriangleIcon, PlusIcon, SearchIcon } from '../icons/SidebarIcons'
import {
  findLiveSpace,
  formatLastPlayedCompact,
  formatPlaytimeCompact,
  isGameLikelyRunning
} from '../../utils/liveStatus'

interface LibraryViewProps {
  games: HomeGameItem[]
  liveStatus: LiveStatusSummary | null
  launchingId: string | null
  errorMessage: string | null
  onSelectGame: (gameId: string) => void
  onPlayGame: (game: HomeGameItem) => void
  onStopSpace: (path: string) => Promise<void>
  onOpenCreatePc: () => void
}

type LibrarySortMode = 'alphabetical' | 'recent' | 'hours'
type LibraryLayoutMode = 'list' | 'grid'

function compareByRecent(lhs: HomeGameItem, rhs: HomeGameItem): number {
  const leftMs = lhs.lastPlayedIso ? Date.parse(lhs.lastPlayedIso) : Number.NaN
  const rightMs = rhs.lastPlayedIso ? Date.parse(rhs.lastPlayedIso) : Number.NaN
  const leftValid = !Number.isNaN(leftMs)
  const rightValid = !Number.isNaN(rightMs)

  if (leftValid && rightValid && leftMs !== rightMs) {
    return rightMs - leftMs
  }
  if (leftValid !== rightValid) {
    return leftValid ? -1 : 1
  }
  if (lhs.totalPlaytimeSeconds !== rhs.totalPlaytimeSeconds) {
    return rhs.totalPlaytimeSeconds - lhs.totalPlaytimeSeconds
  }
  return lhs.name.localeCompare(rhs.name)
}

export function LibraryView({
  games,
  liveStatus,
  launchingId,
  errorMessage,
  onSelectGame,
  onPlayGame,
  onStopSpace,
  onOpenCreatePc
}: LibraryViewProps) {
  const [sortMode, setSortMode] = useState<LibrarySortMode>('alphabetical')
  const [layoutMode, setLayoutMode] = useState<LibraryLayoutMode>('list')
  const [searchQuery, setSearchQuery] = useState('')

  const filteredAndSortedGames = useMemo(() => {
    const query = searchQuery.trim().toLowerCase()
    const filtered = query
      ? games.filter(
          (game) =>
            game.name.toLowerCase().includes(query) ||
            game.bottleName.toLowerCase().includes(query)
        )
      : [...games]

    switch (sortMode) {
      case 'recent':
        return filtered.sort(compareByRecent)
      case 'hours':
        return filtered.sort((lhs, rhs) => {
          if (lhs.totalPlaytimeSeconds !== rhs.totalPlaytimeSeconds) {
            return rhs.totalPlaytimeSeconds - lhs.totalPlaytimeSeconds
          }
          return lhs.name.localeCompare(rhs.name)
        })
      case 'alphabetical':
      default:
        return filtered.sort((lhs, rhs) => lhs.name.localeCompare(rhs.name))
    }
  }, [games, searchQuery, sortMode])

  return (
    <div className="flex-1 overflow-y-auto bg-white">
      <div className="mx-auto w-full max-w-[1080px] px-6 pt-5 pb-12">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h1 className="text-[22px] font-semibold tracking-[-0.025em] text-[#161212]">
              Library
            </h1>
            <p className="mt-0.5 text-[12px] text-[#5e5454]">
              {games.length} {games.length === 1 ? 'game' : 'games'} across your Spaces
            </p>
          </div>
        </div>

        {errorMessage && (
          <div
            role="alert"
            className="mt-4 rounded-md border border-red-500/20 bg-red-50/90 px-4 py-2 text-[12.5px] text-red-700"
          >
            {errorMessage}
          </div>
        )}

        {games.length === 0 ? (
          <div className="mt-5 flex flex-col items-start justify-between gap-4 rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] p-5 sm:flex-row sm:items-center">
            <div>
              <h2 className="text-[15px] font-semibold text-[#161212]">
                Your game library is empty
              </h2>
              <p className="mt-1 text-[12.5px] text-[#5e5454]">
                Create a Space and install a launcher or Windows executable to see your games here.
              </p>
            </div>
            <button
              type="button"
              onClick={onOpenCreatePc}
              className="app-no-drag inline-flex shrink-0 cursor-pointer items-center gap-1.5 rounded-md bg-[#713131] px-4 py-1.5 text-[12.5px] font-medium text-white transition-colors hover:bg-[#5E2828]"
            >
              <PlusIcon className="h-3.5 w-3.5" />
              <span>Create a Space</span>
            </button>
          </div>
        ) : (
          <section aria-label="All games" className="mt-4">
            <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
              <div className="flex flex-wrap items-center gap-3">
                <div className="inline-flex rounded-md border border-[#161212]/[0.08] bg-[#FAF9F8] p-0.5">
                  {(
                    [
                      { id: 'alphabetical', label: 'A–Z' },
                      { id: 'recent', label: 'Recent' },
                      { id: 'hours', label: 'Hours' }
                    ] as const
                  ).map((option) => (
                    <button
                      key={option.id}
                      type="button"
                      aria-pressed={sortMode === option.id}
                      onClick={() => setSortMode(option.id)}
                      className={`app-no-drag cursor-pointer rounded px-2.5 py-1 text-[12px] font-medium transition-colors ${
                        sortMode === option.id
                          ? 'bg-white text-[#161212] ring-1 ring-[#161212]/[0.08]'
                          : 'text-[#5e5454] hover:text-[#161212]'
                      }`}
                    >
                      {option.label}
                    </button>
                  ))}
                </div>

                <div
                  role="group"
                  aria-label="View mode"
                  className="inline-flex rounded-md border border-[#161212]/[0.08] bg-[#FAF9F8] p-0.5"
                >
                  {(
                    [
                      { id: 'list', label: 'List' },
                      { id: 'grid', label: 'Grid' }
                    ] as const
                  ).map((option) => (
                    <button
                      key={option.id}
                      type="button"
                      aria-pressed={layoutMode === option.id}
                      onClick={() => setLayoutMode(option.id)}
                      className={`app-no-drag cursor-pointer rounded px-2.5 py-1 text-[12px] font-medium transition-colors ${
                        layoutMode === option.id
                          ? 'bg-white text-[#161212] ring-1 ring-[#161212]/[0.08]'
                          : 'text-[#5e5454] hover:text-[#161212]'
                      }`}
                    >
                      {option.label}
                    </button>
                  ))}
                </div>
              </div>

              <label className="relative flex items-center">
                <SearchIcon className="pointer-events-none absolute left-2.5 h-3.5 w-3.5 text-[#5e5454]/75" />
                <input
                  type="search"
                  value={searchQuery}
                  onChange={(event) => setSearchQuery(event.target.value)}
                  placeholder="Search games or Spaces..."
                  aria-label="Search games"
                  className="app-no-drag w-56 rounded-md border border-[#161212]/[0.1] bg-[#FAF9F8] py-1.5 pr-3 pl-8 text-[12.5px] text-[#161212] placeholder:text-[#5e5454]/65 focus:bg-white focus:outline-2 focus:outline-[#713131]/40"
                />
              </label>
            </div>

            {filteredAndSortedGames.length === 0 ? (
              <div className="rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8] px-5 py-8 text-center text-[12.5px] text-[#5e5454]">
                No games match your search.
              </div>
            ) : layoutMode === 'list' ? (
              <div className="overflow-hidden rounded-lg border border-[#161212]/[0.08] bg-white">
                <div className="grid grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_90px_100px_110px] items-center gap-3 border-b border-[#161212]/[0.08] bg-[#FAF9F8] px-3.5 py-2 text-[11px] font-semibold tracking-[0.04em] text-[#5e5454] uppercase">
                  <span>Game</span>
                  <span className="hidden sm:block">Space</span>
                  <span className="hidden md:block">Playtime</span>
                  <span className="hidden md:block">Last Played</span>
                  <span className="text-right">Action</span>
                </div>
                <div className="divide-y divide-[#161212]/[0.06]">
                  {filteredAndSortedGames.map((game) => {
                    const coverSrc = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                    const isLaunching = launchingId === game.id
                    const gameRunning = isGameLikelyRunning(
                      game,
                      findLiveSpace(liveStatus, game.bottlePath)
                    )

                    return (
                      <div
                        key={game.id}
                        className="grid grid-cols-[minmax(0,2.2fr)_110px] items-center gap-3 px-3.5 py-2 transition-colors hover:bg-[#FAF9F8] sm:grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_110px] md:grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_90px_100px_110px]"
                      >
                        <button
                          type="button"
                          onClick={() => onSelectGame(game.id)}
                          className="app-no-drag flex min-w-0 cursor-pointer items-center gap-2.5 text-left"
                        >
                          {coverSrc ? (
                            <img
                              src={coverSrc}
                              alt=""
                              aria-hidden="true"
                              className="h-8 w-8 shrink-0 rounded object-cover ring-1 ring-black/10"
                            />
                          ) : (
                            <span className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded bg-[#F3EFEF] text-[#5e5454]">
                              <GameControllerIcon className="h-4 w-4" />
                            </span>
                          )}
                          <div className="min-w-0">
                            <div className="flex items-center gap-2">
                              <span className="truncate text-[13px] font-medium text-[#161212]">
                                {game.name}
                              </span>
                              {gameRunning && (
                                <span className="inline-flex shrink-0 items-center gap-1 rounded bg-emerald-500/15 px-1.5 py-0.5 text-[10.5px] font-semibold text-emerald-800">
                                  <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                                  Running
                                </span>
                              )}
                            </div>
                          </div>
                        </button>

                        <span className="hidden truncate text-[12px] text-[#5e5454] sm:block">
                          {game.bottleName}
                        </span>
                        <span className="hidden text-[12px] text-[#5e5454] tabular-nums md:block">
                          {formatPlaytimeCompact(game.totalPlaytimeSeconds)}
                        </span>
                        <span className="hidden text-[12px] text-[#5e5454] md:block">
                          {formatLastPlayedCompact(game.lastPlayedIso)}
                        </span>

                        <div className="flex justify-end">
                          {gameRunning ? (
                            <button
                              type="button"
                              onClick={() => void onStopSpace(game.bottlePath)}
                              className="app-no-drag cursor-pointer rounded-md border border-red-500/30 bg-white px-2.5 py-1 text-[11.5px] font-medium text-red-700 hover:bg-red-50"
                            >
                              Stop
                            </button>
                          ) : (
                            <button
                              type="button"
                              disabled={isLaunching}
                              onClick={() => onPlayGame(game)}
                              className="app-no-drag inline-flex cursor-pointer items-center gap-1 rounded-md bg-[#713131] px-2.5 py-1 text-[11.5px] font-medium text-white hover:bg-[#5E2828] disabled:opacity-55"
                            >
                              {isLaunching ? (
                                <SpinnerIcon className="h-3 w-3" />
                              ) : (
                                <PlayTriangleIcon className="h-2.5 w-2.5" />
                              )}
                              <span>{isLaunching ? 'Starting' : 'Play'}</span>
                            </button>
                          )}
                        </div>
                      </div>
                    )
                  })}
                </div>
              </div>
            ) : (
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5">
                {filteredAndSortedGames.map((game) => {
                  const coverSrc = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                  const isLaunching = launchingId === game.id
                  const gameRunning = isGameLikelyRunning(
                    game,
                    findLiveSpace(liveStatus, game.bottlePath)
                  )
                  return (
                    <div
                      key={game.id}
                      className="flex flex-col overflow-hidden rounded-lg border border-[#161212]/[0.08] bg-[#FAF9F8]"
                    >
                      <button
                        type="button"
                        onClick={() => onSelectGame(game.id)}
                        className="app-no-drag relative aspect-[3/4] w-full cursor-pointer overflow-hidden bg-[#1C1515] text-left"
                      >
                        {coverSrc ? (
                          <img
                            src={coverSrc}
                            alt={game.name}
                            className="h-full w-full object-cover"
                          />
                        ) : (
                          <div className="flex h-full w-full flex-col items-center justify-center gap-2 bg-[#2B1B1B] p-3 text-center text-white">
                            <GameControllerIcon className="h-7 w-7 text-white/40" />
                            <span className="line-clamp-2 text-[12.5px] font-semibold">
                              {game.name}
                            </span>
                          </div>
                        )}
                        {gameRunning && (
                          <span className="absolute top-2 left-2 inline-flex items-center gap-1 rounded bg-emerald-950/85 px-1.5 py-0.5 text-[10.5px] font-semibold text-emerald-300">
                            <span className="h-1.5 w-1.5 rounded-full bg-emerald-400" />
                            Running
                          </span>
                        )}
                      </button>

                      <div className="flex flex-1 flex-col justify-between gap-2 p-2.5">
                        <div className="min-w-0">
                          <button
                            type="button"
                            onClick={() => onSelectGame(game.id)}
                            className="app-no-drag block w-full cursor-pointer truncate text-left text-[12.5px] font-semibold text-[#161212] hover:text-[#713131]"
                          >
                            {game.name}
                          </button>
                          <div className="mt-0.5 truncate text-[11px] text-[#5e5454]">
                            {game.bottleName} · {formatPlaytimeCompact(game.totalPlaytimeSeconds)}
                          </div>
                        </div>

                        {gameRunning ? (
                          <button
                            type="button"
                            onClick={() => void onStopSpace(game.bottlePath)}
                            className="app-no-drag w-full cursor-pointer rounded-md border border-red-500/30 bg-white px-2.5 py-1 text-[11.5px] font-medium text-red-700 hover:bg-red-50"
                          >
                            Stop
                          </button>
                        ) : (
                          <button
                            type="button"
                            disabled={isLaunching}
                            onClick={() => onPlayGame(game)}
                            className="app-no-drag inline-flex w-full cursor-pointer items-center justify-center gap-1 rounded-md bg-[#713131] px-2.5 py-1 text-[11.5px] font-medium text-white hover:bg-[#5E2828] disabled:opacity-55"
                          >
                            {isLaunching ? (
                              <SpinnerIcon className="h-3 w-3" />
                            ) : (
                              <PlayTriangleIcon className="h-2.5 w-2.5" />
                            )}
                            <span>{isLaunching ? 'Starting' : 'Play'}</span>
                          </button>
                        )}
                      </div>
                    </div>
                  )
                })}
              </div>
            )}
          </section>
        )}
      </div>
    </div>
  )
}
