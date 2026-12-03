import type {
  BottleSummary,
  HomeGameItem,
  HomeLauncherItem,
  LiveStatusSummary,
  ThemePreference
} from '../../../shared/ipc'
import { findLiveSpace, isGameLikelyRunning } from './liveStatus.ts'
import type { SidebarDestination } from './navigationHistory.ts'

export type CommandPaletteGroup = 'Games' | 'Spaces' | 'Launchers' | 'Navigation' | 'Actions'
export type ToolsTabId = 'logs' | 'diagnostics' | 'troubleshooter' | 'gamedb'

export type CommandPaletteAction =
  | { kind: 'navigate'; destination: SidebarDestination; toolsTab?: ToolsTabId }
  | { kind: 'play-game'; game: HomeGameItem }
  | { kind: 'stop-space'; bottlePath: string }
  | { kind: 'stop-all-spaces' }
  | { kind: 'open-launcher'; launcher: HomeLauncherItem }
  | { kind: 'setup-launcher'; launcher: HomeLauncherItem }
  | { kind: 'create-space' }
  | { kind: 'refresh-status' }
  | { kind: 'toggle-sidebar' }
  | { kind: 'set-theme'; preference: ThemePreference }

export interface CommandPaletteItem {
  id: string
  group: CommandPaletteGroup
  title: string
  subtitle: string
  badge?: string
  keywords: string[]
  action: CommandPaletteAction
}

export interface BuildCommandPaletteInput {
  games: HomeGameItem[]
  pcs: BottleSummary[]
  launchers: HomeLauncherItem[]
  liveStatus: LiveStatusSummary | null
  isSidebarCollapsed: boolean
}

