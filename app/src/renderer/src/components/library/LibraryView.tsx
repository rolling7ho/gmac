import { memo, useMemo, useState } from 'react'
import type { BottleSummary, HomeGameItem, LiveStatusSummary } from '../../../../shared/ipc'
import {
  filterAndSortLibraryGames,
  findLiveSpace,
  formatLastPlayedCompact,
  formatPlaytimeCompact,
  isGameLikelyRunning,
  type LibraryFilterMode,
  type LibraryLayoutMode,
  type LibrarySortMode,
  type LiveStatusIndex
} from '../../utils/liveStatus'
import { GameControllerIcon, SpinnerIcon } from '../icons/OnboardingIcons'
import { HeartIcon, PlayTriangleIcon, PlusIcon, SearchIcon } from '../icons/SidebarIcons'

interface LibraryViewProps {
  games: HomeGameItem[]
  pcs: BottleSummary[]
  favoriteGameIds: string[]
  liveStatus: LiveStatusSummary | null
  liveStatusIndex?: LiveStatusIndex | null
  launchingId: string | null
  errorMessage: string | null
  onSelectGame: (gameId: string) => void
  onPlayGame: (game: HomeGameItem) => void
  onStopSpace: (path: string) => Promise<void>
  onToggleFavorite: (gameId: string) => void
  onOpenCreatePc: () => void
}

const SORT_STORAGE_KEY = 'gmac.library.sortMode'
const LAYOUT_STORAGE_KEY = 'gmac.library.layoutMode'

function loadSortMode(): LibrarySortMode {
  try {
    const raw = window.localStorage.getItem(SORT_STORAGE_KEY)
    if (raw === 'alphabetical' || raw === 'recent' || raw === 'hours') {
      return raw
    }
  } catch {
    // Ignore storage errors.
  }
  return 'alphabetical'
}

function loadLayoutMode(): LibraryLayoutMode {
  try {
    const raw = window.localStorage.getItem(LAYOUT_STORAGE_KEY)
    if (raw === 'list' || raw === 'grid') {
      return raw
    }
  } catch {
    // Ignore storage errors.
  }
  return 'grid'
}

