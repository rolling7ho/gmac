import { existsSync, readFileSync } from 'fs'
import { enableCompileCache } from 'module'
import { homedir } from 'os'
import { join } from 'path'
import { app, BrowserWindow, Menu, nativeImage, nativeTheme, session, shell } from 'electron'

try {
  enableCompileCache()
} catch {
  // Ignore compile cache initialization failures on read-only environments.
}
import { AppScreen, AppSettingsData, BottleSummary, HomeSummary, IPC_CHANNELS } from '../shared/ipc'
import { GmacBridgeClient } from './bridge'
import { registerIpcHandlers, type StartupPrefetch } from './ipc'
import { checkUpdatesAndBroadcast, initializeAppRuntime } from './runtime'

function resolveInitialScreenFast(bridge: GmacBridgeClient): AppScreen {
  const requested = process.env.GMAC_SCREEN?.trim().toLowerCase()
  if (requested === 'home' || requested === 'onboarding') {
    return requested
  }
  if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
    return 'onboarding'
  }
  const home = homedir()
  const librariesDir = join(home, 'Library', 'Application Support', 'com.rolling7ho.Gmac', 'Libraries')
  if (
    existsSync(join(librariesDir, 'WhiskyWineVersion.plist')) &&
    existsSync(join(librariesDir, 'Wine', 'bin', 'wine64'))
  ) {
    return 'home'
  }
  const bottleRegistry = join(home, 'Library', 'Containers', 'com.rolling7ho.Gmac', 'BottleVM.plist')
  if (existsSync(bottleRegistry)) {
    try {
      const raw = readFileSync(bottleRegistry, 'utf8')
      if (raw.includes('file://') || raw.includes('<string>/')) {
        return 'home'
      }
    } catch {
      // Ignore unreadable registry and fall back to onboarding.
    }
  }
  return 'onboarding'
}

function createStartupPrefetch(bridge: GmacBridgeClient, initialScreen: AppScreen): StartupPrefetch {
  if (process.env.GMAC_FRESH_INSTALL === '1' || !bridge.isAvailable()) {
    return {}
  }

  const settings = bridge.request<Omit<AppSettingsData, 'openAtLogin'>>('settings.get').catch(() => null)
  if (initialScreen !== 'home' || process.env.GMAC_MOCK_UI === '1') {
    return { settings }
  }

  return {
    bottles: bridge.request<BottleSummary[]>('library.list').catch(() => []),
    homeSummary: bridge.request<HomeSummary>('home.summary').catch(() => null),
    settings
  }
}

function resolveAppIconPath(): string | undefined {
  const candidates = [
    join(__dirname, '../../resources/icon.png'),
    join(process.resourcesPath, 'icon.png')
  ]
  return candidates.find((candidate) => existsSync(candidate))
}

function configureApplicationMenu(): void {
  if (process.platform !== 'darwin') {
    return
  }

  const template: Electron.MenuItemConstructorOptions[] = [
    {
      label: 'Gmac',
      submenu: [
        { role: 'about', label: 'About Gmac' },
        {
          label: 'Check for Updates...',
          click: () => {
            void checkUpdatesAndBroadcast()
          }
        },
        { type: 'separator' },
        { role: 'services' },
        { type: 'separator' },
        { role: 'hide', label: 'Hide Gmac' },
        { role: 'hideOthers' },
        { role: 'unhide' },
        { type: 'separator' },
        { role: 'quit', label: 'Quit Gmac' }
      ]
    },
    { role: 'editMenu' },
    { role: 'viewMenu' },
    { role: 'windowMenu' }
  ]

  Menu.setApplicationMenu(Menu.buildFromTemplate(template))
}

app.setName('Gmac')
app.commandLine.appendSwitch(
  'disable-features',
  'MediaRouter,HardwareMediaKeyHandling,SpareRendererForSitePerProcess,BackForwardCache,AutofillServerCommunication,OptimizationHints,Translate'
)
const bridgeClient = new GmacBridgeClient()
const initialBootScreen = resolveInitialScreenFast(bridgeClient)
const initialStartupPrefetch = createStartupPrefetch(bridgeClient, initialBootScreen)

function buildContentSecurityPolicy(rendererUrl: string | undefined): string {
  if (rendererUrl) {
    const devOrigin = new URL(rendererUrl).origin
    const wsOrigin = devOrigin.replace(/^http/, 'ws')
    return [
      `default-src 'self' ${devOrigin}`,
      `script-src 'self' 'unsafe-inline' ${devOrigin}`,
      `style-src 'self' 'unsafe-inline' ${devOrigin}`,
      `connect-src 'self' ${devOrigin} ${wsOrigin}`,
      `img-src 'self' data: ${devOrigin}`,
      `font-src 'self' data: ${devOrigin}`
    ].join('; ')
  }

  return [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    "font-src 'self' data:"
  ].join('; ')
}

