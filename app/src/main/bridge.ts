import { ChildProcessWithoutNullStreams, spawn } from 'child_process'
import { existsSync } from 'fs'
import { join, resolve } from 'path'
import { app } from 'electron'
import type { BridgeProgressEvent } from '../shared/ipc'

interface PendingRequest {
  method: string
  timer: ReturnType<typeof setTimeout>
  resolve: (value: unknown) => void
  reject: (error: Error) => void
}

const DEFAULT_REQUEST_TIMEOUT_MS = 25_000
const LONG_REQUEST_TIMEOUT_MS = 180_000
const LONG_RUNNING_METHODS = new Set([
  'home.launch',
  'engine.install',
  'gptk.install',
  'toolkit.install',
  'launcher.setup',
  'winetricks.run',
  'bottles.create',
  'diagnostics.export',
  'diagnostics.analyze',
  'audio.runTest',
  'audio.troubleshoot'
])
const RETRYABLE_READ_METHODS = new Set([
  'ping',
  'system.status',
  'library.list',
  'home.summary',
  'home.launcherStatus',
  'home.liveStatus',
  'bottles.runningSummary',
  'bottles.getConfig',
  'settings.get'
])

class BridgeExitError extends Error {}

interface BridgeMessage {
  id?: number
  event?: string
  result?: unknown
  error?: { code?: string; message?: string }
  data?: Record<string, unknown>
}

export class GmacBridgeClient {
  private child: ChildProcessWithoutNullStreams | null = null
  private stdoutChunks: string[] = []
  private cachedBinaryPath: string | null | undefined = undefined
  private cachedEnvOverride: string | undefined = undefined
  private nextId = 1
  private pending = new Map<number, PendingRequest>()
  private progressListeners = new Set<(event: BridgeProgressEvent) => void>()

  onProgress(listener: (event: BridgeProgressEvent) => void): () => void {
    this.progressListeners.add(listener)
    return () => {
      this.progressListeners.delete(listener)
    }
  }

  isAvailable(): boolean {
    return this.resolveBinaryPath() !== null
  }

  async request<T>(method: string, params?: Record<string, unknown>): Promise<T> {
    try {
      return await this.sendRequest<T>(method, params)
    } catch (error) {
      if (error instanceof BridgeExitError && RETRYABLE_READ_METHODS.has(method)) {
        return await this.sendRequest<T>(method, params)
      }
      throw error
    }
  }

  private async sendRequest<T>(method: string, params?: Record<string, unknown>): Promise<T> {
    const process = this.ensureProcess()
    const id = this.nextId++
    const timeoutMs = LONG_RUNNING_METHODS.has(method)
      ? LONG_REQUEST_TIMEOUT_MS
      : DEFAULT_REQUEST_TIMEOUT_MS

    return await new Promise<T>((resolvePromise, rejectPromise) => {
      const timer = setTimeout(() => {
        if (this.pending.delete(id)) {
          rejectPromise(new Error(`GmacBridge timed out waiting for ${method}`))
        }
      }, timeoutMs)

      this.pending.set(id, {
        method,
        timer,
        resolve: resolvePromise as (value: unknown) => void,
        reject: rejectPromise
      })

      const payload = JSON.stringify({ id, method, params: params ?? {} }) + '\n'
      process.stdin.write(payload, (writeError) => {
        if (writeError) {
          clearTimeout(timer)
          this.pending.delete(id)
          rejectPromise(writeError)
        }
      })
    })
  }

  dispose(): void {
    this.stdoutChunks = []
    if (this.child) {
      this.child.kill()
      this.child = null
    }
    this.rejectAll(new Error('GmacBridge shut down'))
  }

