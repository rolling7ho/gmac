import assert from 'node:assert/strict'
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, it } from 'node:test'
import { GmacBridgeClient, LONG_RUNNING_METHODS } from './bridge.ts'

describe('GmacBridgeClient protocol and lifecycle invariants', () => {
  it('classifies long-running RPC methods including bottle teardown', () => {
    assert.equal(LONG_RUNNING_METHODS.has('audio.test'), true)
    assert.equal(LONG_RUNNING_METHODS.has('bottles.killBottle'), true)
    assert.equal(LONG_RUNNING_METHODS.has('bottles.killAll'), true)
  })

  it('rejects cleanly on immediate exit/EPIPE without crashing and prevents respawn after dispose', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'gmac-bridge-test-'))
    const fakeBridge = join(dir, 'fake-bridge.mjs')
    writeFileSync(
      fakeBridge,
      `#!/usr/bin/env node
import { createInterface } from 'node:readline';
const rl = createInterface({ input: process.stdin });
rl.on('line', (line) => {
  const req = JSON.parse(line);
  if (req.method === 'exit_immediately') {
    process.exit(1);
  }
  if (req.method === 'multi_with_progress') {
    process.stdout.write(JSON.stringify({ event: 'progress', id: req.id, data: { step: 1 } }) + '\\n' +
      JSON.stringify({ id: req.id, result: { ok: true } }) + '\\n');
    return;
  }
  process.stdout.write(JSON.stringify({ id: req.id, result: { ok: true } }) + '\\n');
});
`
    )
    chmodSync(fakeBridge, 0o755)

    const prevEnv = process.env.GMAC_BRIDGE_PATH
    process.env.GMAC_BRIDGE_PATH = fakeBridge
    try {
      const client = new GmacBridgeClient()
      // A throwing progress listener must not drop the subsequent response line in the same chunk.
      const unsub = client.onProgress(() => {
        throw new Error('listener boom')
      })
      const origErr = console.error
      console.error = () => {}
      try {
        const res = await client.request<{ ok: boolean }>('multi_with_progress')
        assert.deepEqual(res, { ok: true })
      } finally {
        console.error = origErr
        unsub()
      }

      // Immediate child exit must reject cleanly without an uncaught EPIPE exception.
      await assert.rejects(() => client.request('exit_immediately'))

      client.dispose()
      await assert.rejects(() => client.request('ping'), /disposed/)
    } finally {
      if (prevEnv === undefined) {
        delete process.env.GMAC_BRIDGE_PATH
      } else {
        process.env.GMAC_BRIDGE_PATH = prevEnv
      }
      rmSync(dir, { recursive: true, force: true })
    }
  })
})
