import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react'
import type { BottleSummary } from '../../../../shared/ipc'
import { PC_ICON_OPTIONS, PcGlyph, type PcIconId } from '../icons/PcIcons'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import { PencilIcon, SparklesIcon, TrashIcon } from '../icons/SidebarIcons'

interface Point {
  x: number
  y: number
}

function triangleSign(p1: Point, p2: Point, p3: Point): number {
  return (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
}

function isPointInTriangle(pt: Point, a: Point, b: Point, c: Point): boolean {
  const d1 = triangleSign(pt, a, b)
  const d2 = triangleSign(pt, b, c)
  const d3 = triangleSign(pt, c, a)
  const hasNeg = d1 < 0 || d2 < 0 || d3 < 0
  const hasPos = d1 > 0 || d2 > 0 || d3 > 0
  return !(hasNeg && hasPos)
}

interface PcContextMenuProps {
  pc: BottleSummary
  x: number
  y: number
  onClose: () => void
  onRename: (pc: BottleSummary) => void
  onChangeIcon: (pc: BottleSummary) => void
  onSelectIcon: (pc: BottleSummary, icon: PcIconId) => void
  onDelete: (pc: BottleSummary) => void
}

export function PcContextMenu({
  pc,
  x,
  y,
  onClose,
  onRename,
  onChangeIcon,
  onSelectIcon,
  onDelete
}: PcContextMenuProps) {
  const menuRef = useRef<HTMLDivElement>(null)
  const submenuRef = useRef<HTMLDivElement>(null)
  const closeTimerRef = useRef<number | null>(null)
  const submenuDismissTimerRef = useRef<number | null>(null)
  const safetyOriginRef = useRef<Point | null>(null)

  const [isClosing, setIsClosing] = useState(false)
  const [isIconSubmenuOpen, setIsIconSubmenuOpen] = useState(false)
  const [isSubmenuClosing, setIsSubmenuClosing] = useState(false)

  const menuWidth = 176
  const submenuWidth = 254
  const submenuHeight = 166
  const left = Math.min(x, window.innerWidth - menuWidth - 16)
  const top = Math.min(y, window.innerHeight - 156)
  const openLeftward = left + menuWidth + submenuWidth + 12 > window.innerWidth
  const submenuLeft = openLeftward ? Math.max(8, left - submenuWidth - 6) : left + menuWidth + 6
  const submenuTop = Math.min(Math.max(8, top + 20), window.innerHeight - submenuHeight - 10)

  const triggerClose = useCallback(() => {
    if (closeTimerRef.current !== null) {
      return
    }
    setIsClosing(true)
    closeTimerRef.current = window.setTimeout(() => {
      closeTimerRef.current = null
      onClose()
    }, 135)
  }, [onClose])

  const openSubmenu = () => {
    if (submenuDismissTimerRef.current !== null) {
      window.clearTimeout(submenuDismissTimerRef.current)
      submenuDismissTimerRef.current = null
    }
    setIsSubmenuClosing(false)
    setIsIconSubmenuOpen(true)
  }

  const closeSubmenu = useCallback(() => {
    if (!isIconSubmenuOpen || submenuDismissTimerRef.current !== null) {
      return
    }
    setIsSubmenuClosing(true)
    submenuDismissTimerRef.current = window.setTimeout(() => {
      submenuDismissTimerRef.current = null
      setIsIconSubmenuOpen(false)
      setIsSubmenuClosing(false)
    }, 130)
  }, [isIconSubmenuOpen])

  useEffect(() => {
    return () => {
      if (closeTimerRef.current !== null) {
        window.clearTimeout(closeTimerRef.current)
      }
      if (submenuDismissTimerRef.current !== null) {
        window.clearTimeout(submenuDismissTimerRef.current)
      }
    }
  }, [])

  useEffect(() => {
    const handlePointerDown = (event: globalThis.PointerEvent) => {
      const target = event.target as Node
      const insideMenu = menuRef.current?.contains(target) ?? false
      const insideSubmenu = submenuRef.current?.contains(target) ?? false
      if (insideMenu || insideSubmenu) {
        return
      }
      if (
        event.button === 2 &&
        target instanceof Element &&
        target.closest('[data-pc-context-trigger="true"]') !== null
      ) {
        return
      }
      triggerClose()
    }

    const handlePointerMove = (event: globalThis.PointerEvent) => {
      const point = { x: event.clientX, y: event.clientY }
      const previous = safetyOriginRef.current
      safetyOriginRef.current = point

      if (!isIconSubmenuOpen || !submenuRef.current || !previous) {
        return
      }
      const subRect = submenuRef.current.getBoundingClientRect()
      const nearEdgeX = openLeftward ? subRect.right + 8 : subRect.left - 8
      const cornerTop = { x: nearEdgeX, y: subRect.top - 10 }
      const cornerBottom = { x: nearEdgeX, y: subRect.bottom + 10 }

      if (
        !isPointInTriangle(point, previous, cornerTop, cornerBottom) &&
        !(menuRef.current?.contains(event.target as Node) ?? false) &&
        !submenuRef.current.contains(event.target as Node)
      ) {
        closeSubmenu()
      }
    }

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        triggerClose()
      }
    }

    window.addEventListener('pointerdown', handlePointerDown)
    window.addEventListener('pointermove', handlePointerMove)
    window.addEventListener('keydown', handleKeyDown)
    window.addEventListener('scroll', triggerClose, true)
    window.addEventListener('blur', triggerClose)

    return () => {
      window.removeEventListener('pointerdown', handlePointerDown)
      window.removeEventListener('pointermove', handlePointerMove)
      window.removeEventListener('keydown', handleKeyDown)
      window.removeEventListener('scroll', triggerClose, true)
      window.removeEventListener('blur', triggerClose)
    }
  }, [triggerClose, isIconSubmenuOpen, openLeftward, closeSubmenu])

  const handleHoverOtherRow = (event: React.PointerEvent<HTMLButtonElement>) => {
    if (!isIconSubmenuOpen || !submenuRef.current) {
      return
    }
    const point = { x: event.clientX, y: event.clientY }
    const origin = safetyOriginRef.current ?? point
    const subRect = submenuRef.current.getBoundingClientRect()
    const nearEdgeX = openLeftward ? subRect.right + 8 : subRect.left - 8
    const cornerTop = { x: nearEdgeX, y: subRect.top - 12 }
    const cornerBottom = { x: nearEdgeX, y: subRect.bottom + 12 }

    if (isPointInTriangle(point, origin, cornerTop, cornerBottom)) {
      if (submenuDismissTimerRef.current !== null) {
        window.clearTimeout(submenuDismissTimerRef.current)
      }
      submenuDismissTimerRef.current = window.setTimeout(() => {
        submenuDismissTimerRef.current = null
        closeSubmenu()
      }, 220)
      return
    }

    closeSubmenu()
  }

  const currentIcon = pc.icon ?? 'pc'

  return (
    <>
      <div
        ref={menuRef}
        role="menu"
        aria-label={`Actions for ${pc.name}`}
        style={{ left, top }}
        className={`app-no-drag fixed z-50 w-44 rounded-[var(--r-lg)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-1 shadow-[0_12px_32px_rgba(0,0,0,0.22)] ${
          isClosing ? 'animate-context-out pointer-events-none' : 'animate-context-in'
        }`}
      >
        <button
          type="button"
          role="menuitem"
          onPointerEnter={handleHoverOtherRow}
          onClick={() => {
            triggerClose()
            onRename(pc)
          }}
          className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[13px] font-normal text-[var(--ink)] transition-colors hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]"
        >
          <PencilIcon className="h-[14px] w-[14px] shrink-0" />
          <span>Rename</span>
        </button>

        <button
          type="button"
          role="menuitem"
          aria-haspopup="menu"
          aria-expanded={isIconSubmenuOpen}
          onPointerEnter={openSubmenu}
          onClick={() => {
            triggerClose()
            onChangeIcon(pc)
          }}
          className={`flex w-full cursor-pointer items-center justify-between rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[13px] transition-colors ${
            isIconSubmenuOpen
              ? 'bg-[var(--accent-soft)] font-medium text-[var(--accent-ink)]'
              : 'font-normal text-[var(--ink)] hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]'
          }`}
        >
          <span className="flex items-center gap-2.5">
            <SparklesIcon className="h-[14px] w-[14px] shrink-0" />
            <span>Change Icon</span>
          </span>
          <span className="text-[11px] opacity-60">&rsaquo;</span>
        </button>

        <div className="my-1 h-px bg-[var(--line)]" role="separator" />

        <button
          type="button"
          role="menuitem"
          onPointerEnter={handleHoverOtherRow}
          onClick={() => {
            triggerClose()
            onDelete(pc)
          }}
          className="flex w-full cursor-pointer items-center gap-2.5 rounded-[var(--r-sm)] px-2.5 py-1.5 text-left text-[13px] font-normal text-[var(--danger)] transition-colors hover:bg-[var(--danger-soft)]"
        >
          <TrashIcon className="h-[14px] w-[14px] shrink-0" />
          <span>Delete</span>
        </button>
      </div>

      {isIconSubmenuOpen && (
        <div
          ref={submenuRef}
          role="menu"
          aria-label={`Choose icon for ${pc.name}`}
          onPointerEnter={openSubmenu}
          style={{ left: submenuLeft, top: submenuTop, width: submenuWidth }}
          className={`app-no-drag fixed z-50 rounded-[var(--r-lg)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-2 shadow-[0_12px_32px_rgba(0,0,0,0.22)] ${
            isSubmenuClosing || isClosing
              ? 'animate-context-out pointer-events-none'
              : 'animate-context-in'
          }`}
        >
          <div className="grid grid-cols-6 gap-1">
            {PC_ICON_OPTIONS.map((option) => {
              const isSelected = currentIcon === option.id
              return (
                <button
                  key={option.id}
                  type="button"
                  role="menuitem"
                  aria-label={option.label}
                  title={option.label}
                  onClick={() => {
                    onSelectIcon(pc, option.id)
                    triggerClose()
                  }}
                  className={`flex h-9 w-9 cursor-pointer items-center justify-center rounded-[var(--r-sm)] transition-colors ${
                    isSelected
                      ? 'bg-[var(--accent-soft)] text-[var(--accent-ink)] ring-1 ring-[var(--accent-border)]'
                      : 'text-[var(--ink-2)] hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]'
                  }`}
                >
                  <PcGlyph icon={option.id} className="h-[16px] w-[16px]" />
                </button>
              )
            })}
          </div>
        </div>
      )}
    </>
  )
}

