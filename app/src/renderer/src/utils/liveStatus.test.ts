import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { HomeGameItem, LiveStatusSummary, SpaceLiveStatus } from '../../../shared/ipc'
import {
  buildLiveStatusIndex,
  filterAndSortLibraryGames,
  formatBytesCompact,
  formatPlaytimeCompact,
  isGameLikelyRunning,
  liveStatusEquals
} from './liveStatus.ts'

function makeGame(overrides: Partial<HomeGameItem> = {}): HomeGameItem {
  return {
    id: overrides.id ?? 'game-1',
    name: overrides.name ?? 'Hades II',
    bottleName: overrides.bottleName ?? 'Gaming',
    bottlePath: overrides.bottlePath ?? '/Bottles/Gaming',
    launchKind: overrides.launchKind ?? 'steam',
    steamAppId: overrides.steamAppId ?? 1145350,
    programPath: overrides.programPath ?? null,
    totalPlaytimeSeconds: overrides.totalPlaytimeSeconds ?? 3600,
    lastTwoWeeksSeconds: overrides.lastTwoWeeksSeconds ?? 1800,
    lastPlayedIso: overrides.lastPlayedIso ?? null,
    artworkDataUrl: null,
    portraitArtworkDataUrl: null,
    logoDataUrl: null
  }
}

describe('isGameLikelyRunning', () => {
  it('ignores Wine and Steam infrastructure processes for Steam games', () => {
    const game = makeGame({ id: 'steam:1', name: 'Hades II', launchKind: 'steam' })
    const space: SpaceLiveStatus = {
      name: 'Gaming',
      bottlePath: '/Bottles/Gaming',
      isRunning: true,
      activeProcessCount: 5,
      activeProcesses: ['steam.exe', 'steamwebhelper.exe', 'services.exe', 'winedevice.exe', 'explorer.exe'],
      isLaunching: false,
      isPrewarming: false
    }

    assert.equal(isGameLikelyRunning(game, space, [game]), false)
  })

  it('matches only the Steam game whose executable stem or programPath matches active processes', () => {
    const cyberpunk = makeGame({
      id: 'steam:1091500',
      name: 'Cyberpunk 2077',
      launchKind: 'steam',
      programPath: 'C:\\Program Files (x86)\\Steam\\steamapps\\common\\Cyberpunk 2077\\bin\\x64\\Cyberpunk2077.exe'
    })
    const hades = makeGame({
      id: 'steam:1145350',
      name: 'Hades II',
      launchKind: 'steam',
      programPath: null
    })
    const eldenRing = makeGame({
      id: 'steam:1245620',
      name: 'Elden Ring',
      launchKind: 'steam',
      programPath: null
    })
    const space: SpaceLiveStatus = {
      name: 'Gaming',
      bottlePath: '/Bottles/Gaming',
      isRunning: true,
      activeProcessCount: 2,
      activeProcesses: ['steam.exe', 'Cyberpunk2077.exe'],
      isLaunching: false,
      isPrewarming: false
    }
    const allGames = [cyberpunk, hades, eldenRing]

    assert.equal(isGameLikelyRunning(cyberpunk, space, allGames), true)
    assert.equal(isGameLikelyRunning(hades, space, allGames), false)
    assert.equal(isGameLikelyRunning(eldenRing, space, allGames), false)
  })

  it('matches token overlap when programPath is missing among multiple Steam games', () => {
    const hades = makeGame({ id: 'steam:1', name: 'Hades II', launchKind: 'steam' })
    const balatro = makeGame({ id: 'steam:2', name: 'Balatro', launchKind: 'steam' })
    const space: SpaceLiveStatus = {
      name: 'Gaming',
      bottlePath: '/Bottles/Gaming',
      isRunning: true,
      activeProcessCount: 2,
      activeProcesses: ['steam.exe', 'Hades2.exe'],
      isLaunching: false,
      isPrewarming: false
    }

    assert.equal(isGameLikelyRunning(hades, space, [hades, balatro]), true)
    assert.equal(isGameLikelyRunning(balatro, space, [hades, balatro]), false)
  })
})

