const SEMVER_PATTERN = /^v?(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?)$/

export const DEFAULT_APP_VERSION = '0.1.0'

/**
 * Formats an application version string as a `v`-prefixed SemVer label.
 * Falls back to `v0.1.0` when the input is missing or not valid SemVer.
 */
export function formatSemverLabel(rawVersion?: string | null): string {
  const trimmed = rawVersion?.trim()
  if (!trimmed) {
    return `v${DEFAULT_APP_VERSION}`
  }

  const match = SEMVER_PATTERN.exec(trimmed)
  if (!match) {
    return `v${DEFAULT_APP_VERSION}`
  }

  return `v${match[1]}`
}
