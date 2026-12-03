import { execFile } from 'child_process'
import { access, readdir, readFile, stat } from 'fs/promises'
import { homedir } from 'os'
import { basename, join, resolve } from 'path'
import { fileURLToPath } from 'url'
import { promisify } from 'util'
import type { DiscoveredBottle, SystemStatus } from '../shared/ipc'

const execFileAsync = promisify(execFile)

async function pathExists(targetPath: string): Promise<boolean> {
  try {
    await access(targetPath)
    return true
  } catch {
    return false
  }
}

const GMAC_BUNDLE_ID = 'com.rolling7ho.Gmac'
const WHISKY_BUNDLE_ID = 'com.isaacmarovitz.Whisky'
const ROSETTA_RUNTIME_PATH = '/Library/Apple/usr/libexec/oah/libRosettaRuntime'

const plistJsonCache = new Map<string, Record<string, unknown> | null>()

export function decodeXmlEntities(text: string): string {
  return text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&')
}

export function parseXmlPlistObject(xml: string): Record<string, unknown> | null {
  const tokenRegex = /<(\/?)(dict|array|key|string|integer|real|true|false)\s*\/?>/g
  const stack: Array<{ kind: 'dict' | 'array'; value: Record<string, unknown> | unknown[]; pendingKey?: string }> = []
  let root: Record<string, unknown> | null = null

  const pushValue = (val: unknown) => {
    const top = stack[stack.length - 1]
    if (!top) {
      if (typeof val === 'object' && val !== null && !Array.isArray(val)) {
        root = val as Record<string, unknown>
      }
      return
    }
    if (top.kind === 'array') {
      ;(top.value as unknown[]).push(val)
    } else if (top.pendingKey !== undefined) {
      ;(top.value as Record<string, unknown>)[top.pendingKey] = val
      top.pendingKey = undefined
    }
  }

  let match: RegExpExecArray | null
  while ((match = tokenRegex.exec(xml)) !== null) {
    const isClosing = match[1] === '/'
    const tag = match[2]
    const isSelfClosing = match[0].endsWith('/>')

    if (tag === 'true' || tag === 'false') {
      if (!isClosing) {
        pushValue(tag === 'true')
      }
      continue
    }
    if (tag === 'dict') {
      if (!isClosing) {
        const obj: Record<string, unknown> = {}
        if (isSelfClosing) {
          pushValue(obj)
        } else {
          stack.push({ kind: 'dict', value: obj })
        }
      } else {
        const popped = stack.pop()
        if (popped) pushValue(popped.value)
      }
      continue
    }
    if (tag === 'array') {
      if (!isClosing) {
        const arr: unknown[] = []
        if (isSelfClosing) {
          pushValue(arr)
        } else {
          stack.push({ kind: 'array', value: arr })
        }
      } else {
        const popped = stack.pop()
        if (popped) pushValue(popped.value)
      }
      continue
    }

    if (isClosing || isSelfClosing) {
      if (isSelfClosing && tag === 'string') {
        pushValue('')
      }
      continue
    }

    const closeTag = `</${tag}>`
    const closeIdx = xml.indexOf(closeTag, tokenRegex.lastIndex)
    if (closeIdx === -1) {
      return null
    }
    const inner = decodeXmlEntities(xml.slice(tokenRegex.lastIndex, closeIdx))
    tokenRegex.lastIndex = closeIdx + closeTag.length

    if (tag === 'key') {
      const top = stack[stack.length - 1]
      if (top && top.kind === 'dict') {
        top.pendingKey = inner
      }
    } else if (tag === 'string') {
      pushValue(inner)
    } else if (tag === 'integer' || tag === 'real') {
      const num = Number(inner.trim())
      pushValue(Number.isFinite(num) ? num : 0)
    }
  }

  return root
}

