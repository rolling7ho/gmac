export interface PropertyTestOptions {
  name: string
  seed: number
  iterations?: number
}

export type Rng = () => number

/**
 * Creates a deterministic Mulberry32 PRNG returning floats in [0, 1).
 */
export function createRng(seed: number): Rng {
  let state = seed >>> 0
  return () => {
    state = (state + 0x6d2b79f5) >>> 0
    let mixed = Math.imul(state ^ (state >>> 15), 1 | state)
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed
    return ((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296
  }
}

export function randInt(rng: Rng, minInclusive: number, maxInclusive: number): number {
  const span = maxInclusive - minInclusive + 1
  return minInclusive + Math.floor(rng() * span)
}

export function pick<T>(rng: Rng, items: readonly T[]): T {
  return items[randInt(rng, 0, items.length - 1)]
}

export function randString(
  rng: Rng,
  alphabet: string,
  minLength: number,
  maxLength: number
): string {
  const length = randInt(rng, minLength, maxLength)
  let out = ''
  for (let i = 0; i < length; i++) {
    out += alphabet[randInt(rng, 0, alphabet.length - 1)]
  }
  return out
}

export function forAll<T>(
  options: PropertyTestOptions,
  generate: (rng: Rng) => T,
  verify: (sample: T) => void
): void {
  const iterations = options.iterations ?? 100
  const rng = createRng(options.seed)
  for (let iteration = 0; iteration < iterations; iteration++) {
    const sample = generate(rng)
    try {
      verify(sample)
    } catch (error) {
      const detail = error instanceof Error ? error.message : String(error)
      throw new Error(
        `Property "${options.name}" failed at iteration ${iteration} (seed=${options.seed}): ${detail}\nCounterexample: ${JSON.stringify(sample)}`
      )
    }
  }
}