export function buildCommandPaletteItems({
  games,
  pcs,
  launchers,
  liveStatus,
  isSidebarCollapsed
}: BuildCommandPaletteInput): CommandPaletteItem[] {
  const items: CommandPaletteItem[] = []
  const totalRunningSpaces = liveStatus?.totalRunningSpaces ?? 0

  for (const game of games) {
    const spaceLive = findLiveSpace(liveStatus, game.bottlePath)
    const running = isGameLikelyRunning(game, spaceLive, games)
    items.push({
      id: `game:open:${game.id}`,
      group: 'Games',
      title: game.name,
      subtitle: `${game.bottleName} · Open game page`,
      badge: running ? 'Running' : undefined,
      keywords: [game.name, game.bottleName, game.launchKind, 'game', 'details'],
      action: { kind: 'navigate', destination: { kind: 'game', gameId: game.id } }
    })

    items.push({
      id: `game:run:${game.id}`,
      group: 'Games',
      title: running ? `Stop ${game.name}` : `Play ${game.name}`,
      subtitle: running ? `Stop processes in ${game.bottleName}` : `Launch from ${game.bottleName}`,
      badge: running ? 'Stop' : 'Play',
      keywords: [game.name, game.bottleName, running ? 'stop' : 'play', 'launch'],
      action: running
        ? { kind: 'stop-space', bottlePath: game.bottlePath }
        : { kind: 'play-game', game }
    })
  }

  for (const pc of pcs) {
    const spaceLive = findLiveSpace(liveStatus, pc.path)
    const isRunning = spaceLive?.isRunning ?? false
    items.push({
      id: `space:open:${pc.path}`,
      group: 'Spaces',
      title: pc.name,
      subtitle: `${pc.windowsVersion} · ${pc.graphicsBackend}`,
      badge: isRunning ? 'Running' : undefined,
      keywords: [pc.name, pc.windowsVersion, pc.graphicsBackend, 'space', 'bottle', 'container'],
      action: { kind: 'navigate', destination: { kind: 'pc', path: pc.path } }
    })

    if (isRunning) {
      items.push({
        id: `space:stop:${pc.path}`,
        group: 'Spaces',
        title: `Stop ${pc.name}`,
        subtitle: `Terminate running processes in ${pc.name}`,
        badge: 'Stop',
        keywords: [pc.name, 'stop', 'kill', 'wineserver', 'space'],
        action: { kind: 'stop-space', bottlePath: pc.path }
      })
    }
  }

  for (const launcher of launchers) {
    items.push({
      id: `launcher:${launcher.id}`,
      group: 'Launchers',
      title: launcher.installed ? `Open ${launcher.name}` : `Set Up ${launcher.name}`,
      subtitle: launcher.installed ? launcher.bottleName ?? 'Installed' : 'Create a Space for launcher',
      badge: launcher.installed ? 'Open' : 'Set Up',
      keywords: [launcher.name, launcher.bottleName ?? '', 'launcher', 'store'],
      action: launcher.installed
        ? { kind: 'open-launcher', launcher }
        : { kind: 'setup-launcher', launcher }
    })
  }

  items.push(
    {
      id: 'nav:home',
      group: 'Navigation',
      title: 'Go to Overview',
      subtitle: 'Dashboard, runtime summary, and live activity',
      badge: '⌘1',
      keywords: ['overview', 'home', 'dashboard'],
      action: { kind: 'navigate', destination: { kind: 'home' } }
    },
    {
      id: 'nav:library',
      group: 'Navigation',
      title: 'Go to Library',
      subtitle: 'All installed Windows games and filters',
      badge: '⌘2',
      keywords: ['library', 'games', 'catalog'],
      action: { kind: 'navigate', destination: { kind: 'library' } }
    },
    {
      id: 'nav:tools:logs',
      group: 'Navigation',
      title: 'Tools: Console Logs',
      subtitle: 'Inspect Wine stdout/stderr logs and search lines',
      badge: '⌘3',
      keywords: ['tools', 'console', 'logs', 'wine'],
      action: { kind: 'navigate', destination: { kind: 'tools' }, toolsTab: 'logs' }
    },
    {
      id: 'nav:tools:diagnostics',
      group: 'Navigation',
      title: 'Tools: Diagnostics',
      subtitle: 'Classify Wine crashes and export stability reports',
      keywords: ['tools', 'diagnostics', 'crash', 'report'],
      action: { kind: 'navigate', destination: { kind: 'tools' }, toolsTab: 'diagnostics' }
    },
    {
      id: 'nav:tools:troubleshooter',
      group: 'Navigation',
      title: 'Tools: Troubleshooter',
      subtitle: 'Run automated Wine checks and reversible fixes',
      keywords: ['tools', 'troubleshooter', 'fix', 'repair'],
      action: { kind: 'navigate', destination: { kind: 'tools' }, toolsTab: 'troubleshooter' }
    },
    {
      id: 'nav:tools:gamedb',
      group: 'Navigation',
      title: 'Tools: Game Database',
      subtitle: 'Browse and apply verified GameDB compatibility presets',
      keywords: ['tools', 'gamedb', 'database', 'presets'],
      action: { kind: 'navigate', destination: { kind: 'tools' }, toolsTab: 'gamedb' }
    },
    {
      id: 'nav:settings',
      group: 'Navigation',
      title: 'Go to Settings',
      subtitle: 'General, Gaming, Graphics & Engine, Storage, Updates',
      badge: '⌘,',
      keywords: ['settings', 'preferences', 'engine', 'updates', 'theme'],
      action: { kind: 'navigate', destination: { kind: 'settings' } }
    }
  )

  items.push(
    {
      id: 'action:create-space',
      group: 'Actions',
      title: 'Create Space',
      subtitle: 'Create a new isolated Windows container',
      badge: '⌘N',
      keywords: ['create', 'space', 'bottle', 'new'],
      action: { kind: 'create-space' }
    },
    {
      id: 'action:refresh-status',
      group: 'Actions',
      title: 'Refresh Status',
      subtitle: 'Reload Spaces, games, and live process telemetry',
      badge: '⌘R',
      keywords: ['refresh', 'reload', 'sync', 'status'],
      action: { kind: 'refresh-status' }
    },
    {
      id: 'action:toggle-sidebar',
      group: 'Actions',
      title: isSidebarCollapsed ? 'Show Sidebar' : 'Hide Sidebar',
      subtitle: 'Toggle the left navigation sidebar',
      badge: '⌘\\',
      keywords: ['sidebar', 'collapse', 'expand', 'toggle'],
      action: { kind: 'toggle-sidebar' }
    },
    {
      id: 'action:theme-dark',
      group: 'Actions',
      title: 'Switch to Dark Theme',
      subtitle: 'Use dark appearance across Gmac',
      keywords: ['theme', 'dark', 'appearance', 'mode'],
      action: { kind: 'set-theme', preference: 'dark' }
    },
    {
      id: 'action:theme-light',
      group: 'Actions',
      title: 'Switch to Light Theme',
      subtitle: 'Use light appearance across Gmac',
      keywords: ['theme', 'light', 'appearance', 'mode'],
      action: { kind: 'set-theme', preference: 'light' }
    },
    {
      id: 'action:theme-system',
      group: 'Actions',
      title: 'Follow System Theme',
      subtitle: 'Match macOS light or dark appearance',
      keywords: ['theme', 'system', 'auto', 'appearance'],
      action: { kind: 'set-theme', preference: 'system' }
    }
  )

  if (totalRunningSpaces > 0) {
    items.push({
      id: 'action:stop-all',
      group: 'Actions',
      title: 'Stop All Running Spaces',
      subtitle: `Stop ${totalRunningSpaces} active ${totalRunningSpaces === 1 ? 'Space' : 'Spaces'}`,
      badge: 'Stop',
      keywords: ['stop', 'all', 'kill', 'wineserver'],
      action: { kind: 'stop-all-spaces' }
    })
  }

  return items
}

function scoreItem(item: CommandPaletteItem, query: string): number | null {
  const titleLower = item.title.toLowerCase()
  const subtitleLower = item.subtitle.toLowerCase()
  if (titleLower === query) {
    return 100
  }
  if (titleLower.startsWith(query)) {
    return 85
  }
  const titleWordMatch = titleLower
    .split(/\s+/)
    .some((word) => word.startsWith(query))
  if (titleWordMatch) {
    return 75
  }
  if (titleLower.includes(query)) {
    return 60
  }
  if (item.keywords.some((kw) => kw.toLowerCase().startsWith(query))) {
    return 45
  }
  if (subtitleLower.includes(query) || item.keywords.some((kw) => kw.toLowerCase().includes(query))) {
    return 30
  }
  return null
}

export function filterCommandPaletteItems(
  items: CommandPaletteItem[],
  rawQuery: string
): CommandPaletteItem[] {
  const query = rawQuery.trim().toLowerCase()
  if (!query) {
    return items
  }

  const scored: Array<{ item: CommandPaletteItem; score: number; index: number }> = []
  items.forEach((item, index) => {
    const score = scoreItem(item, query)
    if (score !== null) {
      scored.push({ item, score, index })
    }
  })

  scored.sort((lhs, rhs) => {
    if (rhs.score !== lhs.score) {
      return rhs.score - lhs.score
    }
    return lhs.index - rhs.index
  })

  return scored.map((entry) => entry.item)
}
