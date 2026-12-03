import {
  Suspense,
  lazy,
  useEffect,
  useMemo,
  useRef,
  useState,
  type DragEvent,
  type KeyboardEvent,
  type MouseEvent,
  type PointerEvent
} from 'react'
import type { BottleSummary, HomeGameItem, LiveStatusSummary } from '../../../../shared/ipc'
import { findLiveSpace, isGameLikelyRunning } from '../../utils/liveStatus'
import { GmacWordmark } from '../GmacWordmark'
import { GameControllerIcon } from '../icons/OnboardingIcons'
import { PcGlyph, type PcIconId } from '../icons/PcIcons'
import {
  ChevronDownIcon,
  HomeIcon,
  LibraryGridIcon,
  PlusIcon,
  SettingsGearIcon
} from '../icons/SidebarIcons'

const PcContextMenu = lazy(() =>
  import('./PcModals').then((m) => ({ default: m.PcContextMenu }))
)

export const DEFAULT_SIDEBAR_WIDTH = 232
export const MIN_SIDEBAR_WIDTH = 180
export const MAX_SIDEBAR_WIDTH = 340
export const COLLAPSE_THRESHOLD = 148
export const SIDEBAR_EXPAND_EASING = '380ms cubic-bezier(0.19, 1, 0.22, 1)'
export const SIDEBAR_COLLAPSE_EASING = '320ms cubic-bezier(0.22, 1, 0.36, 1)'

export type SidebarDestination =
  | { kind: 'home' }
  | { kind: 'library' }
  | { kind: 'game'; gameId: string }
  | { kind: 'pc'; path: string }
  | { kind: 'tools' }
  | { kind: 'settings' }

interface SidebarProps {
  activeDestination: SidebarDestination
  pcs: BottleSummary[]
  games: HomeGameItem[]
  liveStatus: LiveStatusSummary | null
  width: number
  isCollapsed: boolean
  isResizing: boolean
  onSelect: (destination: SidebarDestination) => void
  onResizeStart: (event: PointerEvent<HTMLDivElement>) => void
  onOpenCreatePc: () => void
  onRenamePc: (path: string, newName: string) => Promise<void>
  onRequestDeletePc: (pc: BottleSummary) => void
  onRequestChangeIcon: (pc: BottleSummary) => void
  onSelectPcIcon: (pc: BottleSummary, icon: PcIconId) => Promise<void>
  onReorderPcs: (orderedPaths: string[]) => Promise<void>
  onStopSpace: (path: string) => Promise<void>
  onStopAllSpaces: () => Promise<void>
}

interface ContextMenuState {
  id: number
  pc: BottleSummary
  x: number
  y: number
}

interface DropTargetState {
  path: string
  position: 'before' | 'after'
}

const NAV_BUTTON_BASE =
  'app-no-drag flex w-full cursor-pointer items-center gap-2 rounded-md px-2.5 py-1.5 text-left text-[13px] transition-colors focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[#713131]/60'

function navButtonClass(isActive: boolean, muted = false): string {
  if (isActive) {
    return `${NAV_BUTTON_BASE} bg-[#713131]/[0.09] font-medium text-[#713131]`
  }
  return `${NAV_BUTTON_BASE} font-normal text-[#4a4242] hover:bg-[#161212]/[0.05] hover:text-[#713131]${
    muted ? ' opacity-55' : ''
  }`
}

function computeReorderedPaths(
  pcs: BottleSummary[],
  draggedPath: string,
  targetPath: string,
  position: 'before' | 'after'
): string[] | null {
  const paths = pcs.map((pc) => pc.path)
  const fromIndex = paths.indexOf(draggedPath)
  const targetIndex = paths.indexOf(targetPath)
  if (fromIndex === -1 || targetIndex === -1 || draggedPath === targetPath) {
    return null
  }

  const next = paths.filter((entry) => entry !== draggedPath)
  const adjustedTarget = next.indexOf(targetPath)
  const insertAt = position === 'before' ? adjustedTarget : adjustedTarget + 1
  next.splice(insertAt, 0, draggedPath)

  const unchanged = next.every((entry, idx) => entry === paths[idx])
  return unchanged ? null : next
}

