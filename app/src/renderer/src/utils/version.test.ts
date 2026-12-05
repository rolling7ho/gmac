import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { formatSemverLabel } from './version.ts'

describe('formatSemverLabel', () => {
  it('prefixes standard semver strings with v', () => {
    assert.equal(formatSemverLabel('0.1.0'), 'v0.1.0')
    assert.equal(formatSemverLabel('1.4.2'), 'v1.4.2')
  })

  it('preserves prerelease and build metadata', () => {
    assert.equal(formatSemverLabel('1.0.0-beta.1'), 'v1.0.0-beta.1')
    assert.equal(formatSemverLabel('v2.3.4+build.42'), 'v2.3.4+build.42')
  })

  it('does not duplicate a leading v', () => {
    assert.equal(formatSemverLabel('v0.2.0'), 'v0.2.0')
  })

  it('falls back to v0.1.0 for empty or invalid input', () => {
    assert.equal(formatSemverLabel(undefined), 'v0.1.0')
    assert.equal(formatSemverLabel(null), 'v0.1.0')
    assert.equal(formatSemverLabel(''), 'v0.1.0')
    assert.equal(formatSemverLabel('not-semver'), 'v0.1.0')
  })
})
