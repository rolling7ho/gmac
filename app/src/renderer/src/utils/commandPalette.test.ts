import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { BottleSummary, HomeGameItem, HomeLauncherItem, LiveStatusSummary } from '../../../shared/ipc'
import { buildCommandPaletteItems, filterCommandPaletteItems } from './commandPalette.ts'

const sampleGames: HomeGameItem[] = [
  {
    id: 'steam:1091500',
    name: 'Cyberpunk 2077',
    bottleName: 'AAA',
    bottlePath: '/Bottles/AAA',
    launchKind: 'steam',
    steamAppId: 1091500,
    programPath: 'C:\\Cyberpunk2077.exe',
    totalPlaytimeSeconds: 7200,
    lastTwoWeeksSeconds: 3600,
    lastPlayedIso: '2026-12-01T12:00:00Z',
    artworkDataUrl: null,
    portraitArtworkDataUrl: null,
    logoDataUrl: null
  }
]

const samplePcs: BottleSummary[] = [
  {
    name: 'AAA',
    path: '/Bottles/AAA',
    windowsVersion: 'Windows 10',
    graphicsBackend: 'd3dMetal',
    isAvailable: true,
    icon: 'pc'
  }
]

const sampleLaunchers: HomeLauncherItem[] = [
  {
    id: 'steam',
    name: 'Steam',
    installed: true,
    bottleName: 'AAA',
    bottlePath: '/Bottles/AAA',
    executablePath: 'C:\\Steam\\steam.exe'
  }
]

describe('commandPalette', () => {
  it('builds game, space, launcher, navigation, and running stop-all items', () => {
    const liveStatus: LiveStatusSummary = {
      spaces: [
        {
          name: 'AAA',
          bottlePath: '/Bottles/AAA',
          isRunning: true,
          activeProcessCount: 1,
          activeProcesses: ['Cyberpunk2077.exe'],
          isLaunching: false,
          isPrewarming: false
        }
      ],
      steamRunning: true,
      steamUiReady: true,
      totalRunningSpaces: 1,
      totalActiveProcesses: 1,
      downloads: []
    }

    const items = buildCommandPaletteItems({
      games: sampleGames,
      pcs: samplePcs,
      launchers: sampleLaunchers,
      liveStatus,
      isSidebarCollapsed: false
    })

    assert.equal(items.some((item) => item.id === 'action:stop-all'), true)
    assert.equal(items.some((item) => item.id === 'game:run:steam:1091500' && item.title === 'Stop Cyberpunk 2077'), true)
    assert.equal(items.some((item) => item.id === 'nav:tools:diagnostics'), true)
  })

  it('ranks prefix matches ahead of substring matches', () => {
    const items = buildCommandPaletteItems({
      games: sampleGames,
      pcs: samplePcs,
      launchers: sampleLaunchers,
      liveStatus: null,
      isSidebarCollapsed: false
    })

    const results = filterCommandPaletteItems(items, 'cyberpunk')
    assert.ok(results.length >= 2)
    assert.equal(results[0]?.title, 'Cyberpunk 2077')

    const diagnosticsResults = filterCommandPaletteItems(items, 'diagnostics')
    assert.equal(diagnosticsResults[0]?.id, 'nav:tools:diagnostics')
  })
})
