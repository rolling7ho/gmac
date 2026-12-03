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

export interface LiveStatusIndex {
  spacesByPath: Map<string, SpaceLiveStatus>
  runningGameIds: Set<string>
}

export function buildLiveStatusIndex(
  liveStatus: LiveStatusSummary | null | undefined,
  games: HomeGameItem[]
): LiveStatusIndex {
  const spacesByPath = new Map<string, SpaceLiveStatus>()
  const runningGameIds = new Set<string>()
  if (!liveStatus) {
    return { spacesByPath, runningGameIds }
  }

  for (const space of liveStatus.spaces) {
    spacesByPath.set(normalizeBottlePath(space.bottlePath), space)
  }

  const gamesByBottle = new Map<string, HomeGameItem[]>()
  for (const game of games) {
    const key = normalizeBottlePath(game.bottlePath)
    let bucket = gamesByBottle.get(key)
    if (!bucket) {
      bucket = []
      gamesByBottle.set(key, bucket)
    }
    bucket.push(game)
  }

  for (const [bottlePath, siblingGames] of gamesByBottle) {
    const spaceStatus = spacesByPath.get(bottlePath)
    if (!spaceStatus || !spaceStatus.isRunning) {
      continue
    }

    const activeLower = new Set<string>()
    const nonInfraProcesses: string[] = []
    for (const proc of spaceStatus.activeProcesses) {
      const lower = proc.toLowerCase()
      activeLower.add(lower)
      if (!NON_GAME_WINE_IMAGES.has(lower)) {
        nonInfraProcesses.push(proc)
      }
    }

    let claimedExes: Set<string> | null = null
    let unclaimedProcesses: string[] | null = null
    let steamWithoutPathCount = 0
    if (siblingGames.length > 1) {
      claimedExes = new Set<string>()
      for (const entry of siblingGames) {
        const exe = executableFilenameLower(entry.programPath)
        if (exe) {
          claimedExes.add(exe)
        } else if (entry.launchKind === 'steam') {
          steamWithoutPathCount += 1
        }
      }
      unclaimedProcesses = nonInfraProcesses.filter((proc) => !claimedExes!.has(proc.toLowerCase()))
    }

    for (const game of siblingGames) {
      const exeName = executableFilenameLower(game.programPath)
      if (exeName) {
        if (activeLower.has(exeName)) {
          runningGameIds.add(game.id)
        }
        continue
      }

      if (game.launchKind !== 'steam' || nonInfraProcesses.length === 0) {
        continue
      }

      if (siblingGames.length > 1) {
        if (!unclaimedProcesses || unclaimedProcesses.length === 0) {
          continue
        }
        if (
          unclaimedProcesses.some((proc) => gameMatchesProcessStem(game.name, proc)) ||
          steamWithoutPathCount === 1
        ) {
          runningGameIds.add(game.id)
        }
      } else {
        runningGameIds.add(game.id)
      }
    }
  }

  return { spacesByPath, runningGameIds }
}

export function findLiveSpaceFromIndex(
  index: LiveStatusIndex | null | undefined,
  bottlePath: string
): SpaceLiveStatus | null {
  if (!index) {
    return null
  }
  return index.spacesByPath.get(normalizeBottlePath(bottlePath)) ?? null
}

export function liveStatusEquals(
  lhs: LiveStatusSummary | null,
  rhs: LiveStatusSummary | null
): boolean {
  if (lhs === rhs) {
    return true
  }
  if (!lhs || !rhs) {
    return false
  }
  if (
    lhs.steamRunning !== rhs.steamRunning ||
    lhs.steamUiReady !== rhs.steamUiReady ||
    lhs.totalRunningSpaces !== rhs.totalRunningSpaces ||
    lhs.totalActiveProcesses !== rhs.totalActiveProcesses ||
    lhs.spaces.length !== rhs.spaces.length ||
    lhs.downloads.length !== rhs.downloads.length
  ) {
    return false
  }
  for (let i = 0; i < lhs.spaces.length; i++) {
    const a = lhs.spaces[i]
    const b = rhs.spaces[i]
    if (
      a.name !== b.name ||
      a.bottlePath !== b.bottlePath ||
      a.isRunning !== b.isRunning ||
      a.activeProcessCount !== b.activeProcessCount ||
      a.isLaunching !== b.isLaunching ||
      a.isPrewarming !== b.isPrewarming ||
      a.activeProcesses.length !== b.activeProcesses.length
    ) {
      return false
    }
    for (let j = 0; j < a.activeProcesses.length; j++) {
      if (a.activeProcesses[j] !== b.activeProcesses[j]) {
        return false
      }
    }
  }
  for (let i = 0; i < lhs.downloads.length; i++) {
    const a = lhs.downloads[i]
    const b = rhs.downloads[i]
    if (
      a.bottleName !== b.bottleName ||
      a.bottlePath !== b.bottlePath ||
      a.appId !== b.appId ||
      a.name !== b.name ||
      a.bytesDownloaded !== b.bytesDownloaded ||
      a.bytesToDownload !== b.bytesToDownload ||
      a.progress !== b.progress ||
      a.isPaused !== b.isPaused
    ) {
      return false
    }
  }
  return true
}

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
  liveStatusIndex?: LiveStatusIndex | null
}

export function filterAndSortLibraryGames({
  games,
  searchQuery,
  sortMode,
  filterMode,
  spaceFilter,
  favoriteGameIds,
  liveStatus,
  liveStatusIndex
}: FilterLibraryGamesOptions): HomeGameItem[] {
  const query = searchQuery.trim().toLowerCase()
  const favoriteSet = new Set(favoriteGameIds)
  const normalizedSpaceFilter = spaceFilter === 'all' ? 'all' : normalizeBottlePath(spaceFilter)
  const resolvedIndex =
    liveStatusIndex ?? (filterMode === 'running' ? buildLiveStatusIndex(liveStatus, games) : null)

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
    if (filterMode === 'running' && !resolvedIndex?.runningGameIds.has(game.id)) {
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
    return `${gb >= 99.95 ? Math.round(gb) : gb.toFixed(1)} GB`
  }
  const mb = bytes / 1_048_576
  if (mb >= 1) {
    if (mb >= 1023.95) {
      return '1.0 GB'
    }
    return `${mb >= 99.95 ? Math.round(mb) : mb.toFixed(1)} MB`
  }
  const kbRounded = Math.max(1, Math.round(bytes / 1_024))
  if (kbRounded >= 1_024) {
    return '1.0 MB'
  }
  return `${kbRounded} KB`
}

export function formatPlaytimeCompact(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '0m'
  }
  if (seconds < 3_600) {
    const mins = Math.max(1, Math.round(seconds / 60))
    if (mins >= 60) {
      return '1.0h'
    }
    return `${mins}m`
  }
  const hours = seconds / 3_600
  return `${hours >= 99.95 ? Math.round(hours) : hours.toFixed(1)}h`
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
