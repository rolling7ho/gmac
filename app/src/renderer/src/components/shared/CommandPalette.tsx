import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react'
import {
  filterCommandPaletteItems,
  type CommandPaletteGroup,
  type CommandPaletteItem
} from '../../utils/commandPalette'
import { SearchIcon } from '../icons/SidebarIcons'

interface CommandPaletteProps {
  isOpen: boolean
  items: CommandPaletteItem[]
  onClose: () => void
  onSelect: (item: CommandPaletteItem) => void
}

const GROUP_ORDER: CommandPaletteGroup[] = ['Games', 'Spaces', 'Launchers', 'Navigation', 'Actions']

export function CommandPalette({ isOpen, items, onClose, onSelect }: CommandPaletteProps) {
  const [query, setQuery] = useState('')
  const [selectedIndex, setSelectedIndex] = useState(0)
  const inputRef = useRef<HTMLInputElement>(null)
  const listRef = useRef<HTMLDivElement>(null)

  const filteredItems = useMemo(() => filterCommandPaletteItems(items, query), [items, query])

  const groupedEntries = useMemo(() => {
    const groups = new Map<CommandPaletteGroup, Array<{ item: CommandPaletteItem; flatIndex: number }>>()
    if (query.trim()) {
      filteredItems.forEach((item, flatIndex) => {
        const list = groups.get(item.group) ?? []
        list.push({ item, flatIndex })
        groups.set(item.group, list)
      })
      return Array.from(groups.entries())
    }

    let runningIndex = 0
    const ordered: Array<[CommandPaletteGroup, Array<{ item: CommandPaletteItem; flatIndex: number }>]> = []
    for (const group of GROUP_ORDER) {
      const groupItems = filteredItems.filter((item) => item.group === group)
      if (groupItems.length > 0) {
        ordered.push([
          group,
          groupItems.map((item) => ({ item, flatIndex: runningIndex++ }))
        ])
      }
    }
    return ordered
  }, [filteredItems, query])

  const flatOrderedItems = useMemo(
    () => groupedEntries.flatMap(([, entries]) => entries.map((entry) => entry.item)),
    [groupedEntries]
  )

  useEffect(() => {
    if (!isOpen) {
      return
    }
    setQuery('')
    setSelectedIndex(0)
    requestAnimationFrame(() => {
      inputRef.current?.focus()
    })
  }, [isOpen])

  useEffect(() => {
    setSelectedIndex(0)
  }, [query])

  useEffect(() => {
    if (!isOpen || !listRef.current) {
      return
    }
    const activeEl = listRef.current.querySelector<HTMLElement>(
      `[data-palette-index="${selectedIndex}"]`
    )
    activeEl?.scrollIntoView({ block: 'nearest' })
  }, [isOpen, selectedIndex])

  if (!isOpen) {
    return null
  }

  const handleKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault()
      onClose()
      return
    }
    if (event.key === 'ArrowDown') {
      event.preventDefault()
      setSelectedIndex((prev) =>
        flatOrderedItems.length === 0 ? 0 : (prev + 1) % flatOrderedItems.length
      )
      return
    }
    if (event.key === 'ArrowUp') {
      event.preventDefault()
      setSelectedIndex((prev) =>
        flatOrderedItems.length === 0
          ? 0
          : (prev - 1 + flatOrderedItems.length) % flatOrderedItems.length
      )
      return
    }
    if (event.key === 'Enter') {
      event.preventDefault()
      const selected = flatOrderedItems[selectedIndex]
      if (selected) {
        onSelect(selected)
        onClose()
      }
    }
  }

  return (
    <div
      className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-start justify-center bg-black/35 px-4 pt-[12vh] backdrop-blur-[5px]"
      onClick={onClose}
      onKeyDown={handleKeyDown}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Command Palette"
        className="gm-modal-panel w-full max-w-[560px] overflow-hidden rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
        onClick={(event) => event.stopPropagation()}
      >
        <div className="flex items-center gap-2.5 border-b border-[var(--line)] px-4 py-3.5">
          <SearchIcon className="h-4 w-4 shrink-0 text-[var(--muted)]" />
          <input
            ref={inputRef}
            type="text"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            placeholder="Jump to a game, Space, tool, or action..."
            aria-label="Search commands"
            className="min-w-0 flex-1 bg-transparent text-[13.5px] text-[var(--ink)] placeholder:text-[var(--muted)]/70 focus:outline-none"
          />
          <kbd className="gm-kbd">ESC</kbd>
        </div>

        <div
          ref={listRef}
          role="listbox"
          aria-label="Command results"
          className="max-h-[360px] overflow-y-auto p-2"
        >
          {groupedEntries.length === 0 ? (
            <div className="px-4 py-8 text-center text-[13px] text-[var(--muted)]">
              No commands or items matched &ldquo;{query}&rdquo;.
            </div>
          ) : (
            groupedEntries.map(([group, entries]) => (
              <div key={group} className="mb-1.5 last:mb-0">
                <div className="gm-label px-2.5 py-1.5">{group}</div>
                <div className="space-y-0.5">
                  {entries.map(({ item, flatIndex }) => {
                    const isSelected = flatIndex === selectedIndex
                    return (
                      <button
                        key={item.id}
                        type="button"
                        role="option"
                        aria-selected={isSelected}
                        data-palette-index={flatIndex}
                        onMouseEnter={() => setSelectedIndex(flatIndex)}
                        onClick={() => {
                          onSelect(item)
                          onClose()
                        }}
                        className={`flex w-full cursor-pointer items-center justify-between gap-3 rounded-[var(--r-sm)] px-2.5 py-2 text-left transition-colors ${
                          isSelected
                            ? 'bg-[var(--accent-soft)] text-[var(--ink)]'
                            : 'text-[var(--ink)] hover:bg-[var(--g-hover)]'
                        }`}
                      >
                        <div className="min-w-0 flex-1">
                          <div className="truncate text-[13px] font-medium text-[var(--ink)]">
                            {item.title}
                          </div>
                          <div className="truncate text-[11.5px] text-[var(--muted)]">
                            {item.subtitle}
                          </div>
                        </div>
                        {item.badge && (
                          <span
                            className="shrink-0 rounded-[var(--r-xs)] px-1.5 py-0.5 text-[11px] font-medium"
                            style={
                              item.badge === 'Running'
                                ? { backgroundColor: 'var(--ok-bg)', color: 'var(--ok)' }
                                : item.badge === 'Stop'
                                  ? { backgroundColor: 'var(--danger-bg)', color: 'var(--danger)' }
                                  : {
                                      backgroundColor: 'var(--g-surface-alt)',
                                      border: '1px solid var(--line)',
                                      color: 'var(--muted)'
                                    }
                            }
                          >
                            {item.badge}
                          </span>
                        )}
                      </button>
                    )
                  })}
                </div>
              </div>
            ))
          )}
        </div>

        <div className="flex items-center justify-between border-t border-[var(--line)] bg-[var(--g-surface-alt)] px-4 py-2 text-[11px] text-[var(--muted)]">
          <div className="flex items-center gap-3">
            <span className="inline-flex items-center gap-1">
              <kbd className="gm-kbd">↑</kbd>
              <kbd className="gm-kbd">↓</kbd>
              <span>Navigate</span>
            </span>
            <span className="inline-flex items-center gap-1">
              <kbd className="gm-kbd">↵</kbd>
              <span>Open</span>
            </span>
          </div>
          <span className="tabular-nums">{flatOrderedItems.length} results</span>
        </div>
      </div>
    </div>
  )
}
