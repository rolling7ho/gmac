import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import {
  canGoBack,
  canGoForward,
  createNavigationHistory,
  currentDestination,
  goBack,
  goForward,
  pushDestination
} from './navigationHistory.ts'

describe('navigationHistory', () => {
  it('ignores duplicate consecutive destinations', () => {
    const initial = createNavigationHistory({ kind: 'home' })
    const next = pushDestination(initial, { kind: 'home' })
    assert.equal(next, initial)
    assert.equal(canGoBack(next), false)
    assert.equal(canGoForward(next), false)
  })

  it('supports back, forward, and branching truncation', () => {
    let state = createNavigationHistory({ kind: 'home' })
    state = pushDestination(state, { kind: 'library' })
    state = pushDestination(state, { kind: 'game', gameId: 'game-1' })

    assert.equal(canGoBack(state), true)
    assert.equal(canGoForward(state), false)
    assert.deepEqual(currentDestination(state), { kind: 'game', gameId: 'game-1' })

    state = goBack(state)
    assert.deepEqual(currentDestination(state), { kind: 'library' })
    assert.equal(canGoForward(state), true)

    state = goBack(state)
    assert.deepEqual(currentDestination(state), { kind: 'home' })
    assert.equal(canGoBack(state), false)

    state = goForward(state)
    assert.deepEqual(currentDestination(state), { kind: 'library' })

    state = pushDestination(state, { kind: 'settings' })
    assert.deepEqual(currentDestination(state), { kind: 'settings' })
    assert.equal(canGoForward(state), false)
  })

  it('caps history length at 50 entries', () => {
    let state = createNavigationHistory({ kind: 'home' })
    for (let i = 0; i < 60; i++) {
      state = pushDestination(state, { kind: 'game', gameId: `game-${i}` })
    }
    assert.equal(state.entries.length, 50)
    assert.deepEqual(currentDestination(state), { kind: 'game', gameId: 'game-59' })
  })
})
