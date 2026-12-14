import { useEffect, useState, type ReactNode } from 'react'
import { ChevronDownIcon } from '../icons/SidebarIcons'

interface ToggleSwitchProps {
  checked: boolean
  onToggle: () => void
  label?: string
  disabled?: boolean
}

export function ToggleSwitch({ checked, onToggle, label, disabled = false }: ToggleSwitchProps) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={onToggle}
      className={`app-no-drag relative inline-flex h-[22px] w-[38px] shrink-0 cursor-pointer items-center rounded-full p-[2px] transition-colors duration-200 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--accent-ink)] disabled:cursor-not-allowed disabled:opacity-50 ${
        checked ? 'bg-[var(--accent)]' : 'bg-[var(--line-strong)]'
      }`}
    >
      <span
        className={`h-[18px] w-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(0,0,0,0.2)] transition-transform duration-200 ease-[var(--ease-spring)] ${
          checked ? 'translate-x-4' : 'translate-x-0'
        }`}
      />
    </button>
  )
}

interface SettingSwitchRowProps {
  label: string
  description: string
  checked: boolean
  onToggle: () => void
  disabled?: boolean
}

export function SettingSwitchRow({
  label,
  description,
  checked,
  onToggle,
  disabled = false
}: SettingSwitchRowProps) {
  return (
    <div className="flex items-center justify-between gap-4 py-3 first:pt-0 last:pb-0">
      <div className="min-w-0">
        <div className="text-[13.5px] font-medium text-[var(--ink)]">{label}</div>
        <div className="mt-0.5 text-[12px] leading-relaxed text-[var(--muted)]">{description}</div>
      </div>
      <ToggleSwitch checked={checked} onToggle={onToggle} label={label} disabled={disabled} />
    </div>
  )
}

interface DisclosureSectionProps {
  title: string
  description?: string
  badge?: string
  defaultOpen?: boolean
  children: ReactNode
  className?: string
}

export function DisclosureSection({
  title,
  description,
  badge,
  defaultOpen = false,
  children,
  className = ''
}: DisclosureSectionProps) {
  const [isOpen, setIsOpen] = useState(defaultOpen)

  return (
    <section className={`gm-card overflow-hidden ${className}`}>
      <button
        type="button"
        aria-expanded={isOpen}
        onClick={() => setIsOpen((prev) => !prev)}
        className="app-no-drag flex w-full cursor-pointer items-center justify-between gap-4 px-5 py-3.5 text-left transition-colors hover:bg-[var(--g-hover)] focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--accent-ink)]"
      >
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-[13.5px] font-semibold text-[var(--ink)]">{title}</span>
            {badge && (
              <span className="rounded-full border border-[var(--line)] bg-[var(--g-surface-alt)] px-2 py-0.5 text-[11px] font-medium text-[var(--muted)] tabular-nums">
                {badge}
              </span>
            )}
          </div>
          {description && (
            <p className="mt-0.5 text-[12px] text-[var(--muted)]">{description}</p>
          )}
        </div>
        <span className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-[var(--r-xs)] text-[var(--muted)]">
          <ChevronDownIcon
            className={`h-4 w-4 transition-transform duration-200 ease-[var(--ease-spring)] ${
              isOpen ? 'rotate-180' : 'rotate-0'
            }`}
          />
        </span>
      </button>

      <div className="gm-disclosure-body" data-open={isOpen ? 'true' : 'false'}>
        <div
          aria-hidden={!isOpen}
          className={`overflow-hidden ${isOpen ? '' : 'invisible pointer-events-none'}`}
        >
          <div className="border-t border-[var(--line)] px-5 py-4">{children}</div>
        </div>
      </div>
    </section>
  )
}

export interface TabItem<T extends string> {
  id: T
  label: string
  badge?: string | number
}

interface TabBarProps<T extends string> {
  ariaLabel: string
  tabs: readonly TabItem<T>[]
  secondaryTabs?: readonly TabItem<T>[]
  activeTab: T
  onSelect: (tab: T) => void
  className?: string
}

export function TabBar<T extends string>({
  ariaLabel,
  tabs,
  secondaryTabs,
  activeTab,
  onSelect,
  className = ''
}: TabBarProps<T>) {
  const renderButton = (tab: TabItem<T>, subtle = false) => {
    const selected = activeTab === tab.id
    return (
      <button
        key={tab.id}
        type="button"
        role="tab"
        aria-selected={selected}
        onClick={() => onSelect(tab.id)}
        className={`app-no-drag relative inline-flex cursor-pointer items-center gap-1.5 pb-2.5 text-[13px] transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--accent-ink)] ${
          selected
            ? 'font-semibold text-[var(--ink)]'
            : subtle
              ? 'font-medium text-[var(--muted)]/85 hover:text-[var(--ink)]'
              : 'font-medium text-[var(--muted)] hover:text-[var(--ink)]'
        }`}
      >
        <span>{tab.label}</span>
        {tab.badge !== undefined && (
          <span
            className={`rounded-full px-1.5 py-0.2 text-[10.5px] tabular-nums ${
              selected
                ? 'bg-[var(--accent-soft)] text-[var(--accent-ink)]'
                : 'bg-[var(--g-surface-alt)] text-[var(--muted)]'
            }`}
          >
            {tab.badge}
          </span>
        )}
        {selected && (
          <span className="absolute inset-x-0 bottom-0 h-[2px] rounded-full bg-[var(--accent)]" />
        )}
      </button>
    )
  }

  return (
    <div
      role="tablist"
      aria-label={ariaLabel}
      className={`flex flex-wrap items-center justify-between gap-4 border-b border-[var(--line)] ${className}`}
    >
      <div className="flex flex-wrap items-center gap-6">
        {tabs.map((tab) => renderButton(tab, false))}
      </div>
      {secondaryTabs && secondaryTabs.length > 0 && (
        <div className="flex flex-wrap items-center gap-5">
          <span className="hidden h-3.5 w-px bg-[var(--line)] sm:inline-block" aria-hidden="true" />
          {secondaryTabs.map((tab) => renderButton(tab, true))}
        </div>
      )}
    </div>
  )
}

interface ModalShellProps {
  isOpen: boolean
  titleId: string
  onClose: () => void
  closeDisabled?: boolean
  maxWidthClass?: string
  children: ReactNode
}

export function ModalShell({
  isOpen,
  titleId,
  onClose,
  closeDisabled = false,
  maxWidthClass = 'max-w-[440px]',
  children
}: ModalShellProps) {
  useEffect(() => {
    if (!isOpen) {
      return
    }
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !closeDisabled) {
        onClose()
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [isOpen, closeDisabled, onClose])

  if (!isOpen) {
    return null
  }

  return (
    <div
      className="app-no-drag gm-modal-backdrop fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4 backdrop-blur-[5px]"
      onClick={() => {
        if (!closeDisabled) {
          onClose()
        }
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        className={`gm-modal-panel w-full ${maxWidthClass} rounded-[var(--r-xl)] border border-[var(--line-strong)] bg-[var(--g-elevated)] p-5 shadow-[0_24px_64px_rgba(0,0,0,0.28)]`}
        onClick={(event) => event.stopPropagation()}
      >
        {children}
      </div>
    </div>
  )
}
