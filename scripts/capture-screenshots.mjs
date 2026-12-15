#!/usr/bin/env node
/*
 * capture-screenshots.mjs
 * Gmac
 *
 * This file is part of Gmac, a fork of Whisky.
 *
 * Gmac is free software: you can redistribute it and/or modify it under the terms
 * of the GNU General Public License as published by the Free Software Foundation,
 * either version 3 of the License, or (at your option) any later version.
 *
 * Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 * without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
 * See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with Gmac.
 * If not, see https://www.gnu.org/licenses/.
 *
 * Captures light and dark screenshots of the Gmac Library and Overview views
 * using Vite and headless Google Chrome for the website and README documentation.
 *
 * Usage: node scripts/capture-screenshots.mjs
 */

import { execFileSync, spawn } from 'node:child_process'
import { copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { dirname, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const __dirname = dirname(fileURLToPath(import.meta.url))
const REPO_ROOT = resolve(__dirname, '..')
const CHROME_PATH = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const APP_PKG_PATH = resolve(REPO_ROOT, 'app/package.json')
const RENDERER_ROOT = resolve(REPO_ROOT, 'app/src/renderer')

const MOCK_SPACES = [
  {
    name: 'Night City Rig',
    path: '/mock/bottles/night-city',
    windowsVersion: 'Windows 11',
    graphicsBackend: 'DirectX 12',
    isAvailable: true,
    icon: 'gamepad'
  },
  {
    name: 'Steam',
    path: '/mock/bottles/steam',
    windowsVersion: 'Windows 10',
    graphicsBackend: 'Automatic',
    isAvailable: true,
    icon: 'steam'
  },
  {
    name: 'Indie Vault',
    path: '/mock/bottles/indie-vault',
    windowsVersion: 'Windows 10',
    graphicsBackend: 'DirectX 11',
    isAvailable: true,
    icon: 'pc'
  }
]

const CAPTURES = [
  {
    name: 'library-light',
    view: 'library',
    theme: 'light',
    width: 1280,
    height: 640,
    targetSize: { width: 1800, height: 900 },
    outputs: ['dist/pages/library.png', 'images/library.png']
  },
  {
    name: 'library-dark',
    view: 'library',
    theme: 'dark',
    width: 1280,
    height: 640,
    targetSize: { width: 1800, height: 900 },
    outputs: ['dist/pages/library-dark.png', 'images/library-dark.png']
  },
  {
    name: 'statistics-light',
    view: 'home',
    theme: 'light',
    width: 1280,
    height: 768,
    targetWidth: 1800,
    outputs: ['images/statistics.png']
  },
  {
    name: 'statistics-dark',
    view: 'home',
    theme: 'dark',
    width: 1280,
    height: 768,
    targetWidth: 1800,
    outputs: ['images/statistics-dark.png']
  }
]

function buildPreloadScript(theme, appVersion) {
  const payload = JSON.stringify({ theme, appVersion, spaces: MOCK_SPACES })
  return `(() => {
    const { theme, appVersion, spaces } = ${payload};
    try {
      window.localStorage.setItem('gmac.theme', theme);
      window.localStorage.setItem('gmac.library.layoutMode', 'grid');
      window.localStorage.setItem('gmac.library.sortMode', 'alphabetical');
      window.localStorage.setItem('gmac.sidebarWidth', '232');
      window.localStorage.setItem('gmac.sidebarCollapsed', '0');
      window.localStorage.setItem('gmac.favoriteGameIds', '[]');
    } catch {
      // Ignore storage failures.
    }

    const noopUnsubscribe = () => () => {};
    window.gmac = {
      getAppInfo: async () => ({
        name: 'Gmac',
        version: appVersion,
        platform: 'darwin',
        arch: 'arm64',
        versions: {
          electron: '45.5.0',
          chrome: '136.0.0',
          node: '${process.versions.node}'
        }
      }),
      listBottles: async () => spaces,
      getHomeSummary: async () => null,
      getLiveStatus: async () => ({
        spaces: [],
        downloads: [],
        totalRunningSpaces: 0,
        totalActiveProcesses: 0
      }),
      getLauncherStatus: async () => ({
        steamRunning: false,
        steamLaunching: false,
        steamUiReady: false,
        programRunning: false,
        wineserverRunning: false
      }),
      setThemePreference: async () => {},
      onWindowActivity: noopUnsubscribe,
      onBridgeProgress: noopUnsubscribe,
      onUpdateStatus: noopUnsubscribe
    };

    const injectWindowChrome = () => {
      if (!document.head || !document.body) {
        return;
      }
      if (!document.getElementById('gmac-screenshot-style')) {
        const style = document.createElement('style');
        style.id = 'gmac-screenshot-style';
        style.textContent = '::-webkit-scrollbar { display: none !important; } * { scrollbar-width: none !important; }';
        document.head.appendChild(style);
      }
      if (!document.getElementById('gmac-traffic-lights')) {
        const lights = document.createElement('div');
        lights.id = 'gmac-traffic-lights';
        lights.setAttribute('aria-hidden', 'true');
        Object.assign(lights.style, {
          position: 'fixed',
          left: '16px',
          top: '16px',
          zIndex: '9999',
          display: 'flex',
          gap: '8px',
          pointerEvents: 'none'
        });
        const ring = theme === 'dark'
          ? 'inset 0 0 0 0.5px rgba(255,255,255,0.12)'
          : 'inset 0 0 0 0.5px rgba(0,0,0,0.14)';
        for (const color of ['#FF5F57', '#FEBC2E', '#28C840']) {
          const dot = document.createElement('span');
          Object.assign(dot.style, {
            width: '12px',
            height: '12px',
            borderRadius: '9999px',
            backgroundColor: color,
            boxShadow: ring,
            display: 'block'
          });
          lights.appendChild(dot);
        }
        document.body.appendChild(lights);
      }
    };

    if (document.readyState === 'loading') {
      window.addEventListener('DOMContentLoaded', injectWindowChrome, { once: true });
    } else {
      injectWindowChrome();
    }
  })();`
}

class CdpClient {
  constructor(wsUrl) {
    this.wsUrl = wsUrl
    this.nextId = 1
    this.pending = new Map()
    this.eventListeners = new Map()
    this.ws = null
  }

  async connect() {
    this.ws = new WebSocket(this.wsUrl)
    await new Promise((resolvePromise, reject) => {
      this.ws.addEventListener('open', () => resolvePromise(), { once: true })
      this.ws.addEventListener('error', (event) => reject(event.error || new Error('WebSocket error')), { once: true })
    })
    this.ws.addEventListener('message', (event) => {
      const msg = JSON.parse(String(event.data))
      if (msg.id !== undefined) {
        const entry = this.pending.get(msg.id)
        if (!entry) {
          return
        }
        this.pending.delete(msg.id)
        if (msg.error) {
          entry.reject(new Error(`${entry.method} failed: ${msg.error.message}`))
        } else {
          entry.resolve(msg.result)
        }
      } else if (msg.method) {
        const listeners = this.eventListeners.get(msg.method)
        if (listeners) {
          for (const listener of [...listeners]) {
            listener(msg.params, msg.sessionId)
          }
        }
      }
    })
  }

  send(method, params = {}, sessionId = undefined) {
    const id = this.nextId++
    const payload = { id, method, params }
    if (sessionId) {
      payload.sessionId = sessionId
    }
    return new Promise((resolvePromise, reject) => {
      this.pending.set(id, { resolve: resolvePromise, reject, method })
      this.ws.send(JSON.stringify(payload))
    })
  }

  onceEvent(method, predicate = () => true, timeoutMs = 15_000) {
    return new Promise((resolvePromise, reject) => {
      const timer = setTimeout(() => {
        remove()
        reject(new Error(`Timed out waiting for CDP event ${method}`))
      }, timeoutMs)
      const handler = (params, sessionId) => {
        if (predicate(params, sessionId)) {
          clearTimeout(timer)
          remove()
          resolvePromise({ params, sessionId })
        }
      }
      const remove = () => {
        const set = this.eventListeners.get(method)
        if (set) {
          set.delete(handler)
        }
      }
      if (!this.eventListeners.has(method)) {
        this.eventListeners.set(method, new Set())
      }
      this.eventListeners.get(method).add(handler)
    })
  }

  close() {
    if (this.ws && this.ws.readyState < WebSocket.CLOSING) {
      this.ws.close()
    }
  }
}

async function launchChrome(userDataDir) {
  const args = [
    '--headless=new',
    '--remote-debugging-port=0',
    `--user-data-dir=${userDataDir}`,
    '--hide-scrollbars',
    '--force-color-profile=srgb',
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-gpu'
  ]
  const child = spawn(CHROME_PATH, args, { stdio: ['ignore', 'ignore', 'pipe'] })
  const wsUrl = await new Promise((resolvePromise, reject) => {
    let stderrText = ''
    const timer = setTimeout(() => {
      reject(new Error(`Chrome did not report DevTools WebSocket URL. stderr:\n${stderrText}`))
    }, 15_000)

    child.stderr.on('data', (chunk) => {
      stderrText += chunk.toString('utf8')
      const match = stderrText.match(/DevTools listening on (ws:\/\/[^\s]+)/)
      if (match) {
        clearTimeout(timer)
        resolvePromise(match[1])
      }
    })
    child.once('exit', (code) => {
      clearTimeout(timer)
      reject(new Error(`Chrome exited early with code ${code}. stderr:\n${stderrText}`))
    })
  })
  return { child, wsUrl }
}

async function evalInSession(cdp, sessionId, expression) {
  const res = await cdp.send(
    'Runtime.evaluate',
    {
      expression,
      awaitPromise: true,
      returnByValue: true
    },
    sessionId
  )
  if (res.exceptionDetails) {
    throw new Error(`Runtime.evaluate exception: ${JSON.stringify(res.exceptionDetails)}`)
  }
  return res.result?.value
}

async function waitForCondition(cdp, sessionId, expression, description, timeoutMs = 15_000) {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const ok = await evalInSession(cdp, sessionId, expression)
    if (ok) {
      return
    }
    await new Promise((r) => setTimeout(r, 100))
  }
  throw new Error(`Timed out waiting for: ${description}`)
}

async function captureOne(cdp, baseUrl, capture, appVersion, scratchDir) {
  const { browserContextId } = await cdp.send('Target.createBrowserContext', {
    disposeOnDetach: true
  })
  try {
    const { targetId } = await cdp.send('Target.createTarget', {
      url: 'about:blank',
      browserContextId
    })
    const { sessionId } = await cdp.send('Target.attachToTarget', {
      targetId,
      flatten: true
    })

    await cdp.send('Page.enable', {}, sessionId)
    await cdp.send('Runtime.enable', {}, sessionId)
    await cdp.send(
      'Emulation.setDeviceMetricsOverride',
      {
        width: capture.width,
        height: capture.height,
        deviceScaleFactor: 2,
        mobile: false
      },
      sessionId
    )
    await cdp.send(
      'Emulation.setEmulatedMedia',
      {
        features: [{ name: 'prefers-color-scheme', value: capture.theme }]
      },
      sessionId
    )
    await cdp.send(
      'Page.addScriptToEvaluateOnNewDocument',
      {
        source: buildPreloadScript(capture.theme, appVersion)
      },
      sessionId
    )

    const loadEvent = cdp.onceEvent('Page.loadEventFired', (_params, sid) => sid === sessionId)
    await cdp.send('Page.navigate', { url: `${baseUrl}/?screen=home&mock=1` }, sessionId)
    await loadEvent

    await waitForCondition(
      cdp,
      sessionId,
      `(async () => {
        await document.fonts.ready;
        const asideText = document.querySelector('aside')?.textContent ?? '';
        const hasSpaces = asideText.includes('Night City Rig');
        const hasVersion = asideText.includes(${JSON.stringify(`v${appVersion}`)});
        const imgs = Array.from(document.querySelectorAll('img'));
        const allImgsLoaded = imgs.length > 0 && imgs.every((img) => img.complete && img.naturalWidth > 0);
        return hasSpaces && hasVersion && allImgsLoaded;
      })()`,
      `${capture.name} initial home render`
    )

    if (capture.view === 'library') {
      const clicked = await evalInSession(
        cdp,
        sessionId,
        `(() => {
          const buttons = Array.from(document.querySelectorAll('aside nav button'));
          const libraryBtn = buttons.find((btn) => btn.textContent?.includes('Library'));
          if (!libraryBtn) {
            return false;
          }
          libraryBtn.click();
          return true;
        })()`
      )
      if (!clicked) {
        throw new Error('Could not locate Library button in sidebar')
      }

      await waitForCondition(
        cdp,
        sessionId,
        `(async () => {
          await document.fonts.ready;
          const allGamesSection = document.querySelector('section[aria-label="All games"]');
          if (!allGamesSection) {
            return false;
          }
          const imgs = Array.from(document.querySelectorAll('img'));
          return imgs.length > 0 && imgs.every((img) => img.complete && img.naturalWidth > 0);
        })()`,
        `${capture.name} library render`
      )
    }

    await evalInSession(
      cdp,
      sessionId,
      `new Promise((resolve) => {
        if (document.activeElement instanceof HTMLElement) {
          document.activeElement.blur();
        }
        setTimeout(() => {
          requestAnimationFrame(() => requestAnimationFrame(resolve));
        }, 250);
      })`
    )

    const { data } = await cdp.send('Page.captureScreenshot', { format: 'png' }, sessionId)
    const rawPath = resolve(scratchDir, `${capture.name}-raw.png`)
    const resizedPath = resolve(scratchDir, `${capture.name}.png`)
    writeFileSync(rawPath, Buffer.from(data, 'base64'))

    if (capture.targetSize) {
      execFileSync(
        'sips',
        ['-z', String(capture.targetSize.height), String(capture.targetSize.width), rawPath, '--out', resizedPath],
        { stdio: 'pipe' }
      )
    } else {
      execFileSync(
        'sips',
        ['--resampleWidth', String(capture.targetWidth), rawPath, '--out', resizedPath],
        { stdio: 'pipe' }
      )
    }

    for (const relOutput of capture.outputs) {
      const absOutput = resolve(REPO_ROOT, relOutput)
      copyFileSync(resizedPath, absOutput)
      const dims = execFileSync('sips', ['-g', 'pixelWidth', '-g', 'pixelHeight', absOutput], {
        encoding: 'utf8'
      })
      const widthMatch = dims.match(/pixelWidth:\s*(\d+)/)
      const heightMatch = dims.match(/pixelHeight:\s*(\d+)/)
      console.log(`wrote ${relOutput} (${widthMatch?.[1]}x${heightMatch?.[1]})`)
    }
  } finally {
    await cdp.send('Target.disposeBrowserContext', { browserContextId }).catch(() => {})
  }
}

async function main() {
  if (!existsSync(CHROME_PATH)) {
    throw new Error(`Google Chrome not found at ${CHROME_PATH}`)
  }

  const appPkg = JSON.parse(readFileSync(APP_PKG_PATH, 'utf8'))
  const appVersion = appPkg.version

  const appRequire = createRequire(APP_PKG_PATH)
  const { createServer } = await import(pathToFileURL(appRequire.resolve('vite')).href)
  const react = (await import(pathToFileURL(appRequire.resolve('@vitejs/plugin-react')).href)).default
  const tailwindcss = (await import(pathToFileURL(appRequire.resolve('@tailwindcss/vite')).href)).default

  const scratchDir = mkdtempSync(resolve(tmpdir(), 'gmac-screenshots-'))
  const chromeProfileDir = resolve(scratchDir, 'chrome-profile')

  const server = await createServer({
    root: RENDERER_ROOT,
    resolve: {
      alias: {
        '@renderer': resolve(RENDERER_ROOT, 'src')
      }
    },
    plugins: [react(), tailwindcss()],
    server: {
      host: '127.0.0.1',
      port: 0,
      strictPort: false
    },
    logLevel: 'silent'
  })

  let chromeChild = null
  let cdp = null

  try {
    await server.listen()
    const address = server.httpServer?.address()
    if (!address || typeof address === 'string') {
      throw new Error('Failed to resolve Vite dev server port')
    }
    const baseUrl = `http://127.0.0.1:${address.port}`

    const launched = await launchChrome(chromeProfileDir)
    chromeChild = launched.child
    cdp = new CdpClient(launched.wsUrl)
    await cdp.connect()

    for (const capture of CAPTURES) {
      await captureOne(cdp, baseUrl, capture, appVersion, scratchDir)
    }
  } finally {
    cdp?.close()
    if (chromeChild && chromeChild.exitCode === null) {
      const exited = new Promise((resolvePromise) => {
        chromeChild.once('exit', () => resolvePromise())
        setTimeout(resolvePromise, 3_000)
      })
      chromeChild.kill('SIGTERM')
      await exited
      if (chromeChild.exitCode === null) {
        chromeChild.kill('SIGKILL')
      }
    }
    await server.close().catch(() => {})
    rmSync(scratchDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 })
  }
}

main().catch((error) => {
  console.error(error)
  process.exit(1)
})
