import type {
  HomeGameItem,
  LiveStatusSummary,
  SpaceLiveStatus
} from '../../../shared/ipc'

const LAUNCHER_HELPER_IMAGES = new Set([
  'steam.exe',
  'steamwebhelper.exe',
  'steamservice.exe',
  'gameoverlayui.exe'
])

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

export function isGameLikelyRunning(
  game: HomeGameItem,
  spaceStatus: SpaceLiveStatus | null | undefined
): boolean {
  if (!spaceStatus || !spaceStatus.isRunning) {
    return false
  }
  if (game.launchKind === 'program' && game.programPath) {
    const exeName = game.programPath.split(/[/\\]/).pop()?.toLowerCase()
    if (!exeName) {
      return false
    }
    return spaceStatus.activeProcesses.some((proc) => proc.toLowerCase() === exeName)
  }
  if (game.launchKind === 'steam') {
    return spaceStatus.activeProcesses.some(
      (proc) => !LAUNCHER_HELPER_IMAGES.has(proc.toLowerCase())
    )
  }
  return false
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
