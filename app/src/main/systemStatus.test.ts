import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { decodeXmlEntities, parseXmlPlistObject } from './systemStatus.ts'

describe('systemStatus XML plist parser invariants', () => {
  it('does not double-unescape &amp;lt; and similar entities', () => {
    assert.equal(decodeXmlEntities('&amp;lt;tag&amp;gt; &amp;quot;hi&amp;quot;'), '&lt;tag&gt; &quot;hi&quot;')
    assert.equal(decodeXmlEntities('&lt;a&gt;&amp;&apos;b&apos;'), '<a>&\'b\'')
  })

  it('parses non-self-closing <true></true> and <false></false> as single booleans', () => {
    const xml = `<?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
      <dict>
        <key>flags</key>
        <array>
          <true></true>
          <false></false>
          <true/>
        </array>
      </dict>
    </plist>`
    const parsed = parseXmlPlistObject(xml)
    assert.deepEqual(parsed, { flags: [true, false, true] })
  })
})