async function readPlistAsJson(filePath: string): Promise<Record<string, unknown> | null> {
  const cached = plistJsonCache.get(filePath)
  if (cached !== undefined) {
    return cached
  }

  let parsed: Record<string, unknown> | null = null
  if (await pathExists(filePath)) {
    try {
      const rawBuffer = await readFile(filePath)
      const isBinary = rawBuffer.subarray(0, 6).toString('ascii') === 'bplist'
      if (!isBinary) {
        parsed = parseXmlPlistObject(rawBuffer.toString('utf8'))
      }
      if (!parsed) {
        const { stdout } = await execFileAsync(
          '/usr/bin/plutil',
          ['-convert', 'json', '-o', '-', filePath],
          { encoding: 'utf8' }
        )
        const value: unknown = JSON.parse(stdout)
        if (typeof value === 'object' && value !== null && !Array.isArray(value)) {
          parsed = value as Record<string, unknown>
        }
      }
    } catch {
      parsed = null
    }
  }

  plistJsonCache.set(filePath, parsed)
  return parsed
}

function parseUrlEntry(entry: unknown): string | null {
  if (typeof entry === 'string') {
    if (entry.startsWith('file://')) {
      try {
        return resolve(fileURLToPath(entry))
      } catch {
        return null
      }
    }
    return resolve(entry)
  }

  if (typeof entry === 'object' && entry !== null && 'relative' in entry) {
    const relative = (entry as { relative?: unknown }).relative
    if (typeof relative === 'string') {
      try {
        return resolve(fileURLToPath(relative))
      } catch {
        return null
      }
    }
  }

  return null
}

async function readRegisteredBottlePaths(plistPath: string): Promise<string[]> {
  const json = await readPlistAsJson(plistPath)
  if (!json || !Array.isArray(json.paths)) {
    return []
  }

  const paths: string[] = []
  for (const entry of json.paths) {
    const parsed = parseUrlEntry(entry)
    if (parsed) {
      paths.push(parsed)
    }
  }
  return paths
}

async function isBottleDirectory(dirPath: string): Promise<boolean> {
  return await pathExists(join(dirPath, 'Metadata.plist'))
}

async function readBottleName(dirPath: string): Promise<string> {
  const metadata = await readPlistAsJson(join(dirPath, 'Metadata.plist'))
  if (metadata) {
    if (typeof metadata.info === 'object' && metadata.info !== null) {
      const infoName = (metadata.info as { name?: unknown }).name
      if (typeof infoName === 'string' && infoName.trim().length > 0) {
        return infoName.trim()
      }
    }
    if (typeof metadata.name === 'string' && metadata.name.trim().length > 0) {
      return metadata.name.trim()
    }
  }
  return basename(dirPath)
}

async function findNewestDownloadedToolkit(
  downloadsDir: string
): Promise<{ file: string; path: string } | null> {
  if (!(await pathExists(downloadsDir))) {
    return null
  }

  try {
    let bestFile: { file: string; path: string } | null = null
    let bestMtime = -1

    for (const entry of await readdir(downloadsDir)) {
      const lower = entry.toLowerCase()
      if (!lower.endsWith('.dmg')) {
        continue
      }
      if (
        !lower.includes('game_porting_toolkit') &&
        !lower.includes('game porting toolkit') &&
        !lower.includes('evaluation_environment') &&
        !lower.includes('evaluation environment') &&
        !lower.includes('gptk')
      ) {
        continue
      }

      const fullPath = join(downloadsDir, entry)
      try {
        const stats = await stat(fullPath)
        if (stats.isFile() && stats.mtimeMs > bestMtime) {
          bestMtime = stats.mtimeMs
          bestFile = { file: entry, path: fullPath }
        }
      } catch {
        // Ignore unreadable entries.
      }
    }

    return bestFile
  } catch {
    return null
  }
}

