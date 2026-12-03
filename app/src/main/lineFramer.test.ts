import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { forAll, pick, randInt, randString } from '../shared/propertyTestSupport.ts'
import { StdoutLineFramer } from './lineFramer.ts'

const PAYLOAD_ALPHABET = 'abcdefghijklmnopqrstuvwxyz0123456789_{}":, []\t界🎮'

function generateChunkedStream(rng: ReturnType<typeof import('../shared/propertyTestSupport.ts').createRng> | (() => number)) {
  const lineCount = randInt(rng, 1, 25)
  const rawLines: string[] = []
  for (let i = 0; i < lineCount; i++) {
    const kind = randInt(rng, 0, 4)
    if (kind === 0) {
      rawLines.push('')
    } else if (kind === 1) {
      rawLines.push('   \t  ')
    } else {
      const payload = randString(rng, PAYLOAD_ALPHABET, 1, 48)
      const jsonLine = JSON.stringify({ id: i + 1, event: pick(rng, ['ok', 'progress', 'msg']), payload })
      rawLines.push(kind === 2 ? `  ${jsonLine}  ` : jsonLine)
    }
  }

  const stream = rawLines.join('\n') + (randInt(rng, 0, 1) === 0 ? '\n' : '')
  const chunks: string[] = []
  let cursor = 0
  while (cursor < stream.length) {
    if (randInt(rng, 0, 5) === 0) {
      chunks.push('')
      continue
    }
    const maxStep = Math.min(stream.length - cursor, 12)
    const step = randInt(rng, 1, maxStep)
    chunks.push(stream.slice(cursor, cursor + step))
    cursor += step
  }
  return { rawLines, stream, chunks }
}

describe('StdoutLineFramer properties', () => {
  it('emits identical trimmed non-empty lines across arbitrary chunk splits', () => {
    forAll(
      { name: 'StdoutLineFramer chunk invariance', seed: 0x46524d01, iterations: 120 },
      (rng) => generateChunkedStream(rng),
      ({ stream, chunks }) => {
        const expected: string[] = []
        const lastNewline = stream.lastIndexOf('\n')
        const completePrefix = lastNewline === -1 ? '' : stream.slice(0, lastNewline)
        if (lastNewline !== -1) {
          for (const segment of completePrefix.split('\n')) {
            const trimmed = segment.trim()
            if (trimmed.length > 0) {
              expected.push(trimmed)
            }
          }
        }

        const actual: string[] = []
        const framer = new StdoutLineFramer()
        for (const chunk of chunks) {
          framer.push(chunk, (line) => {
            actual.push(line)
          })
        }
        assert.deepEqual(actual, expected)
      }
    )
  })

  it('discards partial trailing fragments on reset()', () => {
    forAll(
      { name: 'StdoutLineFramer reset isolation', seed: 0x46524d02, iterations: 100 },
      (rng) => ({
        partialPrefix: randString(rng, PAYLOAD_ALPHABET, 1, 24).replace(/\n/g, ' '),
        freshLine: JSON.stringify({ id: randInt(rng, 1, 999), ok: true })
      }),
      ({ partialPrefix, freshLine }) => {
        const framer = new StdoutLineFramer()
        const emitted: string[] = []

        framer.push(partialPrefix, (line) => emitted.push(line))
        assert.equal(emitted.length, 0)

        framer.reset()
        framer.push(`${freshLine}\n`, (line) => emitted.push(line))
        assert.deepEqual(emitted, [freshLine])
      }
    )
  })
})
