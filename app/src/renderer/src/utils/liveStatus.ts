import type {
  HomeGameItem,
  LiveStatusSummary,
  SpaceLiveStatus
} from '../../../shared/ipc'

const NON_GAME_WINE_IMAGES = new Set([
  'steam.exe',
  'steamwebhelper.exe',
  'steamservice.exe',
  'gameoverlayui.exe',
  'steamerrorreporter.exe',
  'crashhandler.exe',
  'services.exe',
  'winedevice.exe',
  'plugplay.exe',
  'svchost.exe',
  'rpcss.exe',
  'explorer.exe',
  'conhost.exe',
  'tabtip.exe',
  'start.exe',
  'winemenubuilder.exe',
  'wineboot.exe',
  'rundll32.exe',
  'msiexec.exe'
])

export type LibrarySortMode = 'alphabetical' | 'recent' | 'hours'
export type LibraryLayoutMode = 'list' | 'grid'
export type LibraryFilterMode = 'all' | 'favorites' | 'running'

export function findLiveSpace(
  liveStatus: LiveStatusSummary | null | undefined,
  bottlePath: string
): SpaceLiveStatus | null {
  if (!liveStatus) {
    return null
  }
  const normalizedTarget = normalizeBottlePath(bottlePath)
  return (
    liveStatus.spaces.find((space) => normalizeBottlePath(space.bottlePath) === normalizedTarget) ??
    null
  )
}

function executableFilenameLower(programPath: string | null | undefined): string | null {
  if (!programPath) {
    return null
  }
  const name = programPath.split(/[/\\]/).pop()?.trim().toLowerCase()
  return name || null
}

function normalizeTokenText(value: string): string {
  return value
    .replace(/([a-zA-Z])(\d)/g, '$1 $2')
    .replace(/(\d)([a-zA-Z])/g, '$1 $2')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
}

function gameMatchesProcessStem(gameName: string, processExe: string): boolean {
  const stem = normalizeTokenText(processExe.replace(/\.exe$/i, ''))
  const normalizedGame = normalizeTokenText(gameName)
  if (!stem || !normalizedGame || stem.length < 3) {
    return false
  }
  const compactGame = normalizedGame.replace(/\s+/g, '')
  const compactStem = stem.replace(/\s+/g, '')
  if (compactGame.includes(compactStem) || compactStem.includes(compactGame)) {
    return true
  }
  const gameWords = new Set(normalizedGame.split(/\s+/).filter((word) => word.length >= 3))
  const stemWords = stem.split(/\s+/).filter((word) => word.length >= 3)
  return stemWords.some((word) => gameWords.has(word))
}

export function isGameLikelyRunning(
  game: HomeGameItem,
  spaceStatus: SpaceLiveStatus | null | undefined,
  gamesInSameSpace?: HomeGameItem[]
): boolean {
  if (!spaceStatus || !spaceStatus.isRunning) {
    return false
  }

  const exeName = executableFilenameLower(game.programPath)
  if (exeName) {
    return spaceStatus.activeProcesses.some((proc) => proc.toLowerCase() === exeName)
  }

  if (game.launchKind !== 'steam') {
    return false
  }

  const nonInfraProcesses = spaceStatus.activeProcesses.filter(
    (proc) => !NON_GAME_WINE_IMAGES.has(proc.toLowerCase())
  )
  if (nonInfraProcesses.length === 0) {
    return false
  }

  const siblingGames = gamesInSameSpace?.filter(
    (entry) => normalizeBottlePath(entry.bottlePath) === normalizeBottlePath(game.bottlePath)
  )

  if (siblingGames && siblingGames.length > 1) {
    const claimedExes = new Set(
      siblingGames
        .map((entry) => executableFilenameLower(entry.programPath))
        .filter((name): name is string => name !== null)
    )
    const unclaimedProcesses = nonInfraProcesses.filter(
      (proc) => !claimedExes.has(proc.toLowerCase())
    )
    if (unclaimedProcesses.length === 0) {
      return false
    }

    if (unclaimedProcesses.some((proc) => gameMatchesProcessStem(game.name, proc))) {
      return true
    }

    const steamGamesWithoutPath = siblingGames.filter(
      (entry) => entry.launchKind === 'steam' && !executableFilenameLower(entry.programPath)
    )
    return steamGamesWithoutPath.length === 1 && steamGamesWithoutPath[0]?.id === game.id
  }

  return true
}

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

export interface FilterLibraryGamesOptions {
  games: HomeGameItem[]
  searchQuery: string
  sortMode: LibrarySortMode
  filterMode: LibraryFilterMode
  spaceFilter: string
  favoriteGameIds: string[]
  liveStatus: LiveStatusSummary | null
}

export function filterAndSortLibraryGames({
  games,
  searchQuery,
  sortMode,
  filterMode,
  spaceFilter,
  favoriteGameIds,
  liveStatus
}: FilterLibraryGamesOptions): HomeGameItem[] {
  const query = searchQuery.trim().toLowerCase()
  const favoriteSet = new Set(favoriteGameIds)
  const normalizedSpaceFilter = spaceFilter === 'all' ? 'all' : normalizeBottlePath(spaceFilter)

  const filtered = games.filter((game) => {
    if (
      normalizedSpaceFilter !== 'all' &&
      normalizeBottlePath(game.bottlePath) !== normalizedSpaceFilter
    ) {
      return false
    }
    if (filterMode === 'favorites' && !favoriteSet.has(game.id)) {
      return false
    }
    if (
      filterMode === 'running' &&
      !isGameLikelyRunning(game, findLiveSpace(liveStatus, game.bottlePath), games)
    ) {
      return false
    }
    if (
      query &&
      !game.name.toLowerCase().includes(query) &&
      !game.bottleName.toLowerCase().includes(query)
    ) {
      return false
    }
    return true
  })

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
}

export function formatBytesCompact(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 B'
  }
  const gb = bytes / 1_073_741_824
  if (gb >= 1) {
    return `${gb.toFixed(gb >= 100 ? 0 : 1)} GB`
  }
  const mb = bytes / 1_048_576
  if (mb >= 1) {
    return `${mb.toFixed(mb >= 100 ? 0 : 1)} MB`
  }
  const kb = bytes / 1_024
  return `${Math.max(1, Math.round(kb))} KB`
}

export function formatPlaytimeCompact(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '0m'
  }
  if (seconds < 3_600) {
    return `${Math.max(1, Math.round(seconds / 60))}m`
  }
  const hours = seconds / 3_600
  return `${hours.toFixed(hours >= 100 ? 0 : 1)}h`
}

export function formatLastPlayedCompact(iso: string | null | undefined): string {
  if (!iso) {
    return 'Never'
  }
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) {
    return 'Unknown'
  }
  const diffDays = Math.floor((Date.now() - date.getTime()) / 86_400_000)
  if (diffDays <= 0) {
    return 'Today'
  }
  if (diffDays === 1) {
    return 'Yesterday'
  }
  if (diffDays < 30) {
    return `${diffDays}d ago`
  }
  return date.toLocaleDateString()
}

function normalizeBottlePath(path: string): string {
  return path.replace(/\/+$/, '')
}