export function Sidebar({
  activeDestination,
  pcs,
  games,
  liveStatus,
  width,
  isCollapsed,
  isResizing,
  onSelect,
  onResizeStart,
  onOpenCreatePc,
  onRenamePc,
  onRequestDeletePc,
  onRequestChangeIcon,
  onSelectPcIcon,
  onReorderPcs,
  onStopSpace,
  onStopAllSpaces
}: SidebarProps) {
  const [isLibraryExpanded, setIsLibraryExpanded] = useState(true)
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null)
  const [renamingPath, setRenamingPath] = useState<string | null>(null)
  const [renameDraft, setRenameDraft] = useState('')
  const [draggedPath, setDraggedPath] = useState<string | null>(null)
  const [dropTarget, setDropTarget] = useState<DropTargetState | null>(null)
  const renameInputRef = useRef<HTMLInputElement>(null)
  const contextMenuSeqRef = useRef(0)

  const sortedGames = useMemo(
    () => [...games].sort((a, b) => a.name.localeCompare(b.name)),
    [games]
  )

  useEffect(() => {
    if (!renamingPath) {
      return
    }
    requestAnimationFrame(() => {
      renameInputRef.current?.focus()
      renameInputRef.current?.select()
    })
  }, [renamingPath])

  const isHomeActive = activeDestination.kind === 'home'
  const isLibraryActive = activeDestination.kind === 'library'
  const isToolsActive = activeDestination.kind === 'tools'
  const isSettingsActive = activeDestination.kind === 'settings'
  const panelTiming = isCollapsed ? SIDEBAR_COLLAPSE_EASING : SIDEBAR_EXPAND_EASING

  const startInlineRename = (pc: BottleSummary) => {
    setRenamingPath(pc.path)
    setRenameDraft(pc.name)
  }

  const commitInlineRename = async (pc: BottleSummary) => {
    const trimmed = renameDraft.trim()
    setRenamingPath(null)
    if (!trimmed || trimmed === pc.name) {
      return
    }
    await onRenamePc(pc.path, trimmed)
  }

  const handleRenameKeyDown = (event: KeyboardEvent<HTMLInputElement>, pc: BottleSummary) => {
    if (event.key === 'Enter') {
      event.preventDefault()
      void commitInlineRename(pc)
    } else if (event.key === 'Escape') {
      event.preventDefault()
      setRenamingPath(null)
    }
  }

  const handlePcContextMenu = (event: MouseEvent<HTMLButtonElement>, pc: BottleSummary) => {
    event.preventDefault()
    event.stopPropagation()
    contextMenuSeqRef.current += 1
    setContextMenu({
      id: contextMenuSeqRef.current,
      pc,
      x: event.clientX,
      y: event.clientY
    })
  }

  const handleDragStart = (event: DragEvent<HTMLDivElement>, path: string) => {
    if (renamingPath === path) {
      event.preventDefault()
      return
    }
    setDraggedPath(path)
    event.dataTransfer.effectAllowed = 'move'
    event.dataTransfer.setData('text/plain', path)
  }

  const handleDragOverRow = (event: DragEvent<HTMLDivElement>, targetPath: string) => {
    if (!draggedPath || draggedPath === targetPath) {
      return
    }
    event.preventDefault()
    event.dataTransfer.dropEffect = 'move'
    const rect = event.currentTarget.getBoundingClientRect()
    const position: 'before' | 'after' =
      event.clientY - rect.top < rect.height / 2 ? 'before' : 'after'

    setDropTarget((current) =>
      current?.path === targetPath && current.position === position
        ? current
        : { path: targetPath, position }
    )
  }

  const handleDropOnRow = (event: DragEvent<HTMLDivElement>, targetPath: string) => {
    event.preventDefault()
    const sourcePath = draggedPath ?? event.dataTransfer.getData('text/plain')
    const position =
      dropTarget?.path === targetPath
        ? dropTarget.position
        : event.clientY - event.currentTarget.getBoundingClientRect().top <
            event.currentTarget.getBoundingClientRect().height / 2
          ? 'before'
          : 'after'

    setDraggedPath(null)
    setDropTarget(null)

    if (!sourcePath) {
      return
    }
    const nextOrder = computeReorderedPaths(pcs, sourcePath, targetPath, position)
    if (nextOrder) {
      void onReorderPcs(nextOrder)
    }
  }

  const clearDragState = () => {
    setDraggedPath(null)
    setDropTarget(null)
  }

  return (
    <div
      className="relative h-full shrink-0"
      style={{
        width: isCollapsed ? 0 : width,
        willChange: isResizing ? 'auto' : 'width',
        transition: isResizing ? 'none' : `width ${panelTiming}`
      }}
    >
      <div className="h-full w-full overflow-hidden">
        <aside
          aria-label="Main navigation"
          aria-hidden={isCollapsed}
          className={`flex h-full flex-col border-r border-[#161212]/[0.08] bg-[#F8F7F7] ${
            isCollapsed ? 'pointer-events-none opacity-0' : 'opacity-100'
          }`}
          style={{
            width,
            transform: isCollapsed ? 'translate3d(-28px, 0, 0)' : 'translate3d(0, 0, 0)',
            willChange: isResizing ? 'auto' : 'transform, opacity',
            transition: isResizing
              ? 'none'
              : isCollapsed
                ? `opacity 170ms ease-in, transform ${SIDEBAR_COLLAPSE_EASING}`
                : `opacity 260ms ease-out 55ms, transform ${SIDEBAR_EXPAND_EASING}`
          }}
        >
          <div className="app-drag flex items-center px-3.5 pt-10 pb-3">
            <GmacWordmark className="h-[22px] w-auto shrink-0" />
          </div>

          <div className="flex min-h-0 flex-1 flex-col overflow-y-auto px-2.5">
            <nav className="space-y-0.5">
              <button
                type="button"
                aria-current={isHomeActive ? 'page' : undefined}
                onClick={() => onSelect({ kind: 'home' })}
                className={navButtonClass(isHomeActive)}
              >
                <HomeIcon className="h-[17px] w-[17px] shrink-0" />
                <span>Home</span>
              </button>

              <div>
                <div
                  className={`flex items-center rounded-lg transition-colors ${
                    isLibraryActive
                      ? 'bg-[#713131]/[0.09] text-[#713131]'
                      : 'text-[#4a4242] hover:bg-[#161212]/[0.05] hover:text-[#713131]'
                  }`}
                >
                  <button
                    type="button"
                    aria-current={isLibraryActive ? 'page' : undefined}
                    onClick={() => onSelect({ kind: 'library' })}
                    className={`app-no-drag flex min-w-0 flex-1 cursor-pointer items-center gap-2.5 rounded-l-lg py-2 pr-1 pl-2.5 text-left text-[13.5px] focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[#713131]/60 ${
                      isLibraryActive ? 'font-medium' : 'font-normal'
                    }`}
                  >
                    <LibraryGridIcon className="h-[17px] w-[17px] shrink-0" />
                    <span className="truncate">Library</span>
                    {sortedGames.length > 0 && (
                      <span
                        className={`ml-auto text-[11px] tabular-nums ${
                          isLibraryActive ? 'text-[#713131]/75' : 'text-[#5e5454]/70'
                        }`}
                      >
                        {sortedGames.length}
                      </span>
                    )}
                  </button>

                  <button
                    type="button"
                    aria-expanded={isLibraryExpanded}
                    aria-label="Toggle library games"
                    onClick={() => setIsLibraryExpanded((expanded) => !expanded)}
                    className="app-no-drag inline-flex h-[32px] w-[28px] shrink-0 cursor-pointer items-center justify-center rounded-r-lg opacity-75 transition-opacity hover:opacity-100 focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[#713131]/60"
                  >
                    <ChevronDownIcon
                      className={`h-3.5 w-3.5 transition-transform duration-200 ${
                        isLibraryExpanded ? 'rotate-0' : '-rotate-90'
                      }`}
                    />
                  </button>
                </div>

                <div
                  className={`grid transition-[grid-template-rows,opacity] duration-200 ease-out ${
                    isLibraryExpanded
                      ? 'grid-rows-[1fr] opacity-100'
                      : 'pointer-events-none grid-rows-[0fr] opacity-0'
                  }`}
                >
                  <div className="overflow-hidden">
                    <div className="mt-0.5 ml-[18px] space-y-0.5 border-l border-[#161212]/[0.08] py-0.5 pl-2">
                      {sortedGames.length > 0 ? (
                        sortedGames.map((game) => {
                          const isGameSelected =
                            activeDestination.kind === 'game' &&
                            activeDestination.gameId === game.id
                          const thumbSrc = game.portraitArtworkDataUrl ?? game.artworkDataUrl
                          const gameRunning = isGameLikelyRunning(
                            game,
                            findLiveSpace(liveStatus, game.bottlePath)
                          )

                          return (
                            <button
                              key={game.id}
                              type="button"
                              aria-current={isGameSelected ? 'page' : undefined}
                              onClick={() => onSelect({ kind: 'game', gameId: game.id })}
                              className={`app-no-drag flex w-full cursor-pointer items-center gap-2 rounded-md px-2 py-1 text-left text-[12px] transition-colors focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[#713131]/60 ${
                                isGameSelected
                                  ? 'bg-[#713131]/[0.09] font-medium text-[#713131]'
                                  : 'font-normal text-[#4a4242] hover:bg-[#161212]/[0.05] hover:text-[#713131]'
                              }`}
                            >
                              {thumbSrc ? (
                                <img
                                  src={thumbSrc}
                                  alt=""
                                  aria-hidden="true"
                                  className="h-[16px] w-[16px] shrink-0 rounded-[3px] object-cover ring-1 ring-black/10"
                                />
                              ) : (
                                <span className="inline-flex h-[16px] w-[16px] shrink-0 items-center justify-center rounded-[3px] bg-[#161212]/[0.06] text-[#5e5454]">
                                  <GameControllerIcon className="h-3 w-3" />
                                </span>
                              )}
                              <span className="min-w-0 flex-1 truncate">{game.name}</span>
                              {gameRunning && (
                                <span
                                  title="Running"
                                  className="h-1.5 w-1.5 shrink-0 rounded-full bg-emerald-500"
                                />
                              )}
                            </button>
                          )
                        })
                      ) : (
                        <div className="px-2 py-1 text-[12px] text-[#5e5454]/75">
                          No games installed
                        </div>
                      )}
                    </div>
                  </div>
                </div>
              </div>
            </nav>

            <div className="mx-0.5 my-3 h-px shrink-0 bg-[#161212]/[0.08]" role="separator" />

            <div className="flex flex-col">
              <div className="flex items-center justify-between px-2.5 pb-1.5">
                <span className="text-[11px] font-semibold tracking-[0.04em] text-[#5e5454] uppercase">
                  Spaces
                </span>
                <button
                  type="button"
                  onClick={onOpenCreatePc}
                  aria-label="Create Space"
                  title="Create Space"
                  className="app-no-drag inline-flex h-[22px] w-[22px] cursor-pointer items-center justify-center rounded-md text-[#5e5454] transition-colors hover:bg-[#161212]/[0.06] hover:text-[#713131] focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#713131]/60"
                >
                  <PlusIcon className="h-[14px] w-[14px]" />
                </button>
              </div>

            {pcs.length > 0 ? (
              <div className="space-y-0.5">
                {pcs.map((pc) => {
                  const isSelected =
                    activeDestination.kind === 'pc' && activeDestination.path === pc.path
                  const isRenaming = renamingPath === pc.path
                  const isDragging = draggedPath === pc.path
                  const showBeforeIndicator =
                    dropTarget?.path === pc.path && dropTarget.position === 'before'
                  const showAfterIndicator =
                    dropTarget?.path === pc.path && dropTarget.position === 'after'
                  const spaceLive = findLiveSpace(liveStatus, pc.path)
                  const spaceRunning = spaceLive?.isRunning ?? false
                  const spaceLaunching = spaceLive?.isLaunching ?? false
                  const procCount = spaceLive?.activeProcessCount ?? 0

                  return (
                    <div
                      key={pc.path}
                      draggable={!isRenaming}
                      onDragStart={(event) => handleDragStart(event, pc.path)}
                      onDragOver={(event) => handleDragOverRow(event, pc.path)}
                      onDrop={(event) => handleDropOnRow(event, pc.path)}
                      onDragEnd={clearDragState}
                      className={`group/space relative ${isDragging ? 'opacity-45' : ''}`}
                    >
                      {showBeforeIndicator && (
                        <div className="pointer-events-none absolute -top-[1px] right-2 left-2 z-10 flex items-center">
                          <span className="h-1.5 w-1.5 rounded-full bg-[#713131]" />
                          <span className="h-[2px] flex-1 rounded-full bg-[#713131]" />
                        </div>
                      )}

                      {isRenaming ? (
                        <div
                          className={`${NAV_BUTTON_BASE} bg-[#713131]/[0.07] text-[#713131]`}
                        >
                          <PcGlyph icon={pc.icon} className="h-[16px] w-[16px] shrink-0" />
                          <input
                            ref={renameInputRef}
                            type="text"
                            value={renameDraft}
                            onChange={(event) => setRenameDraft(event.target.value)}
                            onBlur={() => void commitInlineRename(pc)}
                            onKeyDown={(event) => handleRenameKeyDown(event, pc)}
                            aria-label={`Rename ${pc.name}`}
                            className="w-full min-w-0 rounded border border-[#713131]/30 bg-white px-1.5 py-0.5 text-[12.5px] font-medium text-[#161212] focus:border-[#713131] focus:outline-none"
                          />
                        </div>
                      ) : (
                        <div className="flex items-center gap-0.5">
                          <button
                            type="button"
                            data-pc-context-trigger="true"
                            aria-current={isSelected ? 'page' : undefined}
                            onClick={() => onSelect({ kind: 'pc', path: pc.path })}
                            onContextMenu={(event) => handlePcContextMenu(event, pc)}
                            className={`${navButtonClass(isSelected, !pc.isAvailable)} min-w-0 flex-1`}
                          >
                            <PcGlyph icon={pc.icon} className="h-[15px] w-[15px] shrink-0" />
                            <span className="min-w-0 flex-1 truncate">{pc.name}</span>
                            {spaceRunning ? (
                              <span
                                title={`Running (${procCount} active ${procCount === 1 ? 'process' : 'processes'})`}
                                className="inline-flex shrink-0 items-center gap-1 rounded bg-emerald-500/15 px-1.5 py-0.5 text-[10.5px] font-semibold text-emerald-700 tabular-nums"
                              >
                                <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                                {procCount > 0 ? procCount : 'ON'}
                              </span>
                            ) : spaceLaunching ? (
                              <span
                                title="Starting..."
                                className="h-2 w-2 shrink-0 rounded-full bg-amber-500"
                              />
                            ) : null}
                          </button>
                          {spaceRunning && (
                            <button
                              type="button"
                              onClick={() => void onStopSpace(pc.path)}
                              aria-label={`Stop ${pc.name}`}
                              title={`Stop ${pc.name}`}
                              className="app-no-drag hidden h-6 w-6 shrink-0 cursor-pointer items-center justify-center rounded-md text-[#5e5454] transition-colors group-hover/space:inline-flex hover:bg-red-500/10 hover:text-red-700"
                            >
                              <svg viewBox="0 0 12 12" className="h-2.5 w-2.5" fill="currentColor" aria-hidden="true">
                                <rect x="2.5" y="2.5" width="7" height="7" rx="1" />
                              </svg>
                            </button>
                          )}
                        </div>
                      )}

                      {showAfterIndicator && (
                        <div className="pointer-events-none absolute right-2 -bottom-[1px] left-2 z-10 flex items-center">
                          <span className="h-1.5 w-1.5 rounded-full bg-[#713131]" />
                          <span className="h-[2px] flex-1 rounded-full bg-[#713131]" />
                        </div>
                      )}
                    </div>
                  )
                })}
              </div>
            ) : (
              <button
                type="button"
                onClick={onOpenCreatePc}
                className="app-no-drag cursor-pointer rounded-md px-2.5 py-1.5 text-left text-[12.5px] text-[#5e5454]/85 transition-colors hover:bg-[#161212]/[0.05] hover:text-[#713131]"
              >
                Create your first Space
              </button>
            )}
            </div>
          </div>

          <div className="mx-3 my-2 h-px bg-[#161212]/[0.08]" role="separator" />

          <div className="space-y-0.5 px-2.5 pt-1 pb-2">
            <button
              type="button"
              aria-current={isToolsActive ? 'page' : undefined}
              onClick={() => onSelect({ kind: 'tools' })}
              className={navButtonClass(isToolsActive)}
            >
              <svg
                className="h-[16px] w-[16px] shrink-0"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.75"
                strokeLinecap="round"
                strokeLinejoin="round"
                aria-hidden="true"
              >
                <path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z" />
              </svg>
              <span>Tools</span>
            </button>
            <button
              type="button"
              aria-current={isSettingsActive ? 'page' : undefined}
              onClick={() => onSelect({ kind: 'settings' })}
              className={navButtonClass(isSettingsActive)}
            >
              <SettingsGearIcon className="h-[16px] w-[16px] shrink-0" />
              <span>Settings</span>
            </button>
          </div>

          <div className="flex items-center justify-between border-t border-[#161212]/[0.08] bg-white/70 px-3 py-2 text-[11px] text-[#5e5454]">
            {liveStatus && liveStatus.totalRunningSpaces > 0 ? (
              <>
                <span className="inline-flex min-w-0 items-center gap-1.5 font-medium text-emerald-800">
                  <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-emerald-500" />
                  <span className="truncate tabular-nums">
                    {liveStatus.totalRunningSpaces} running · {liveStatus.totalActiveProcesses} procs
                  </span>
                </span>
                <button
                  type="button"
                  onClick={() => void onStopAllSpaces()}
                  className="app-no-drag shrink-0 cursor-pointer font-medium text-red-600 hover:underline"
                >
                  Stop All
                </button>
              </>
            ) : (
              <span className="inline-flex items-center gap-1.5 text-[#5e5454]">
                <span className="h-1.5 w-1.5 rounded-full bg-[#5e5454]/40" />
                <span>Idle · 0 active</span>
              </span>
            )}
          </div>
        </aside>
      </div>

      {!isCollapsed && (
        <div
          role="separator"
          aria-orientation="vertical"
          aria-label="Resize sidebar"
          aria-valuemin={MIN_SIDEBAR_WIDTH}
          aria-valuemax={MAX_SIDEBAR_WIDTH}
          aria-valuenow={width}
          onPointerDown={onResizeStart}
          className="app-no-drag group absolute top-0 -right-[3px] bottom-0 z-30 w-[7px] cursor-col-resize"
        >
          <div
            className={`mx-auto h-full w-[2px] transition-colors duration-150 ${
              isResizing ? 'bg-[#713131]' : 'bg-transparent group-hover:bg-[#713131]'
            }`}
          />
        </div>
      )}

      {contextMenu && (
        <Suspense fallback={null}>
          <PcContextMenu
            key={contextMenu.id}
            pc={contextMenu.pc}
            x={contextMenu.x}
            y={contextMenu.y}
            onClose={() =>
              setContextMenu((current) => (current?.id === contextMenu.id ? null : current))
            }
            onRename={startInlineRename}
            onChangeIcon={onRequestChangeIcon}
            onSelectIcon={(targetPc, icon) => void onSelectPcIcon(targetPc, icon)}
            onDelete={onRequestDeletePc}
          />
        </Suspense>
      )}
    </div>
  )
}