async function findLegacyWhiskyBottles(
  home: string,
  gmacRegistryPlist: string
): Promise<DiscoveredBottle[]> {
  const legacyContainer = join(home, 'Library', 'Containers', WHISKY_BUNDLE_ID)
  if (!(await pathExists(legacyContainer))) {
    return []
  }

  const existingGmac = new Set(await readRegisteredBottlePaths(gmacRegistryPlist))
  const candidates: string[] = []

  candidates.push(...(await readRegisteredBottlePaths(join(legacyContainer, 'BottleVM.plist'))))

  const legacyBottlesDir = join(legacyContainer, 'Bottles')
  if (await pathExists(legacyBottlesDir)) {
    try {
      for (const entry of await readdir(legacyBottlesDir)) {
        candidates.push(resolve(join(legacyBottlesDir, entry)))
      }
    } catch {
      // Ignore unreadable directory.
    }
  }

  const seen = new Set<string>()
  const bottles: DiscoveredBottle[] = []

  for (const candidate of candidates) {
    if (existingGmac.has(candidate) || seen.has(candidate)) {
      continue
    }
    seen.add(candidate)
    if (!(await isBottleDirectory(candidate))) {
      continue
    }
    bottles.push({
      id: candidate,
      name: await readBottleName(candidate),
      path: candidate
    })
  }

  return bottles.sort((a, b) => a.name.localeCompare(b.name))
}

async function detectSteamInstalled(home: string, gmacRegistryPlist: string): Promise<boolean> {
  const candidateDirs = new Set<string>(await readRegisteredBottlePaths(gmacRegistryPlist))
  const gmacBottlesDir = join(home, 'Library', 'Containers', GMAC_BUNDLE_ID, 'Bottles')

  if (await pathExists(gmacBottlesDir)) {
    try {
      for (const entry of await readdir(gmacBottlesDir)) {
        candidateDirs.add(resolve(join(gmacBottlesDir, entry)))
      }
    } catch {
      // Ignore unreadable directory.
    }
  }

  for (const bottlePath of candidateDirs) {
    const steamExe = join(bottlePath, 'drive_c', 'Program Files (x86)', 'Steam', 'steam.exe')
    if (await pathExists(steamExe)) {
      return true
    }
  }

  return false
}

export async function getSystemStatus(): Promise<SystemStatus> {
  plistJsonCache.clear()
  const home = homedir()
  const detectedToolkit = await findNewestDownloadedToolkit(join(home, 'Downloads'))

  if (process.env.GMAC_FRESH_INSTALL === '1') {
    return {
      rosettaInstalled: false,
      engineInstalled: false,
      toolkitInstalled: false,
      detectedToolkitFile: detectedToolkit?.file ?? null,
      detectedToolkitPath: detectedToolkit?.path ?? null,
      legacyWhiskyBottles: [],
      steamInstalled: false
    }
  }

  const librariesDir = join(home, 'Library', 'Application Support', GMAC_BUNDLE_ID, 'Libraries')
  const gmacRegistryPlist = join(home, 'Library', 'Containers', GMAC_BUNDLE_ID, 'BottleVM.plist')

  const [
    rosettaInstalled,
    hasVersionPlist,
    hasWine64,
    hasDxgi,
    hasD3dShared,
    legacyWhiskyBottles,
    steamInstalled
  ] = await Promise.all([
    pathExists(ROSETTA_RUNTIME_PATH),
    pathExists(join(librariesDir, 'WhiskyWineVersion.plist')),
    pathExists(join(librariesDir, 'Wine', 'bin', 'wine64')),
    pathExists(join(librariesDir, 'Wine', 'lib', 'wine', 'x86_64-unix', 'dxgi.so')),
    pathExists(join(librariesDir, 'Wine', 'lib', 'external', 'libd3dshared.dylib')),
    findLegacyWhiskyBottles(home, gmacRegistryPlist),
    detectSteamInstalled(home, gmacRegistryPlist)
  ])

  const engineInstalled = hasVersionPlist && hasWine64
  const toolkitInstalled = hasDxgi && hasD3dShared

  return {
    rosettaInstalled,
    engineInstalled,
    toolkitInstalled,
    detectedToolkitFile: detectedToolkit?.file ?? null,
    detectedToolkitPath: detectedToolkit?.path ?? null,
    legacyWhiskyBottles,
    steamInstalled
  }
}
