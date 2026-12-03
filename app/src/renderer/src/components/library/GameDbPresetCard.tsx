import { useEffect, useState } from 'react'
import type {
  GameDbChangeItem,
  GameDbEntryItem,
  HomeGameItem
} from '../../../../shared/ipc'

interface GameDbPresetCardProps {
  game: HomeGameItem
}

function ratingBadgeClass(rating: GameDbEntryItem['rating']): string {
  switch (rating) {
    case 'works':
      return 'bg-[var(--ok-soft)] text-[var(--ok)]'
    case 'playable':
      return 'bg-[var(--warn-soft)] text-[var(--warn)]'
    case 'broken':
    case 'notSupported':
      return 'bg-[var(--danger-soft)] text-[var(--danger)]'
    default:
      return 'bg-[var(--g-surface-alt)] text-[var(--muted)]'
  }
}

export function GameDbPresetCard({ game }: GameDbPresetCardProps) {
  const [entry, setEntry] = useState<GameDbEntryItem | null>(null)
  const [selectedVariantId, setSelectedVariantId] = useState('')
  const [changes, setChanges] = useState<GameDbChangeItem[] | null>(null)
  const [isApplying, setIsApplying] = useState(false)
  const [statusMessage, setStatusMessage] = useState<string | null>(null)

  useEffect(() => {
    if (!window.gmac) {
      return
    }
    let cancelled = false
    setEntry(null)
    setChanges(null)
    setStatusMessage(null)

    const lookup =
      game.launchKind === 'steam' && game.steamAppId != null
        ? { steamAppId: game.steamAppId }
        : { query: game.name }

    void window.gmac
      .listGameDb(lookup)
      .then((res) => {
        if (cancelled) {
          return
        }
        const matched =
          res.entries.find((item) => item.steamAppId === game.steamAppId) ??
          res.entries[0] ??
          null
        setEntry(matched)
        if (matched && matched.variants.length > 0) {
          const def = matched.variants.find((variant) => variant.isDefault) ?? matched.variants[0]
          setSelectedVariantId(def.id)
        }
      })
      .catch(() => {})

    return () => {
      cancelled = true
    }
  }, [game.id, game.launchKind, game.steamAppId, game.name])

  if (!entry) {
    return null
  }

  const activeVariant =
    entry.variants.find((variant) => variant.id === selectedVariantId) ?? entry.variants[0]

  const isMockGame = game.bottlePath.startsWith('/mock/')

  const handlePreview = async () => {
    if (!window.gmac || !activeVariant || isMockGame) {
      return
    }
    setStatusMessage(null)
    const res = await window.gmac.previewGameDb({
      bottlePath: game.bottlePath,
      entryId: entry.id,
      variantId: activeVariant.id
    })
    setChanges(res.changes)
    if (res.changes.length === 0) {
      setStatusMessage('Space already matches every setting in this preset.')
    }
  }

  const handleApply = async () => {
    if (!window.gmac || !activeVariant || isMockGame) {
      return
    }
    setIsApplying(true)
    setStatusMessage(null)
    try {
      const res = await window.gmac.applyGameDb({
        bottlePath: game.bottlePath,
        entryId: entry.id,
        variantId: activeVariant.id
      })
      setChanges(null)
      setStatusMessage(
        res.appliedCount > 0
          ? `Applied "${activeVariant.label}" (${res.appliedCount} settings updated on ${game.bottleName}).`
          : `Applied "${activeVariant.label}".`
      )
    } finally {
      setIsApplying(false)
    }
  }

  return (
    <div className="gm-card mt-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <h3 className="gm-label">GameDB Recommended Config</h3>
          <span
            className={`rounded-full px-2 py-0.5 text-[11px] font-semibold ${ratingBadgeClass(
              entry.rating
            )}`}
          >
            {entry.ratingLabel}
          </span>
        </div>
        {entry.antiCheat && (
          <span className="rounded-full bg-[var(--danger-soft)] px-2.5 py-0.5 text-[11px] font-medium text-[var(--danger)]">
            Anti-cheat: {entry.antiCheat}
          </span>
        )}
      </div>

      {entry.notes.length > 0 && (
        <p className="mt-2 text-[12.5px] leading-relaxed text-[var(--muted)]">{entry.notes[0]}</p>
      )}

      {entry.variants.length > 0 && (
        <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
          <select
            aria-label="GameDB configuration variant"
            value={activeVariant?.id ?? ''}
            onChange={(event) => {
              setSelectedVariantId(event.target.value)
              setChanges(null)
              setStatusMessage(null)
            }}
            className="app-no-drag gm-select"
          >
            {entry.variants.map((variant) => (
              <option key={variant.id} value={variant.id}>
                {variant.label}
              </option>
            ))}
          </select>

          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={isMockGame}
              onClick={() => void handlePreview()}
              className="app-no-drag gm-btn-secondary px-3 py-1.5 text-[12px]"
            >
              Preview Changes
            </button>
            <button
              type="button"
              disabled={isMockGame || isApplying}
              onClick={() => void handleApply()}
              className="app-no-drag gm-btn-primary px-3.5 py-1.5 text-[12px]"
            >
              {isApplying ? 'Applying...' : 'Apply Preset'}
            </button>
          </div>
        </div>
      )}

      {changes && changes.length > 0 && (
        <div className="mt-3 divide-y divide-[var(--line)] rounded-[var(--r-md)] border border-[var(--line)] bg-[var(--g-surface-alt)] px-3.5">
          {changes.map((change) => (
            <div
              key={`${change.category}-${change.settingName}`}
              className="flex flex-wrap items-center justify-between gap-2 py-2 text-[12px]"
            >
              <span className="font-medium text-[var(--ink)]">
                {change.category}: {change.settingName}
              </span>
              <span className="font-mono text-[var(--muted)]">
                {change.currentValue} &rarr;{' '}
                <strong className="text-[var(--accent-ink)]">{change.newValue}</strong>
              </span>
            </div>
          ))}
        </div>
      )}

      {statusMessage && (
        <div className="mt-2.5 text-[12px] font-medium text-[var(--accent-ink)]">
          {statusMessage}
        </div>
      )}
    </div>
  )
}
