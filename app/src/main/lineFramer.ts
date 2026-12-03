/**
 * Buffers arbitrary UTF-8 stdout chunks from gmac-bridge and emits trimmed,
 * non-empty newline-delimited frames in O(N) total time.
 */
export class StdoutLineFramer {
  private chunks: string[] = []

  push(chunk: string, onLine: (line: string) => void): void {
    let searchStart = 0
    let newlineIndex = chunk.indexOf('\n', searchStart)
    if (newlineIndex === -1) {
      if (chunk.length > 0) {
        this.chunks.push(chunk)
      }
      return
    }

    while (newlineIndex !== -1) {
      const segment = chunk.slice(searchStart, newlineIndex)
      let line: string
      if (this.chunks.length > 0) {
        this.chunks.push(segment)
        line = this.chunks.join('').trim()
        this.chunks = []
      } else {
        line = segment.trim()
      }
      if (line) {
        onLine(line)
      }
      searchStart = newlineIndex + 1
      newlineIndex = chunk.indexOf('\n', searchStart)
    }

    if (searchStart < chunk.length) {
      this.chunks.push(chunk.slice(searchStart))
    }
  }

  reset(): void {
    this.chunks = []
  }
}
