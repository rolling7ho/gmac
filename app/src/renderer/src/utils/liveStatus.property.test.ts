import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { HomeGameItem, LiveStatusSummary, SpaceLiveStatus, SteamDownloadStatus } from '../../../shared/ipc'
import { forAll, pick, randInt, randString } from '../../../shared/propertyTestSupport.ts'
import {
  buildLiveStatusIndex,
  filterAndSortLibraryGames,
  isGameLikelyRunning,
  liveStatusEquals,
  type LibraryFilterMode,
  type LibrarySortMode
} from './liveStatus.ts'

const INFRA_PROCESSES = [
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
  'explorer.exe'
]

const GAME_TITLES = [
  'Hades II',
  'Cyberpunk 2077',
  'Elden Ring',
  'Balatro',
  'Teardown',
  'Grand Theft Auto V',
  'Hollow Knight'
]

function makeLiveScenario(rng: () => number) {
  const spacePaths = ['/Bottles/Gaming', '/Bottles/Indie', '/Bottles/Action']
  const spaces: SpaceLiveStatus[] = spacePaths.map((bottlePath, idx) => {
    const isRunning = randInt(rng, 0, 1) === 1
    const procCount = isRunning ? randInt(rng, 0, 6) : 0
    const activeProcesses: string[] = []
    for (let p = 0; p < procCount; p++) {
      if (randInt(rng, 0, 1) === 0) {
        activeProcesses.push(pick(rng, INFRA_PROCESSES))
      } else {
        const stem = pick(rng, ['Hades2', 'Cyberpunk2077', 'eldenring', 'Balatro', 'teardown', 'game0', 'tool'])
        activeProcesses.push(`${stem}.exe`)
      }
    }
    return {
      name: `Space${idx}`,
      bottlePath,
      isRunning,
      activeProcessCount: activeProcesses.length,
      activeProcesses,
      isLaunching: randInt(rng, 0, 3) === 0,
      isPrewarming: randInt(rng, 0, 4) === 0
    }
  })

  const gameCount = randInt(rng, 1, 14)
  const games: HomeGameItem[] = []
  for (let i = 0; i < gameCount; i++) {
    const bottlePath = pick(rng, spacePaths)
    const launchKind = randInt(rng, 0, 1) === 0 ? 'steam' : 'program'
    const hasPath = launchKind === 'program' || randInt(rng, 0, 1) === 1
    const exeStem = pick(rng, ['Hades2', 'Cyberpunk2077', 'eldenring', 'Balatro', 'teardown', `Game${i}`])
    const day = String(randInt(rng, 1, 28)).padStart(2, '0')
    games.push({
      id: `game-${i}`,
      name: `${pick(rng, GAME_TITLES)} ${i}`,
      bottleName: bottlePath.split('/').pop() ?? 'Space',
      bottlePath: randInt(rng, 0, 3) === 0 ? `${bottlePath}/` : bottlePath,
      launchKind,
      steamAppId: launchKind === 'steam' ? 100_000 + i : null,
      programPath: hasPath ? `C:\\Games\\${exeStem}.exe` : null,
      totalPlaytimeSeconds: randInt(rng, 0, 50_000),
      lastTwoWeeksSeconds: randInt(rng, 0, 10_000),
      lastPlayedIso: randInt(rng, 0, 2) === 0 ? null : `2026-11-${day}T12:00:00.000Z`,
      artworkDataUrl: null,
      portraitArtworkDataUrl: null,
      logoDataUrl: null
    })
  }

  const downloads: SteamDownloadStatus[] = randInt(rng, 0, 1) === 0
    ? []
    : [
        {
          bottleName: 'Gaming',
          bottlePath: '/Bottles/Gaming',
          appId: randInt(rng, 1000, 99999),
          name: 'Sample Download',
          bytesDownloaded: randInt(rng, 0, 5000),
          bytesToDownload: 10000,
          progress: 0.5,
          isPaused: randInt(rng, 0, 1) === 1
        }
      ]

  const liveStatus: LiveStatusSummary = {
    spaces,
    steamRunning: randInt(rng, 0, 1) === 1,
    steamUiReady: randInt(rng, 0, 1) === 1,
    totalRunningSpaces: spaces.filter((s) => s.isRunning).length,
    totalActiveProcesses: spaces.reduce((sum, s) => sum + s.activeProcessCount, 0),
    downloads
  }

  return { liveStatus, games }
}

