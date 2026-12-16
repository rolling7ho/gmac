import { existsSync, statSync } from 'fs'
import { join } from 'path'
import { app, BrowserWindow, dialog, ipcMain, nativeTheme, shell } from 'electron'
import {
  AppInfo,
  AppSettingsData,
  BottleConfig,
  BottleSummary,
  BridgeProgressEvent,
  GameSettingsData,
  GameSettingsTarget,
  HomeSummary,
  ImportBottlesResult,
  IPC_CHANNELS,
  LaunchHomeItemRequest,
  LaunchHomeItemResult,
  LauncherSetupResult,
  LauncherStatus,
  LiveStatusSummary,
  SystemStatus,
  ThemePreference,
  ToolkitInstallResult
} from '../shared/ipc'
import { GmacBridgeClient } from './bridge'
import { registerSupportIpcHandlers } from './ipcSupport'
import { syncRuntimeSettings } from './runtime'
import { getSystemStatus } from './systemStatus'

function emitProgress(event: BridgeProgressEvent): void {
  for (const window of BrowserWindow.getAllWindows()) {
    if (!window.isDestroyed()) {
      window.webContents.send(IPC_CHANNELS.BRIDGE_PROGRESS, event)
    }
  }
}

function wait(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

function defaultHomeSummary(pcsCount: number): HomeSummary {
  return {
    stats: {
      totalPlaytimeSeconds: 0,
      lastTwoWeeksSeconds: 0,
      gamesInstalled: 0,
      pcsCount,
      hoursHistory: [],
      recentHoursHistory: [],
      gamesHistory: []
    },
    continuePlaying: null,
    recentlyPlayed: [],
    allGames: [],
    launchers: [
      {
        id: 'steam',
        name: 'Steam',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      },
      {
        id: 'epicGames',
        name: 'Epic Games Store',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      },
      {
        id: 'battleNet',
        name: 'Battle.net',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      },
      {
        id: 'eaApp',
        name: 'EA App',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      },
      {
        id: 'rockstar',
        name: 'Rockstar Games',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      },
      {
        id: 'ubisoft',
        name: 'Ubisoft Connect',
        installed: false,
        bottleName: null,
        bottlePath: null,
        executablePath: null
      }
    ]
  }
}

function defaultBottleConfig(): BottleConfig {
  return {
    windowsVersion: 'Windows 10',
    enhancedSync: 'msync',
    avxEnabled: true,
    graphicsBackend: 'recommended',
    metalHud: false,
    dxrEnabled: true,
    shaderCacheEnabled: true,
    retinaMode: false,
    virtualDesktop: false,
    virtualDesktopResolution: '1920x1080',
    controllerCompatMode: false,
    dxvk: false,
    dxvkAsync: true,
    dxvkHud: 'off',
    dpi: 96,
    dllOverrides: [],
    audioDriver: 'auto',
    audioLatencyPreset: 'defaultPreset',
    outputDeviceMode: 'followSystem',
    pinnedDeviceName: null
  }
}

function defaultGameSettings(): GameSettingsData {
  return {
    graphicsBackend: 'inherit',
    metal4Enabled: true,
    shaderCacheEnabled: true,
    metalHud: false,
    launchArguments: '',
    locale: 'auto',
    enhancedSync: 'inherit',
    virtualDesktop: false,
    virtualDesktopResolution: '1920x1080',
    controllerCompatMode: false
  }
}

function defaultAppSettings(): AppSettingsData {
  return {
    openAtLogin: process.platform === 'darwin' ? app.getLoginItemSettings().openAtLogin : false,
    askBeforeQuitting: true,
    showMenuBarExtra: false,
    preferredTerminal: 'terminal',
    defaultWinVersion: 'Windows 10',
    defaultPcsLocation: '~/Library/Containers/com.rolling7ho.Gmac/Bottles',
    logsFolder: '~/Library/Logs/com.rolling7ho.Gmac',
    openSteamAtLaunch: false,
    gameModeEnabled: true,
    fitBelowNotch: false,
    defaultGraphicsBackend: 'recommended',
    logRetentionDays: 7,
    autoCheckAppUpdates: true,
    autoCheckEngineUpdates: true
  }
}

function expandHomePath(targetPath: string): string {
  if (targetPath.startsWith('~/')) {
    return join(app.getPath('home'), targetPath.slice(2))
  }
  return targetPath
}

export interface StartupPrefetch {
  bottles?: Promise<BottleSummary[]>
  homeSummary?: Promise<HomeSummary | null>
  settings?: Promise<Omit<AppSettingsData, 'openAtLogin'> | null>
}

export function registerIpcHandlers(
  bridge: GmacBridgeClient,
  startupPrefetch: StartupPrefetch = {}
): void {
  registerSupportIpcHandlers(bridge)
  let freshBottles: BottleSummary[] = []
  let freshAppSettings: AppSettingsData | null = null
  const getFreshAppSettings = (): AppSettingsData => {
    if (!freshAppSettings) {
      freshAppSettings = defaultAppSettings()
    }
    return freshAppSettings
  }
  const freshBottleConfigs = new Map<string, BottleConfig>()
  const freshGameSettings = new Map<string, GameSettingsData>()
  let pendingBottles = startupPrefetch.bottles
  let pendingHomeSummary = startupPrefetch.homeSummary
  let pendingSettings = startupPrefetch.settings

  const invalidateStartupPrefetch = () => {
    pendingBottles = undefined
    pendingHomeSummary = undefined
    pendingSettings = undefined
  }

  bridge.onProgress((event) => {
    emitProgress(event)
  })

  ipcMain.handle(IPC_CHANNELS.GET_APP_INFO, (): AppInfo => {
    return {
      name: app.getName(),
      version: app.getVersion(),
      platform: process.platform,
      arch: process.arch,
      versions: {
        electron: process.versions.electron,
        chrome: process.versions.chrome,
        node: process.versions.node
      }
    }
  })

  ipcMain.handle(IPC_CHANNELS.OPEN_EXTERNAL_URL, async (_event, targetUrl: string): Promise<void> => {
    const parsed = new URL(targetUrl)
    if (parsed.protocol !== 'https:') {
      throw new Error('Only HTTPS URLs may be opened externally')
    }
    await shell.openExternal(parsed.toString())
  })

  ipcMain.handle(IPC_CHANNELS.GET_SYSTEM_STATUS, async (): Promise<SystemStatus> => {
    if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
      return await getSystemStatus()
    }
    try {
      return await bridge.request<SystemStatus>('system.status')
    } catch {
      return await getSystemStatus()
    }
  })

  ipcMain.handle(IPC_CHANNELS.LIST_BOTTLES, async (): Promise<BottleSummary[]> => {
    if (process.env.GMAC_FRESH_INSTALL === '1') {
      return [...freshBottles]
    }
    if (!bridge.isAvailable()) {
      return []
    }
    if (pendingBottles) {
      const prefetched = pendingBottles
      pendingBottles = undefined
      return await prefetched
    }
    try {
      return await bridge.request<BottleSummary[]>('library.list')
    } catch {
      return []
    }
  })

  ipcMain.handle(IPC_CHANNELS.GET_HOME_SUMMARY, async (): Promise<HomeSummary> => {
    if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
      return defaultHomeSummary(freshBottles.length)
    }
    if (pendingHomeSummary) {
      const prefetched = pendingHomeSummary
      pendingHomeSummary = undefined
      const summary = await prefetched
      if (summary) {
        return summary
      }
    }
    try {
      return await bridge.request<HomeSummary>('home.summary')
    } catch {
      return defaultHomeSummary(0)
    }
  })

  ipcMain.handle(
    IPC_CHANNELS.LAUNCH_HOME_ITEM,
    async (_event, request: LaunchHomeItemRequest): Promise<LaunchHomeItemResult> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        return { launched: true, alreadyRunning: false }
      }
      return await bridge.request<LaunchHomeItemResult>('home.launch', {
        bottlePath: request.bottlePath,
        launchKind: request.launchKind,
        ...(request.steamAppId != null ? { steamAppId: request.steamAppId } : {}),
        ...(request.programPath ? { programPath: request.programPath } : {})
      })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.GET_LAUNCHER_STATUS,
    async (
      _event,
      bottlePath?: string | null,
      programName?: string | null,
      steamAppId?: number | null
    ): Promise<LauncherStatus> => {
      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        return {
          steamRunning: false,
          steamUiReady: false,
          steamLaunching: false,
          wineserverRunning: false,
          activeWineProcesses: 0,
          programRunning: null,
          chainedLauncherRunning: false
        }
      }
      try {
        const params: Record<string, unknown> = {}
        if (bottlePath) {
          params.bottlePath = bottlePath
        }
        if (programName) {
          params.programName = programName
        }
        if (typeof steamAppId === 'number') {
          params.steamAppId = steamAppId
        }
        return await bridge.request<LauncherStatus>('home.launcherStatus', params)
      } catch {
        return {
          steamRunning: false,
          steamUiReady: false,
          steamLaunching: false,
          wineserverRunning: false,
          activeWineProcesses: 0,
          programRunning: null,
          chainedLauncherRunning: false
        }
      }
    }
  )

  ipcMain.handle(IPC_CHANNELS.GET_LIVE_STATUS, async (): Promise<LiveStatusSummary> => {
    const emptyStatus: LiveStatusSummary = {
      spaces: [],
      steamRunning: false,
      steamUiReady: false,
      totalRunningSpaces: 0,
      totalActiveProcesses: 0,
      downloads: []
    }
    if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
      return emptyStatus
    }
    try {
      return await bridge.request<LiveStatusSummary>('home.liveStatus')
    } catch {
      return emptyStatus
    }
  })

  ipcMain.handle(
    IPC_CHANNELS.CREATE_BOTTLE,
    async (_event, name: string, icon?: string | null): Promise<BottleSummary> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        const trimmed = name.trim()
        if (!trimmed) {
          throw new Error('Space name is required.')
        }
        const created: BottleSummary = {
          name: trimmed,
          path: `/tmp/gmac-fresh-pc-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
          windowsVersion: 'Windows 10',
          graphicsBackend: 'Recommended',
          isAvailable: true,
          icon: icon ?? 'pc'
        }
        freshBottles = [...freshBottles, created]
        return created
      }
      return await bridge.request<BottleSummary>('bottles.create', {
        name,
        ...(icon ? { icon } : {})
      })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.RENAME_BOTTLE,
    async (_event, path: string, name: string): Promise<BottleSummary> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        const trimmed = name.trim()
        if (!trimmed) {
          throw new Error('Space name is required.')
        }
        const index = freshBottles.findIndex((bottle) => bottle.path === path)
        if (index === -1) {
          throw new Error('Space not found.')
        }
        const updated = { ...freshBottles[index], name: trimmed }
        freshBottles = freshBottles.map((bottle, idx) => (idx === index ? updated : bottle))
        return updated
      }
      return await bridge.request<BottleSummary>('bottles.rename', { path, name })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.DELETE_BOTTLE,
    async (_event, path: string): Promise<{ deleted: boolean }> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        freshBottles = freshBottles.filter((bottle) => bottle.path !== path)
        return { deleted: true }
      }
      return await bridge.request<{ deleted: boolean }>('bottles.delete', { path })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.SET_BOTTLE_ICON,
    async (_event, path: string, icon: string): Promise<{ path: string; icon: string }> => {
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        freshBottles = freshBottles.map((bottle) =>
          bottle.path === path ? { ...bottle, icon } : bottle
        )
        return { path, icon }
      }
      return await bridge.request<{ path: string; icon: string }>('bottles.setIcon', {
        path,
        icon
      })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.REORDER_BOTTLES,
    async (_event, paths: string[]): Promise<{ paths: string[] }> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        const byPath = new Map(freshBottles.map((bottle) => [bottle.path, bottle]))
        const reordered: BottleSummary[] = []
        for (const entryPath of paths) {
          const item = byPath.get(entryPath)
          if (item) {
            reordered.push(item)
            byPath.delete(entryPath)
          }
        }
        for (const remaining of byPath.values()) {
          reordered.push(remaining)
        }
        freshBottles = reordered
        return { paths: freshBottles.map((bottle) => bottle.path) }
      }
      return await bridge.request<{ paths: string[] }>('bottles.reorder', { paths })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.GET_BOTTLE_CONFIG,
    async (_event, bottlePath: string): Promise<BottleConfig> => {
      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        return freshBottleConfigs.get(bottlePath) ?? defaultBottleConfig()
      }
      return await bridge.request<BottleConfig>('bottles.getConfig', { path: bottlePath })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.UPDATE_BOTTLE_CONFIG,
    async (_event, bottlePath: string, patch: Partial<BottleConfig>): Promise<BottleConfig> => {
      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        const current = freshBottleConfigs.get(bottlePath) ?? defaultBottleConfig()
        const updated = { ...current, ...patch }
        freshBottleConfigs.set(bottlePath, updated)
        return updated
      }
      return await bridge.request<BottleConfig>('bottles.updateConfig', {
        path: bottlePath,
        ...patch
      })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.GET_GAME_SETTINGS,
    async (_event, target: GameSettingsTarget): Promise<GameSettingsData> => {
      const key = `${target.bottlePath}:${target.launchKind}:${String(target.steamAppId ?? target.programPath ?? '')}`
      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        return freshGameSettings.get(key) ?? defaultGameSettings()
      }
      return await bridge.request<GameSettingsData>('games.getSettings', {
        bottlePath: target.bottlePath,
        launchKind: target.launchKind,
        ...(target.steamAppId != null ? { steamAppId: target.steamAppId } : {}),
        ...(target.programPath ? { programPath: target.programPath } : {})
      })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.UPDATE_GAME_SETTINGS,
    async (
      _event,
      target: GameSettingsTarget,
      patch: Partial<GameSettingsData> & { reset?: boolean }
    ): Promise<GameSettingsData> => {
      const key = `${target.bottlePath}:${target.launchKind}:${String(target.steamAppId ?? target.programPath ?? '')}`
      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        const updated = patch.reset
          ? defaultGameSettings()
          : { ...(freshGameSettings.get(key) ?? defaultGameSettings()), ...patch }
        freshGameSettings.set(key, updated)
        return updated
      }
      return await bridge.request<GameSettingsData>('games.updateSettings', {
        bottlePath: target.bottlePath,
        launchKind: target.launchKind,
        ...(target.steamAppId != null ? { steamAppId: target.steamAppId } : {}),
        ...(target.programPath ? { programPath: target.programPath } : {}),
        ...patch
      })
    }
  )

  ipcMain.handle(IPC_CHANNELS.GET_APP_SETTINGS, async (): Promise<AppSettingsData> => {
    const loginItem =
      process.platform === 'darwin' ? app.getLoginItemSettings().openAtLogin : false
    if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
      return { ...getFreshAppSettings(), openAtLogin: loginItem }
    }
    try {
      const prefetched = pendingSettings ? await pendingSettings : null
      pendingSettings = undefined
      const bridgeSettings =
        prefetched ?? (await bridge.request<Omit<AppSettingsData, 'openAtLogin'>>('settings.get'))
      return { ...bridgeSettings, openAtLogin: loginItem }
    } catch {
      return { ...defaultAppSettings(), openAtLogin: loginItem }
    }
  })

  ipcMain.handle(
    IPC_CHANNELS.UPDATE_APP_SETTINGS,
    async (_event, patch: Partial<AppSettingsData>): Promise<AppSettingsData> => {
      pendingSettings = undefined
      if (typeof patch.openAtLogin === 'boolean' && process.platform === 'darwin') {
        app.setLoginItemSettings({ openAtLogin: patch.openAtLogin })
      }
      const openAtLogin =
        process.platform === 'darwin' ? app.getLoginItemSettings().openAtLogin : false

      if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
        freshAppSettings = { ...getFreshAppSettings(), ...patch, openAtLogin }
        syncRuntimeSettings(freshAppSettings, bridge)
        return freshAppSettings
      }

      const { openAtLogin: _ignoredLogin, logsFolder: _ignoredLogs, ...bridgePatch } = patch
      const updated = await bridge.request<Omit<AppSettingsData, 'openAtLogin'>>(
        'settings.update',
        bridgePatch
      )
      syncRuntimeSettings(updated, bridge)
      return { ...updated, openAtLogin }
    }
  )

  ipcMain.handle(IPC_CHANNELS.CLEAR_SHADER_CACHES, async (): Promise<{ cleared: boolean }> => {
    if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
      return { cleared: true }
    }
    return await bridge.request<{ cleared: boolean }>('settings.clearShaderCaches')
  })

  ipcMain.handle(
    IPC_CHANNELS.SET_THEME_PREFERENCE,
    (_event, theme: ThemePreference): { theme: ThemePreference } => {
      nativeTheme.themeSource = theme
      return { theme }
    }
  )

  ipcMain.handle(IPC_CHANNELS.PICK_TOOLKIT_FILE, async (): Promise<string | null> => {
    const focused = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0]
    const options: Electron.OpenDialogOptions = {
      title: 'Select Apple Game Porting Toolkit',
      properties: ['openFile', 'openDirectory'],
      filters: [{ name: 'Disk Image', extensions: ['dmg'] }]
    }
    const result = focused
      ? await dialog.showOpenDialog(focused, options)
      : await dialog.showOpenDialog(options)

    if (result.canceled || result.filePaths.length === 0) {
      return null
    }
    return result.filePaths[0]
  })

  ipcMain.handle(
    IPC_CHANNELS.PICK_EXECUTABLE_FILE,
    async (_event, defaultPath?: string): Promise<string | null> => {
      const focused = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0]
      const options: Electron.OpenDialogOptions = {
        title: 'Run Windows Program',
        properties: ['openFile'],
        filters: [
          { name: 'Windows Programs', extensions: ['exe', 'msi', 'bat', 'msix', 'appx'] }
        ],
        ...(defaultPath && existsSync(defaultPath) ? { defaultPath } : {})
      }
      const result = focused
        ? await dialog.showOpenDialog(focused, options)
        : await dialog.showOpenDialog(options)

      if (result.canceled || result.filePaths.length === 0) {
        return null
      }
      return result.filePaths[0]
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.PICK_FOLDER,
    async (_event, defaultPath?: string): Promise<string | null> => {
      const focused = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0]
      const options: Electron.OpenDialogOptions = {
        title: 'Choose Folder',
        properties: ['openDirectory', 'createDirectory'],
        ...(defaultPath && existsSync(defaultPath) ? { defaultPath } : {})
      }
      const result = focused
        ? await dialog.showOpenDialog(focused, options)
        : await dialog.showOpenDialog(options)

      if (result.canceled || result.filePaths.length === 0) {
        return null
      }
      return result.filePaths[0]
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.SHOW_IN_FINDER,
    async (_event, targetPath: string): Promise<{ opened: boolean }> => {
      const resolved = expandHomePath(targetPath)
      if (process.env.GMAC_FRESH_INSTALL === '1' || !resolved || !existsSync(resolved)) {
        return { opened: false }
      }
      if (statSync(resolved).isDirectory()) {
        const err = await shell.openPath(resolved)
        return { opened: err === '' }
      }
      shell.showItemInFolder(resolved)
      return { opened: true }
    }
  )

  ipcMain.handle(IPC_CHANNELS.INSTALL_ENGINE, async (): Promise<{ installed: boolean }> => {
    if (process.env.GMAC_FRESH_INSTALL === '1') {
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'rosetta', status: 'installing' }
      })
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'engine', status: 'installing', progress: 0 }
      })
      await wait(550)
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'rosetta', status: 'installed' }
      })
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'engine', status: 'installing', progress: 35 }
      })
      await wait(500)
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'engine', status: 'installing', progress: 72 }
      })
      await wait(500)
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'engine', status: 'installing', progress: 96 }
      })
      await wait(450)
      emitProgress({
        requestMethod: 'engine.install',
        data: { component: 'engine', status: 'installed', progress: 100 }
      })
      return { installed: true }
    }

    return await bridge.request<{ installed: boolean }>('engine.install')
  })

  ipcMain.handle(
    IPC_CHANNELS.INSTALL_TOOLKIT,
    async (_event, toolkitPath: string): Promise<ToolkitInstallResult> => {
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        await wait(900)
        return { installed: true, version: '4.0b3' }
      }
      return await bridge.request<ToolkitInstallResult>('gptk.install', { path: toolkitPath })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.SET_DEFAULT_GRAPHICS,
    async (_event, choice: string): Promise<{ choice: string }> => {
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        return { choice }
      }
      return await bridge.request<{ choice: string }>('graphics.setDefault', { choice })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.IMPORT_LEGACY_BOTTLES,
    async (_event, paths: string[]): Promise<ImportBottlesResult> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        return { importedCount: paths.length }
      }
      return await bridge.request<ImportBottlesResult>('bottles.importLegacy', { paths })
    }
  )

  ipcMain.handle(
    IPC_CHANNELS.SETUP_LAUNCHER,
    async (_event, launcher: string, graphicsChoice: string): Promise<LauncherSetupResult> => {
      invalidateStartupPrefetch()
      if (process.env.GMAC_FRESH_INSTALL === '1') {
        emitProgress({
          requestMethod: 'launcher.setup',
          data: { component: 'launcher', stage: 'creating' }
        })
        await wait(700)
        emitProgress({
          requestMethod: 'launcher.setup',
          data: { component: 'launcher', stage: 'downloading' }
        })
        await wait(750)
        emitProgress({
          requestMethod: 'launcher.setup',
          data: { component: 'launcher', stage: 'installing' }
        })
        await wait(750)
        emitProgress({
          requestMethod: 'launcher.setup',
          data: { component: 'launcher', stage: 'done' }
        })
        return { bottlePath: '', launcher }
      }

      return await bridge.request<LauncherSetupResult>('launcher.setup', {
        launcher,
        graphicsChoice
      })
    }
  )
}
