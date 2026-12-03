export type SidebarDestination =
  | { kind: 'home' }
  | { kind: 'library' }
  | { kind: 'game'; gameId: string }
  | { kind: 'pc'; path: string }
  | { kind: 'tools' }
  | { kind: 'settings' }

export interface NavigationHistoryState {
  entries: SidebarDestination[]
  index: number
}

const MAX_HISTORY_ENTRIES = 50

export function destinationsEqual(a: SidebarDestination, b: SidebarDestination): boolean {
  if (a.kind !== b.kind) {
    return false
  }
  if (a.kind === 'game' && b.kind === 'game') {
    return a.gameId === b.gameId
  }
  if (a.kind === 'pc' && b.kind === 'pc') {
    return a.path === b.path
  }
  return true
}

export function createNavigationHistory(
  initial: SidebarDestination = { kind: 'home' }
): NavigationHistoryState {
  return {
    entries: [initial],
    index: 0
  }
}

export function currentDestination(state: NavigationHistoryState): SidebarDestination {
  return state.entries[state.index] ?? state.entries[0] ?? { kind: 'home' }
}

export function canGoBack(state: NavigationHistoryState): boolean {
  return state.index > 0
}

export function canGoForward(state: NavigationHistoryState): boolean {
  return state.index < state.entries.length - 1
}

export function pushDestination(
  state: NavigationHistoryState,
  next: SidebarDestination
): NavigationHistoryState {
  const current = currentDestination(state)
  if (destinationsEqual(current, next)) {
    return state
  }
  const truncated = state.entries.slice(0, state.index + 1)
  const combined = [...truncated, next]
  const trimmed =
    combined.length > MAX_HISTORY_ENTRIES
      ? combined.slice(combined.length - MAX_HISTORY_ENTRIES)
      : combined
  return {
    entries: trimmed,
    index: trimmed.length - 1
  }
}

export function goBack(state: NavigationHistoryState): NavigationHistoryState {
  if (!canGoBack(state)) {
    return state
  }
  return {
    entries: state.entries,
    index: state.index - 1
  }
}

export function goForward(state: NavigationHistoryState): NavigationHistoryState {
  if (!canGoForward(state)) {
    return state
  }
  return {
    entries: state.entries,
    index: state.index + 1
  }
}