export const LibraryView = memo(function LibraryView({
  games,
  pcs,
  favoriteGameIds,
  liveStatus,
  liveStatusIndex,
  launchingId,
  errorMessage,
  onSelectGame,
  onPlayGame,
  onStopSpace,
  onToggleFavorite,
  onOpenCreatePc
}: LibraryViewProps) {
  const [sortMode, setSortMode] = useState<LibrarySortMode>(loadSortMode)
  const [layoutMode, setLayoutMode] = useState<LibraryLayoutMode>(loadLayoutMode)
  const [filterMode, setFilterMode] = useState<LibraryFilterMode>('all')
  const [spaceFilter, setSpaceFilter] = useState<string>('all')
  const [searchQuery, setSearchQuery] = useState('')

  const handleSortChange = (next: LibrarySortMode) => {
    setSortMode(next)
    try {
      window.localStorage.setItem(SORT_STORAGE_KEY, next)
    } catch {
      // Ignore storage errors.
    }
  }

  const handleLayoutChange = (next: LibraryLayoutMode) => {
    setLayoutMode(next)
    try {
      window.localStorage.setItem(LAYOUT_STORAGE_KEY, next)
    } catch {
      // Ignore storage errors.
    }
  }

  const favoriteSet = useMemo(() => new Set(favoriteGameIds), [favoriteGameIds])

  const filteredAndSortedGames = useMemo(
    () =>
      filterAndSortLibraryGames({
        games,
        searchQuery,
        sortMode,
        filterMode,
        spaceFilter,
        favoriteGameIds,
        liveStatus,
        liveStatusIndex
      }),
    [games, searchQuery, sortMode, filterMode, spaceFilter, favoriteGameIds, liveStatus, liveStatusIndex]
  )

  return (
    <div className="flex-1 overflow-y-auto bg-[var(--g-page)]">
      <div className="mx-auto w-full max-w-[1060px] px-6 pt-6 pb-14">
        <div className="flex flex-wrap items-baseline justify-between gap-3">
          <div className="flex items-baseline gap-3">
            <h1 className="gm-display text-[26px] font-semibold text-[var(--ink)]">Library</h1>
            <span className="text-[12.5px] text-[var(--muted)] tabular-nums">
              {games.length} {games.length === 1 ? 'game' : 'games'}
            </span>
          </div>

          <label className="relative flex items-center">
            <SearchIcon className="pointer-events-none absolute left-3 h-3.5 w-3.5 text-[var(--muted)]" />
            <input
              type="search"
              value={searchQuery}
              onChange={(event) => setSearchQuery(event.target.value)}
              placeholder="Search games or Spaces..."
              aria-label="Search games"
              className="app-no-drag gm-input w-64 rounded-full py-1.5 pr-3.5 pl-8.5 text-[12.5px]"
            />
          </label>
        </div>

        {errorMessage && (
          <div
            role="alert"
            className="mt-4 rounded-[var(--r-md)] border px-4 py-2.5 text-[12.5px] font-medium"
            style={{
              backgroundColor: 'var(--danger-bg)',
              borderColor: 'var(--danger-border)',
              color: 'var(--danger)'
            }}
          >
            {errorMessage}
          </div>
        )}

        {games.length === 0 ? (
          <div className="gm-card mt-5 flex flex-col items-start justify-between gap-4 rounded-[var(--r-xl)] p-6 sm:flex-row sm:items-center">
            <div>
              <h2 className="text-[15px] font-semibold text-[var(--ink)]">
                Your game library is empty
              </h2>
              <p className="mt-1 text-[13px] text-[var(--muted)]">
                Create a Space and install a launcher or Windows executable to see your games here.
              </p>
            </div>
            <button
              type="button"
              onClick={onOpenCreatePc}
              className="app-no-drag gm-btn-primary shrink-0 rounded-full px-4 py-2 text-[12.5px]"
            >
              <PlusIcon className="h-3.5 w-3.5" />
              <span>Create a Space</span>
            </button>
          </div>
        ) : (
          <section aria-label="All games" className="mt-5">
            <div className="mb-5 flex flex-wrap items-center justify-between gap-2.5">
              <div className="flex flex-wrap items-center gap-2">
                <div role="group" aria-label="Filter games" className="gm-segmented">
                  {(
                    [
                      { id: 'all', label: 'All' },
                      { id: 'favorites', label: 'Favorites' },
                      { id: 'running', label: 'Running' }
                    ] as const
                  ).map((option) => (
                    <button
                      key={option.id}
                      type="button"
                      aria-pressed={filterMode === option.id}
                      onClick={() => setFilterMode(option.id)}
                      className="app-no-drag gm-segmented-btn"
                    >
                      {option.label}
                    </button>
                  ))}
                </div>

                {pcs.length > 1 && (
                  <select
                    aria-label="Filter by Space"
                    value={spaceFilter}
                    onChange={(event) => setSpaceFilter(event.target.value)}
                    className="app-no-drag gm-select cursor-pointer px-2.5 py-1.5 text-[12px] font-medium"
                  >
                    <option value="all">All Spaces</option>
                    {pcs.map((pc) => (
                      <option key={pc.path} value={pc.path}>
                        {pc.name}
                      </option>
                    ))}
                  </select>
                )}
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <div role="group" aria-label="Sort games" className="gm-segmented">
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
                      onClick={() => handleSortChange(option.id)}
                      className="app-no-drag gm-segmented-btn"
                    >
                      {option.label}
                    </button>
                  ))}
                </div>

                <div role="group" aria-label="View mode" className="gm-segmented">
                  <button
                    type="button"
                    aria-label="Grid view"
                    title="Grid view"
                    aria-pressed={layoutMode === 'grid'}
                    onClick={() => handleLayoutChange('grid')}
                    className="app-no-drag gm-segmented-btn inline-flex items-center justify-center px-2"
                  >
                    <svg viewBox="0 0 16 16" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true">
                      <rect x="2" y="2" width="5" height="5" rx="1" />
                      <rect x="9" y="2" width="5" height="5" rx="1" />
                      <rect x="2" y="9" width="5" height="5" rx="1" />
                      <rect x="9" y="9" width="5" height="5" rx="1" />
                    </svg>
                  </button>
                  <button
                    type="button"
                    aria-label="List view"
                    title="List view"
                    aria-pressed={layoutMode === 'list'}
                    onClick={() => handleLayoutChange('list')}
                    className="app-no-drag gm-segmented-btn inline-flex items-center justify-center px-2"
                  >
                    <svg viewBox="0 0 16 16" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden="true">
                      <path d="M2.5 4h11" />
                      <path d="M2.5 8h11" />
                      <path d="M2.5 12h11" />
                    </svg>
                  </button>
                </div>
              </div>
            </div>

            {filteredAndSortedGames.length === 0 ? (
              <div className="gm-card px-5 py-8 text-center text-[13px] text-[var(--muted)]">
                No games match the current filter.
              </div>
            ) : layoutMode === 'list' ? (
              <div className="gm-card overflow-hidden">
                <div className="grid grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_90px_100px_136px] items-center gap-3 border-b border-[var(--line)] bg-[var(--g-surface-alt)] px-4 py-2.5">
                  <span className="gm-label">Game</span>
                  <span className="gm-label hidden sm:block">Space</span>
                  <span className="gm-label hidden md:block">Playtime</span>
                  <span className="gm-label hidden md:block">Last played</span>
                  <span className="gm-label text-right">Action</span>
                </div>
                <div className="divide-y divide-[var(--line)]">
                  {filteredAndSortedGames.map((game) => {
                    const coverSrc = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                    const isLaunching = launchingId === game.id
                    const isFavorite = favoriteSet.has(game.id)
                    const gameRunning = liveStatusIndex
                      ? liveStatusIndex.runningGameIds.has(game.id)
                      : isGameLikelyRunning(
                          game,
                          findLiveSpace(liveStatus, game.bottlePath),
                          games
                        )

                    return (
                      <div
                        key={game.id}
                        className="grid grid-cols-[minmax(0,2.2fr)_136px] items-center gap-3 px-4 py-2.5 transition-colors hover:bg-[var(--g-hover)] sm:grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_136px] md:grid-cols-[minmax(0,2.2fr)_minmax(0,1fr)_90px_100px_136px]"
                      >
                        <button
                          type="button"
                          onClick={() => onSelectGame(game.id)}
                          className="app-no-drag flex min-w-0 cursor-pointer items-center gap-3 text-left"
                        >
                          {coverSrc ? (
                            <img
                              src={coverSrc}
                              alt=""
                              aria-hidden="true"
                              loading="lazy"
                              decoding="async"
                              className="h-8 w-8 shrink-0 rounded-[var(--r-xs)] object-cover ring-1 ring-black/10"
                            />
                          ) : (
                            <span className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-[var(--r-xs)] bg-[var(--g-surface-alt)] text-[var(--muted)]">
                              <GameControllerIcon className="h-4 w-4" />
                            </span>
                          )}
                          <div className="min-w-0">
                            <div className="flex items-center gap-2">
                              <span className="truncate text-[13.5px] font-medium text-[var(--ink)]">
                                {game.name}
                              </span>
                              {gameRunning && (
                                <span
                                  className="inline-flex shrink-0 items-center gap-1 rounded-[var(--r-xs)] px-1.5 py-0.5 text-[10.5px] font-medium"
                                  style={{ backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }}
                                >
                                  <span
                                    className="h-1.5 w-1.5 rounded-full"
                                    style={{ backgroundColor: 'var(--ok)' }}
                                  />
                                  Running
                                </span>
                              )}
                            </div>
                          </div>
                        </button>

                        <span className="hidden truncate text-[12.5px] text-[var(--muted)] sm:block">
                          {game.bottleName}
                        </span>
                        <span className="hidden text-[12.5px] text-[var(--muted)] tabular-nums md:block">
                          {formatPlaytimeCompact(game.totalPlaytimeSeconds)}
                        </span>
                        <span className="hidden text-[12.5px] text-[var(--muted)] md:block">
                          {formatLastPlayedCompact(game.lastPlayedIso)}
                        </span>

                        <div className="flex items-center justify-end gap-1.5">
                          <button
                            type="button"
                            aria-label={
                              isFavorite
                                ? `Remove ${game.name} from favorites`
                                : `Add ${game.name} to favorites`
                            }
                            aria-pressed={isFavorite}
                            onClick={() => onToggleFavorite(game.id)}
                            className="app-no-drag inline-flex h-7 w-7 cursor-pointer items-center justify-center rounded-[var(--r-xs)] border transition-colors"
                            style={
                              isFavorite
                                ? {
                                    borderColor: 'var(--accent-border)',
                                    backgroundColor: 'var(--accent-soft)',
                                    color: 'var(--accent-ink)'
                                  }
                                : {
                                    borderColor: 'var(--line)',
                                    backgroundColor: 'var(--g-surface)',
                                    color: 'var(--muted)'
                                  }
                            }
                          >
                            <HeartIcon className="h-3.5 w-3.5" filled={isFavorite} />
                          </button>
                          {gameRunning ? (
                            <button
                              type="button"
                              onClick={() => void onStopSpace(game.bottlePath)}
                              className="app-no-drag gm-btn-danger px-2.5 py-1 text-[12px]"
                            >
                              Stop
                            </button>
                          ) : (
                            <button
                              type="button"
                              disabled={isLaunching}
                              onClick={() => onPlayGame(game)}
                              className="app-no-drag gm-btn-primary px-2.5 py-1 text-[12px]"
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
              <div className="grid grid-cols-2 gap-3.5 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5">
                {filteredAndSortedGames.map((game) => {
                  const coverSrc = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                  const isLaunching = launchingId === game.id
                  const isFavorite = favoriteSet.has(game.id)
                  const gameRunning = liveStatusIndex
                    ? liveStatusIndex.runningGameIds.has(game.id)
                    : isGameLikelyRunning(
                        game,
                        findLiveSpace(liveStatus, game.bottlePath),
                        games
                      )
                  return (
                    <div
                      key={game.id}
                      className="gm-card-link group flex flex-col overflow-hidden"
                    >
                      <div className="relative aspect-[3/4] w-full overflow-hidden bg-[#141418]">
                        <button
                          type="button"
                          onClick={() => onSelectGame(game.id)}
                          className="app-no-drag absolute inset-0 block h-full w-full cursor-pointer text-left"
                        >
                          {coverSrc ? (
                            <img
                              src={coverSrc}
                              alt={game.name}
                              loading="lazy"
                              decoding="async"
                              className="gm-media-zoom h-full w-full object-cover"
                            />
                          ) : (
                            <div className="flex h-full w-full flex-col items-center justify-center gap-2 bg-[#1c1c21] p-3 text-center text-white">
                              <GameControllerIcon className="h-7 w-7 text-white/40" />
                              <span className="line-clamp-2 text-[12.5px] font-semibold">
                                {game.name}
                              </span>
                            </div>
                          )}
                          <div className="pointer-events-none absolute inset-x-0 bottom-0 h-16 bg-gradient-to-t from-black/55 to-transparent" />
                        </button>
                        {gameRunning && (
                          <span
                            className="pointer-events-none absolute top-2.5 left-2.5 inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[10.5px] font-semibold backdrop-blur-sm"
                            style={{ backgroundColor: 'rgba(10, 26, 20, 0.85)', color: '#6ee7b7' }}
                          >
                            <span className="gm-live-dot h-1.5 w-1.5 rounded-full bg-emerald-400" />
                            Running
                          </span>
                        )}
                        <button
                          type="button"
                          aria-label={
                            isFavorite
                              ? `Remove ${game.name} from favorites`
                              : `Add ${game.name} to favorites`
                          }
                          aria-pressed={isFavorite}
                          onClick={() => onToggleFavorite(game.id)}
                          className="app-no-drag absolute top-2.5 right-2.5 inline-flex h-7 w-7 cursor-pointer items-center justify-center rounded-full border backdrop-blur-sm transition-all"
                          style={
                            isFavorite
                              ? {
                                  borderColor: 'var(--accent)',
                                  backgroundColor: 'var(--accent)',
                                  color: '#ffffff'
                                }
                              : {
                                  borderColor: 'rgba(255,255,255,0.22)',
                                  backgroundColor: 'rgba(18,16,16,0.58)',
                                  color: 'rgba(255,255,255,0.88)'
                                }
                          }
                        >
                          <HeartIcon className="h-3.5 w-3.5" filled={isFavorite} />
                        </button>
                      </div>

                      <div className="flex flex-1 flex-col justify-between gap-2.5 p-3">
                        <div className="min-w-0">
                          <button
                            type="button"
                            onClick={() => onSelectGame(game.id)}
                            className="app-no-drag block w-full cursor-pointer truncate text-left text-[13px] font-semibold text-[var(--ink)] transition-colors hover:text-[var(--accent-ink)]"
                          >
                            {game.name}
                          </button>
                          <div className="mt-0.5 truncate text-[11.5px] text-[var(--muted)]">
                            {game.bottleName} &middot; {formatPlaytimeCompact(game.totalPlaytimeSeconds)}
                          </div>
                        </div>

                        {gameRunning ? (
                          <button
                            type="button"
                            onClick={() => void onStopSpace(game.bottlePath)}
                            className="app-no-drag gm-btn-danger w-full px-2.5 py-1.5 text-[12px]"
                          >
                            Stop
                          </button>
                        ) : (
                          <button
                            type="button"
                            disabled={isLaunching}
                            onClick={() => onPlayGame(game)}
                            className="app-no-drag gm-btn-secondary w-full px-2.5 py-1.5 text-[12px] hover:border-[var(--accent-border)] hover:text-[var(--accent-ink)]"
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
})