function configureContentSecurityPolicy(): void {
  const rendererUrl = !app.isPackaged ? process.env.ELECTRON_RENDERER_URL : undefined
  const cspHeader = buildContentSecurityPolicy(rendererUrl)

  session.defaultSession.webRequest.onHeadersReceived(
    { urls: ['*://*/*', 'file://*/*'], types: ['mainFrame'] },
    (details, callback) => {
      callback({
        responseHeaders: {
          ...details.responseHeaders,
          'Content-Security-Policy': [cspHeader]
        }
      })
    }
  )
}

function createMainWindow(iconPath: string | undefined, initialScreen: AppScreen): BrowserWindow {
  const isMac = process.platform === 'darwin'
  const rendererUrl = !app.isPackaged ? process.env.ELECTRON_RENDERER_URL : undefined
  const allowedDevOrigin = rendererUrl ? new URL(rendererUrl).origin : null

  const mainWindow = new BrowserWindow({
    width: 1120,
    height: 740,
    minWidth: 800,
    minHeight: 560,
    show: false,
    title: 'Gmac',
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#121010' : '#ffffff',
    ...(iconPath ? { icon: iconPath } : {}),
    ...(isMac
      ? {
          titleBarStyle: 'hiddenInset' as const,
          trafficLightPosition: { x: 16, y: 16 }
        }
      : {}),
    webPreferences: {
      preload: join(__dirname, '../preload/index.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      backgroundThrottling: true
    }
  })

  const notifyActivity = (active: boolean) => {
    if (!mainWindow.isDestroyed()) {
      mainWindow.webContents.send(IPC_CHANNELS.WINDOW_ACTIVITY, active)
    }
  }
  mainWindow.on('focus', () => notifyActivity(true))
  mainWindow.on('show', () => notifyActivity(true))
  mainWindow.on('restore', () => notifyActivity(true))
  mainWindow.on('blur', () => notifyActivity(false))
  mainWindow.on('hide', () => notifyActivity(false))
  mainWindow.on('minimize', () => notifyActivity(false))

  mainWindow.once('ready-to-show', () => {
    mainWindow.show()
  })

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    try {
      const parsed = new URL(url)
      if (parsed.protocol === 'https:') {
        void shell.openExternal(parsed.toString())
      }
    } catch {
      // Ignore malformed popup URLs.
    }
    return { action: 'deny' }
  })

  mainWindow.webContents.on('will-navigate', (event, targetUrl) => {
    try {
      const parsed = new URL(targetUrl)
      if (allowedDevOrigin) {
        if (parsed.origin !== allowedDevOrigin) {
          event.preventDefault()
        }
      } else if (parsed.protocol !== 'file:') {
        event.preventDefault()
      }
    } catch {
      event.preventDefault()
    }
  })

  const mockUi = process.env.GMAC_MOCK_UI === '1'

  if (rendererUrl) {
    const targetUrl = new URL(rendererUrl)
    targetUrl.searchParams.set('screen', initialScreen)
    if (mockUi) {
      targetUrl.searchParams.set('mock', '1')
    }
    void mainWindow.loadURL(targetUrl.toString())
  } else {
    void mainWindow.loadFile(join(__dirname, '../renderer/index.html'), {
      query: { screen: initialScreen, ...(mockUi ? { mock: '1' } : {}) }
    })
  }

  return mainWindow
}

void app.whenReady().then(() => {
  app.setAccessibilitySupportEnabled(true)
  const iconPath = resolveAppIconPath()
  configureContentSecurityPolicy()
  registerIpcHandlers(bridgeClient, initialStartupPrefetch)
  createMainWindow(iconPath, initialBootScreen)

  const showOrCreateWindow = () => {
    const existing = BrowserWindow.getAllWindows()[0]
    if (existing && !existing.isDestroyed()) {
      if (existing.isMinimized()) existing.restore()
      existing.show()
      existing.focus()
      return
    }
    createMainWindow(iconPath, resolveInitialScreenFast(bridgeClient))
  }

  setImmediate(() => {
    if (process.platform === 'darwin' && !app.isPackaged && iconPath) {
      const dockIcon = nativeImage.createFromPath(iconPath)
      if (!dockIcon.isEmpty()) {
        app.dock?.setIcon(dockIcon)
      }
    }
    app.setAboutPanelOptions({
      applicationName: 'Gmac',
      applicationVersion: app.getVersion(),
      ...(iconPath ? { iconPath } : {})
    })
    configureApplicationMenu()
    initializeAppRuntime(
      bridgeClient,
      showOrCreateWindow,
      iconPath,
      initialStartupPrefetch.settings,
      initialStartupPrefetch.homeSummary
    )
  })

  app.on('activate', () => {
    showOrCreateWindow()
  })
})

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    app.quit()
  }
})