describe('liveStatus properties', () => {
  it('buildLiveStatusIndex matches isGameLikelyRunning for every game across random states', () => {
    forAll(
      { name: 'buildLiveStatusIndex equivalence', seed: 0x4c535401, iterations: 120 },
      (rng) => makeLiveScenario(rng),
      ({ liveStatus, games }) => {
        const index = buildLiveStatusIndex(liveStatus, games)
        for (const game of games) {
          const normalized = game.bottlePath.replace(/\/+$/, '')
          const space = index.spacesByPath.get(normalized) ?? null
          const expected = isGameLikelyRunning(game, space, games)
          assert.equal(index.runningGameIds.has(game.id), expected, `Mismatch for ${game.id}`)
        }
      }
    )
  })

  it('ignores Wine and Steam infrastructure-only process sets for Steam games', () => {
    forAll(
      { name: 'infrastructure process filtering', seed: 0x4c535402, iterations: 100 },
      (rng) => {
        const count = randInt(rng, 1, 8)
        const activeProcesses: string[] = []
        for (let i = 0; i < count; i++) {
          const base = pick(rng, INFRA_PROCESSES)
          activeProcesses.push(randInt(rng, 0, 1) === 0 ? base.toUpperCase() : base)
        }
        return activeProcesses
      },
      (activeProcesses) => {
        const space: SpaceLiveStatus = {
          name: 'Gaming',
          bottlePath: '/Bottles/Gaming',
          isRunning: true,
          activeProcessCount: activeProcesses.length,
          activeProcesses,
          isLaunching: false,
          isPrewarming: false
        }
        const game: HomeGameItem = {
          id: 'steam:1145350',
          name: 'Hades II',
          bottleName: 'Gaming',
          bottlePath: '/Bottles/Gaming',
          launchKind: 'steam',
          steamAppId: 1145350,
          programPath: null,
          totalPlaytimeSeconds: 1200,
          lastTwoWeeksSeconds: 600,
          lastPlayedIso: null,
          artworkDataUrl: null,
          portraitArtworkDataUrl: null,
          logoDataUrl: null
        }
        assert.equal(isGameLikelyRunning(game, space, [game]), false)
      }
    )
  })

  it('liveStatusEquals is reflexive and detects single-field mutations', () => {
    forAll(
      { name: 'liveStatusEquals reflexivity and sensitivity', seed: 0x4c535403, iterations: 100 },
      (rng) => ({
        scenario: makeLiveScenario(rng),
        mutationKind: randInt(rng, 0, 4)
      }),
      ({ scenario, mutationKind }) => {
        const original = scenario.liveStatus
        const clone = JSON.parse(JSON.stringify(original)) as LiveStatusSummary
        assert.equal(liveStatusEquals(original, clone), true)

        if (mutationKind === 0) {
          clone.steamRunning = !clone.steamRunning
        } else if (mutationKind === 1) {
          clone.steamUiReady = !clone.steamUiReady
        } else if (mutationKind === 2) {
          clone.totalActiveProcesses += 1
        } else if (mutationKind === 3) {
          clone.spaces[0].activeProcesses.push('extra.exe')
        } else {
          clone.downloads.push({
            bottleName: 'Gaming',
            bottlePath: '/Bottles/Gaming',
            appId: 999999,
            name: 'Added',
            bytesDownloaded: 1,
            bytesToDownload: 2,
            progress: 0.5,
            isPaused: false
          })
        }
        assert.equal(liveStatusEquals(original, clone), false)
      }
    )
  })

  it('filterAndSortLibraryGames satisfies filter predicates and ordering invariants', () => {
    forAll(
      { name: 'filterAndSortLibraryGames invariants', seed: 0x4c535404, iterations: 100 },
      (rng) => {
        const { liveStatus, games } = makeLiveScenario(rng)
        const sortMode = pick<LibrarySortMode>(rng, ['alphabetical', 'hours', 'recent'])
        const filterMode = pick<LibraryFilterMode>(rng, ['all', 'favorites', 'running'])
        const spaceFilter = pick(rng, ['all', '/Bottles/Gaming', '/Bottles/Indie'])
        const favoriteGameIds = games.filter(() => randInt(rng, 0, 2) === 0).map((g) => g.id)
        const searchQuery = randInt(rng, 0, 2) === 0 ? '' : randString(rng, 'abcde', 1, 2)
        return { liveStatus, games, sortMode, filterMode, spaceFilter, favoriteGameIds, searchQuery }
      },
      ({ liveStatus, games, sortMode, filterMode, spaceFilter, favoriteGameIds, searchQuery }) => {
        const index = buildLiveStatusIndex(liveStatus, games)
        const result = filterAndSortLibraryGames({
          games,
          searchQuery,
          sortMode,
          filterMode,
          spaceFilter,
          favoriteGameIds,
          liveStatus,
          liveStatusIndex: index
        })
        const favoriteSet = new Set(favoriteGameIds)
        const query = searchQuery.trim().toLowerCase()
        const normalizedSpace = spaceFilter === 'all' ? 'all' : spaceFilter.replace(/\/+$/, '')

        for (const item of result) {
          if (normalizedSpace !== 'all') {
            assert.equal(item.bottlePath.replace(/\/+$/, ''), normalizedSpace)
          }
          if (filterMode === 'favorites') {
            assert.equal(favoriteSet.has(item.id), true)
          }
          if (filterMode === 'running') {
            assert.equal(index.runningGameIds.has(item.id), true)
          }
          if (query) {
            const matches =
              item.name.toLowerCase().includes(query) || item.bottleName.toLowerCase().includes(query)
            assert.equal(matches, true)
          }
        }

        for (let i = 1; i < result.length; i++) {
          const prev = result[i - 1]
          const curr = result[i]
          if (sortMode === 'hours') {
            assert.ok(prev.totalPlaytimeSeconds >= curr.totalPlaytimeSeconds)
          } else if (sortMode === 'alphabetical') {
            assert.ok(prev.name.localeCompare(curr.name) <= 0)
          } else if (sortMode === 'recent') {
            const prevMs = prev.lastPlayedIso ? Date.parse(prev.lastPlayedIso) : Number.NaN
            const currMs = curr.lastPlayedIso ? Date.parse(curr.lastPlayedIso) : Number.NaN
            if (!Number.isNaN(prevMs) && !Number.isNaN(currMs)) {
              assert.ok(prevMs >= currMs)
            } else {
              assert.ok(!(!Number.isNaN(currMs) && Number.isNaN(prevMs)))
            }
          }
        }
      }
    )
  })
})