  private resolveBinaryPath(): string | null {
    const envOverride = process.env.GMAC_BRIDGE_PATH
    if (this.cachedBinaryPath !== undefined && this.cachedEnvOverride === envOverride) {
      return this.cachedBinaryPath
    }

    const candidates: string[] = []
    if (envOverride) {
      candidates.push(envOverride)
    }
    if (app.isPackaged) {
      candidates.push(join(process.resourcesPath, 'gmac-bridge'))
    }
    candidates.push(
      resolve(__dirname, '../../../GmacKit/.build/release/gmac-bridge'),
      resolve(__dirname, '../../../GmacKit/.build/debug/gmac-bridge')
    )

    let resolved: string | null = null
    for (const candidate of candidates) {
      if (existsSync(candidate)) {
        resolved = candidate
        break
      }
    }
    this.cachedEnvOverride = envOverride
    this.cachedBinaryPath = resolved
    return resolved
  }

  private ensureProcess(): ChildProcessWithoutNullStreams {
    if (this.child && !this.child.killed && this.child.exitCode === null) {
      return this.child
    }

    const binaryPath = this.resolveBinaryPath()
    if (!binaryPath) {
      throw new Error(
        'GmacBridge binary not found. Run `npm run build:bridge` in app/ to compile gmac-bridge.'
      )
    }

    const spawned = spawn(binaryPath, [], {
      stdio: ['pipe', 'pipe', 'pipe']
    })

    spawned.stdout.setEncoding('utf8')
    spawned.stdout.on('data', (chunk: string) => {
      this.handleStdoutChunk(chunk)
    })

    spawned.stderr.setEncoding('utf8')
    spawned.stderr.on('data', (chunk: string) => {
      const trimmed = chunk.trim()
      if (trimmed) {
        console.error(`[gmac-bridge] ${trimmed}`)
      }
    })

    spawned.on('error', (error) => {
      this.child = null
      this.stdoutChunks = []
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
        this.cachedBinaryPath = undefined
      }
      this.rejectAll(error)
    })

    spawned.on('exit', (code, signal) => {
      this.child = null
      this.stdoutChunks = []
      this.rejectAll(
        new BridgeExitError(
          `GmacBridge exited unexpectedly (code=${String(code)}, signal=${String(signal)})`
        )
      )
    })

    this.child = spawned
    return spawned
  }

  private handleStdoutChunk(chunk: string): void {
    let searchStart = 0
    let newlineIndex = chunk.indexOf('\n', searchStart)
    if (newlineIndex === -1) {
      if (chunk.length > 0) {
        this.stdoutChunks.push(chunk)
      }
      return
    }

    while (newlineIndex !== -1) {
      const segment = chunk.slice(searchStart, newlineIndex)
      let line: string
      if (this.stdoutChunks.length > 0) {
        this.stdoutChunks.push(segment)
        line = this.stdoutChunks.join('').trim()
        this.stdoutChunks = []
      } else {
        line = segment.trim()
      }
      if (line) {
        this.handleLine(line)
      }
      searchStart = newlineIndex + 1
      newlineIndex = chunk.indexOf('\n', searchStart)
    }

    if (searchStart < chunk.length) {
      this.stdoutChunks.push(chunk.slice(searchStart))
    }
  }

  private handleLine(line: string): void {
    let parsed: BridgeMessage
    try {
      parsed = JSON.parse(line) as BridgeMessage
    } catch {
      return
    }

    if (parsed.event === 'progress' && typeof parsed.id === 'number' && parsed.data) {
      const entry = this.pending.get(parsed.id)
      const event: BridgeProgressEvent = {
        requestMethod: entry?.method ?? '',
        data: parsed.data
      }
      for (const listener of this.progressListeners) {
        listener(event)
      }
      return
    }

    if (typeof parsed.id === 'number') {
      const entry = this.pending.get(parsed.id)
      if (!entry) {
        return
      }
      clearTimeout(entry.timer)
      this.pending.delete(parsed.id)
      if (parsed.error) {
        entry.reject(new Error(parsed.error.message ?? 'GmacBridge request failed'))
      } else {
        entry.resolve(parsed.result)
      }
    }
  }

  private rejectAll(error: Error): void {
    for (const entry of this.pending.values()) {
      clearTimeout(entry.timer)
      entry.reject(error)
    }
    this.pending.clear()
  }
}