describe('filterAndSortLibraryGames', () => {
  it('filters by favorites, running state, space, and search query', () => {
    const g1 = makeGame({
      id: 'g1',
      name: 'Balatro',
      bottlePath: '/Bottles/Indie',
      bottleName: 'Indie',
      launchKind: 'program',
      programPath: 'C:\\Balatro.exe',
      totalPlaytimeSeconds: 7200
    })
    const g2 = makeGame({
      id: 'g2',
      name: 'Cyberpunk 2077',
      bottlePath: '/Bottles/AAA',
      bottleName: 'AAA',
      launchKind: 'program',
      programPath: 'C:\\Cyberpunk2077.exe',
      totalPlaytimeSeconds: 18000
    })
    const liveStatus: LiveStatusSummary = {
      spaces: [
        {
          name: 'Indie',
          bottlePath: '/Bottles/Indie',
          isRunning: true,
          activeProcessCount: 1,
          activeProcesses: ['Balatro.exe'],
          isLaunching: false,
          isPrewarming: false
        }
      ],
      steamRunning: false,
      steamUiReady: false,
      totalRunningSpaces: 1,
      totalActiveProcesses: 1,
      downloads: []
    }

    assert.deepEqual(
      filterAndSortLibraryGames({
        games: [g1, g2],
        searchQuery: '',
        sortMode: 'hours',
        filterMode: 'all',
        spaceFilter: 'all',
        favoriteGameIds: ['g1'],
        liveStatus
      }).map((g) => g.id),
      ['g2', 'g1']
    )

    assert.deepEqual(
      filterAndSortLibraryGames({
        games: [g1, g2],
        searchQuery: '',
        sortMode: 'alphabetical',
        filterMode: 'running',
        spaceFilter: 'all',
        favoriteGameIds: [],
        liveStatus
      }).map((g) => g.id),
      ['g1']
    )

    assert.deepEqual(
      filterAndSortLibraryGames({
        games: [g1, g2],
        searchQuery: 'aaa',
        sortMode: 'alphabetical',
        filterMode: 'all',
        spaceFilter: '/Bottles/AAA',
        favoriteGameIds: ['g1'],
        liveStatus
      }).map((g) => g.id),
      ['g2']
    )
  })
})

describe('buildLiveStatusIndex and liveStatusEquals', () => {
  it('matches isGameLikelyRunning across 200 games and compares status equality', () => {
    const games: HomeGameItem[] = Array.from({ length: 200 }, (_, i) =>
      makeGame({
        id: `steam:${10000 + i}`,
        name: i === 42 ? 'Elden Ring' : `Game Title ${i}`,
        bottlePath: i % 2 === 0 ? '/Bottles/Gaming' : '/Bottles/Indie',
        launchKind: i % 3 === 0 ? 'program' : 'steam',
        programPath: i % 3 === 0 ? `C:\\Games\\Game${i}.exe` : null
      })
    )
    const liveStatus: LiveStatusSummary = {
      spaces: [
        {
          name: 'Gaming',
          bottlePath: '/Bottles/Gaming',
          isRunning: true,
          activeProcessCount: 2,
          activeProcesses: ['steam.exe', 'eldenring.exe', 'Game0.exe'],
          isLaunching: false,
          isPrewarming: false
        },
        {
          name: 'Indie',
          bottlePath: '/Bottles/Indie',
          isRunning: false,
          activeProcessCount: 0,
          activeProcesses: [],
          isLaunching: false,
          isPrewarming: false
        }
      ],
      steamRunning: true,
      steamUiReady: true,
      totalRunningSpaces: 1,
      totalActiveProcesses: 2,
      downloads: []
    }

    const index = buildLiveStatusIndex(liveStatus, games)
    for (const game of games) {
      const space = index.spacesByPath.get(game.bottlePath) ?? null
      assert.equal(index.runningGameIds.has(game.id), isGameLikelyRunning(game, space, games))
    }

    const clone: LiveStatusSummary = JSON.parse(JSON.stringify(liveStatus)) as LiveStatusSummary
    assert.equal(liveStatusEquals(liveStatus, clone), true)
    clone.totalActiveProcesses = 3
    assert.equal(liveStatusEquals(liveStatus, clone), false)
  })

  it('detects download name and bottleName changes and keeps compact units monotonic', () => {
    const base: LiveStatusSummary = {
      spaces: [],
      steamRunning: true,
      steamUiReady: true,
      totalRunningSpaces: 0,
      totalActiveProcesses: 0,
      downloads: [
        {
          bottleName: 'Gaming',
          bottlePath: '/Bottles/Gaming',
          appId: 570,
          name: 'Dota 2',
          bytesDownloaded: 100,
          bytesToDownload: 200,
          progress: 0.5,
          isPaused: true
        }
      ]
    }
    const nameChanged: LiveStatusSummary = JSON.parse(JSON.stringify(base)) as LiveStatusSummary
    nameChanged.downloads[0].name = 'Dota 2 Test'
    assert.equal(liveStatusEquals(base, nameChanged), false)

    const bottleNameChanged: LiveStatusSummary = JSON.parse(JSON.stringify(base)) as LiveStatusSummary
    bottleNameChanged.downloads[0].bottleName = 'Gaming Renamed'
    assert.equal(liveStatusEquals(base, bottleNameChanged), false)

    assert.equal(formatPlaytimeCompact(3_570), '1.0h')
    assert.equal(formatPlaytimeCompact(99.96 * 3_600), '100h')
    assert.equal(formatBytesCompact(1_048_575), '1.0 MB')
    assert.equal(formatBytesCompact(1_073_741_823), '1.0 GB')
    assert.equal(formatBytesCompact(99.96 * 1_048_576), '100 MB')
  })
})
