import { useEffect, useMemo, useState } from 'react'
import type { WinetricksCategoryGroup } from '../../../../shared/ipc'
import { SpinnerIcon } from '../icons/OnboardingIcons'
import { SearchIcon } from '../icons/SidebarIcons'

interface WinetricksPanelProps {
  bottlePath: string
  isManagedPc: boolean
}

export function WinetricksPanel({ bottlePath, isManagedPc }: WinetricksPanelProps) {
  const [categories, setCategories] = useState<WinetricksCategoryGroup[]>([])
  const [available, setAvailable] = useState(true)
  const [selectedCategory, setSelectedCategory] = useState('all')
  const [query, setQuery] = useState('')
  const [isLoading, setIsLoading] = useState(true)
  const [runningVerb, setRunningVerb] = useState<string | null>(null)
  const [lastOutput, setLastOutput] = useState<string | null>(null)
  const [errorMessage, setErrorMessage] = useState<string | null>(null)

  const loadVerbs = async () => {
    if (!window.gmac) {
      setIsLoading(false)
      return
    }
    try {
      const res = await window.gmac.listWinetricksVerbs(isManagedPc ? bottlePath : undefined)
      setAvailable(res.available)
      setCategories(res.categories)
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Unable to load Winetricks verbs.')
    } finally {
      setIsLoading(false)
    }
  }

  useEffect(() => {
    void loadVerbs()
  }, [bottlePath, isManagedPc])

  const filteredVerbs = useMemo(() => {
    const trimmed = query.trim().toLowerCase()
    const items: Array<{ category: string; name: string; description: string; installed: boolean }> = []
    for (const group of categories) {
      if (selectedCategory !== 'all' && group.category !== selectedCategory) {
        continue
      }
      for (const verb of group.verbs) {
        if (
          trimmed &&
          !verb.name.toLowerCase().includes(trimmed) &&
          !verb.description.toLowerCase().includes(trimmed)
        ) {
          continue
        }
        items.push({ category: group.category, ...verb })
      }
    }
    return items.slice(0, 120)
  }, [categories, selectedCategory, query])

  const handleInstallVerb = async (verbName: string) => {
    if (!isManagedPc || !window.gmac) {
      return
    }
    setRunningVerb(verbName)
    setErrorMessage(null)
    setLastOutput(null)
    try {
      const result = await window.gmac.runWinetricksVerb(bottlePath, verbName)
      setLastOutput(result.output || `winetricks ${verbName} exited with code ${result.exitCode}.`)
      if (!result.ok) {
        setErrorMessage(`winetricks ${verbName} failed with exit code ${result.exitCode}.`)
      }
      await loadVerbs()
    } catch (error) {
      setErrorMessage(error instanceof Error ? error.message : 'Winetricks command failed.')
    } finally {
      setRunningVerb(null)
    }
  }

  return (
    <div className="mt-5 space-y-4">
      <div className="gm-card flex flex-wrap items-center justify-between gap-3 p-3.5">
        <div className="flex flex-wrap items-center gap-2">
          <select
            aria-label="Filter winetricks category"
            value={selectedCategory}
            onChange={(event) => setSelectedCategory(event.target.value)}
            className="app-no-drag gm-select"
          >
            <option value="all">All Categories</option>
            {categories.map((group) => (
              <option key={group.category} value={group.category}>
                {group.category} ({group.verbs.length})
              </option>
            ))}
          </select>

          <label className="relative flex items-center">
            <SearchIcon className="pointer-events-none absolute left-2.5 h-3.5 w-3.5 text-[var(--muted)]" />
            <input
              type="search"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Search components (e.g. vcrun2022)..."
              aria-label="Search winetricks verbs"
              className="app-no-drag gm-input w-64 pl-8"
            />
          </label>
        </div>

        <span className="text-[12px] text-[var(--muted)] tabular-nums">
          {filteredVerbs.length} shown
        </span>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="rounded-[var(--r-md)] border border-[var(--danger-border)] bg-[var(--danger-soft)] px-4 py-2 text-[12.5px] font-medium text-[var(--danger)]"
        >
          {errorMessage}
        </div>
      )}

      {lastOutput && (
        <div className="gm-card p-4">
          <div className="gm-label">Winetricks Output</div>
          <pre className="mt-2 max-h-44 overflow-auto rounded-[var(--r-sm)] border border-[var(--line)] bg-[var(--g-surface-alt)] p-3 font-mono text-[11.5px] text-[var(--ink)]">
            {lastOutput}
          </pre>
        </div>
      )}

      {!available && !isLoading ? (
        <div className="gm-card px-6 py-8 text-center text-[13px] text-[var(--muted)]">
          Bundled winetricks catalog (verbs.txt) was not found in app resources.
        </div>
      ) : filteredVerbs.length > 0 ? (
        <div className="gm-card divide-y divide-[var(--line)] px-4">
          {filteredVerbs.map((verb) => (
            <div
              key={`${verb.category}-${verb.name}`}
              className="flex flex-wrap items-center justify-between gap-3 py-3"
            >
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-2">
                  <span className="font-mono text-[13px] font-semibold text-[var(--ink)]">
                    {verb.name}
                  </span>
                  <span className="rounded border border-[var(--line)] bg-[var(--g-surface-alt)] px-2 py-0.5 text-[11px] font-medium text-[var(--muted)]">
                    {verb.category}
                  </span>
                  {verb.installed && (
                    <span className="rounded bg-[var(--ok-soft)] px-2 py-0.5 text-[11px] font-medium text-[var(--ok)]">
                      Installed
                    </span>
                  )}
                </div>
                <p className="mt-0.5 text-[12px] text-[var(--muted)]">{verb.description}</p>
              </div>

              <button
                type="button"
                disabled={!isManagedPc || runningVerb !== null}
                onClick={() => void handleInstallVerb(verb.name)}
                className="app-no-drag gm-btn-secondary shrink-0 px-3 py-1.5 text-[12px]"
              >
                {runningVerb === verb.name && <SpinnerIcon className="h-3.5 w-3.5" />}
                <span>{runningVerb === verb.name ? 'Installing...' : 'Install'}</span>
              </button>
            </div>
          ))}
        </div>
      ) : (
        <div className="gm-card px-6 py-8 text-center text-[13px] text-[var(--muted)]">
          {isLoading ? 'Loading winetricks verbs...' : 'No matching winetricks verbs found.'}
        </div>
      )}
    </div>
  )
}