interface CreatePcModalProps {
  isOpen: boolean
  initialName?: string
  initialIcon?: PcIconId
  onClose: () => void
  onCreate: (name: string, icon: PcIconId) => Promise<void>
}

export function CreatePcModal({
  isOpen,
  initialName = '',
  initialIcon = 'pc',
  onClose,
  onCreate
}: CreatePcModalProps) {
  const [name, setName] = useState('')
  const [selectedIcon, setSelectedIcon] = useState<PcIconId>('pc')
  const [isCreating, setIsCreating] = useState(false)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)
  const inputRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    if (!isOpen) {
      return
    }
    setName(initialName)
    setSelectedIcon(initialIcon)
    setIsCreating(false)
    setErrorMessage(null)
    requestAnimationFrame(() => inputRef.current?.focus())
  }, [isOpen, initialName, initialIcon])

  useEffect(() => {
    if (!isOpen) {
      return
    }
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !isCreating) {
        onClose()
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [isOpen, isCreating, onClose])

  if (!isOpen) {
    return null
  }

  const trimmedName = name.trim()

  const handleSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!trimmedName || isCreating) {
      return
    }
    setIsCreating(true)
    setErrorMessage(null)
    try {
      await onCreate(trimmedName, selectedIcon)
      onClose()
    } catch (err) {
      setErrorMessage(err instanceof Error ? err.message : 'Unable to create Space.')
    } finally {
      setIsCreating(false)
    }
  }

  return (
    <div
      className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
      onClick={() => {
        if (!isCreating) {
          onClose()
        }
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="create-pc-title"
        className="gm-modal-panel w-full max-w-[440px] rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
        onClick={(event) => event.stopPropagation()}
      >
        <h2
          id="create-pc-title"
          className="text-[17px] font-semibold tracking-[-0.02em] text-[var(--ink)]"
        >
          Create Space
        </h2>

        <form onSubmit={(event) => void handleSubmit(event)} className="mt-4 space-y-4">
          <div>
            <label
              htmlFor="create-pc-name"
              className="block text-[12px] font-medium text-[var(--ink-2)]"
            >
              Space Name
            </label>
            <input
              id="create-pc-name"
              ref={inputRef}
              type="text"
              value={name}
              onChange={(event) => setName(event.target.value)}
              disabled={isCreating}
              placeholder="Gaming Space"
              className="gm-input mt-1.5 w-full py-2 text-[13.5px] disabled:opacity-60"
            />
          </div>

          <div>
            <div className="text-[12px] font-medium text-[var(--ink-2)]">Icon</div>
            <div className="mt-1.5 grid grid-cols-6 gap-1 rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] p-1.5">
              {PC_ICON_OPTIONS.map((option) => {
                const isSelected = selectedIcon === option.id
                return (
                  <button
                    key={option.id}
                    type="button"
                    disabled={isCreating}
                    aria-label={option.label}
                    aria-pressed={isSelected}
                    title={option.label}
                    onClick={() => setSelectedIcon(option.id)}
                    className={`flex h-9 cursor-pointer items-center justify-center rounded-[var(--r-sm)] transition-colors ${
                      isSelected
                        ? 'border border-[var(--accent-border)] bg-[var(--g-surface)] text-[var(--accent-ink)]'
                        : 'text-[var(--ink-2)] hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]'
                    }`}
                  >
                    <PcGlyph icon={option.id} className="h-[16px] w-[16px]" />
                  </button>
                )
              })}
            </div>
          </div>

          {errorMessage && (
            <div
              role="alert"
              className="rounded-[var(--r-sm)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-3 py-2 text-[12px] text-[var(--danger)]"
            >
              {errorMessage}
            </div>
          )}

          <div className="flex items-center justify-end gap-2 pt-1">
            <button
              type="button"
              disabled={isCreating}
              onClick={onClose}
              className="gm-btn-secondary px-3.5 py-1.5 text-[13px]"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={!trimmedName || isCreating}
              className="gm-btn-primary px-4 py-1.5 text-[13px]"
            >
              {isCreating && <SpinnerIcon className="h-3.5 w-3.5" />}
              <span>{isCreating ? 'Creating...' : 'Create Space'}</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  )
}

interface ChangePcIconModalProps {
  pc: BottleSummary | null
  onClose: () => void
  onSelectIcon: (pc: BottleSummary, icon: PcIconId) => Promise<void>
}

export function ChangePcIconModal({ pc, onClose, onSelectIcon }: ChangePcIconModalProps) {
  useEffect(() => {
    if (!pc) {
      return
    }
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        onClose()
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [pc, onClose])

  if (!pc) {
    return null
  }

  const currentIcon = pc.icon ?? 'pc'

  return (
    <div
      className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
      onClick={onClose}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="change-icon-title"
        className="gm-modal-panel w-full max-w-sm rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
        onClick={(event) => event.stopPropagation()}
      >
        <h2 id="change-icon-title" className="text-[17px] font-semibold text-[var(--ink)]">
          Change Icon
        </h2>
        <p className="mt-1 truncate text-[12.5px] text-[var(--muted)]">{pc.name}</p>

        <div className="mt-4 grid grid-cols-6 gap-1.5">
          {PC_ICON_OPTIONS.map((option) => {
            const isSelected = currentIcon === option.id
            return (
              <button
                key={option.id}
                type="button"
                aria-label={option.label}
                aria-pressed={isSelected}
                title={option.label}
                onClick={() => {
                  void onSelectIcon(pc, option.id)
                  onClose()
                }}
                className={`flex h-10 cursor-pointer items-center justify-center rounded-[var(--r-sm)] transition-colors ${
                  isSelected
                    ? 'bg-[var(--accent-soft)] text-[var(--accent-ink)] ring-1 ring-[var(--accent-border)]'
                    : 'border border-[var(--line)] bg-[var(--g-surface)] text-[var(--ink-2)] hover:bg-[var(--g-hover)] hover:text-[var(--accent-ink)]'
                }`}
              >
                <PcGlyph icon={option.id} className="h-[18px] w-[18px]" />
              </button>
            )
          })}
        </div>

        <div className="mt-5 flex justify-end">
          <button
            type="button"
            onClick={onClose}
            className="gm-btn-secondary px-3.5 py-1.5 text-[13px]"
          >
            Cancel
          </button>
        </div>
      </div>
    </div>
  )
}

interface DeletePcModalProps {
  pc: BottleSummary | null
  onClose: () => void
  onConfirmDelete: (pc: BottleSummary) => Promise<void>
}

export function DeletePcModal({ pc, onClose, onConfirmDelete }: DeletePcModalProps) {
  const [confirmInput, setConfirmInput] = useState('')
  const [isDeleting, setIsDeleting] = useState(false)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)
  const inputRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    if (!pc) {
      return
    }
    setConfirmInput('')
    setIsDeleting(false)
    setErrorMessage(null)
    requestAnimationFrame(() => inputRef.current?.focus())
  }, [pc])

  useEffect(() => {
    if (!pc) {
      return
    }
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !isDeleting) {
        onClose()
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [pc, isDeleting, onClose])

  if (!pc) {
    return null
  }

  const isMatch = confirmInput === pc.name

  const handleSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!isMatch || isDeleting) {
      return
    }
    setIsDeleting(true)
    setErrorMessage(null)
    try {
      await onConfirmDelete(pc)
      onClose()
    } catch (err) {
      setErrorMessage(err instanceof Error ? err.message : 'Unable to delete Space.')
    } finally {
      setIsDeleting(false)
    }
  }

  return (
    <div
      className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
      onClick={() => {
        if (!isDeleting) {
          onClose()
        }
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="delete-pc-title"
        className="gm-modal-panel w-full max-w-sm rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.3)]"
        onClick={(event) => event.stopPropagation()}
      >
        <h2 id="delete-pc-title" className="text-[17px] font-semibold text-[var(--ink)]">
          Delete &ldquo;{pc.name}&rdquo;?
        </h2>
        <p className="mt-1.5 text-[12.5px] leading-relaxed text-[var(--muted)]">
          This permanently deletes the Space and all files inside it from disk.
        </p>

        <form onSubmit={(event) => void handleSubmit(event)} className="mt-4 space-y-4">
          <div>
            <label
              htmlFor="delete-pc-confirm"
              className="block text-[12px] font-medium text-[var(--ink-2)]"
            >
              Type <span className="font-semibold text-[var(--ink)]">{pc.name}</span> to confirm.
            </label>
            <input
              id="delete-pc-confirm"
              ref={inputRef}
              type="text"
              value={confirmInput}
              onChange={(event) => setConfirmInput(event.target.value)}
              disabled={isDeleting}
              placeholder={pc.name}
              className="gm-input mt-1.5 w-full text-[13.5px] disabled:opacity-60"
            />
          </div>

          {errorMessage && (
            <div
              role="alert"
              className="rounded-[var(--r-sm)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-3 py-2 text-[12px] text-[var(--danger)]"
            >
              {errorMessage}
            </div>
          )}

          <div className="flex items-center justify-end gap-2 pt-1">
            <button
              type="button"
              disabled={isDeleting}
              onClick={onClose}
              className="gm-btn-secondary px-3.5 py-1.5 text-[13px]"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={!isMatch || isDeleting}
              className="gm-btn-danger px-4 py-1.5 text-[13px]"
            >
              {isDeleting && <SpinnerIcon className="h-3.5 w-3.5" />}
              <span>{isDeleting ? 'Deleting...' : 'Delete Space'}</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  )
}
