// The envelope of the exchange strings the addon and the Raid Desk pass by paste (docs/spec/exchange-v0.md sections 1 to 3): the CRC-32 that seals
// them, the reader the app's importers share, and the writer the strings the app makes share (canonical JSON in an envelope). The night string
// (features/loot/nightString.ts) and the invites string (features/scheduled-raids/inviteString.ts, ADDON-008) are written with it; the drop list
// import (LOOT-008) reads drops strings with readEnvelopes, the award import (LOOT-005) awards strings, and the attendance editor (RAID-005) attendance strings.
//
// The Python reference reader (addon/tools/exchange_fixtures.py) and the addon's Lua reader give the same answers on every case of
// docs/spec/fixtures/cases/: the unit tests run them all. A string is untrusted until its preview is confirmed: this only says whether it reads.
// No runtime imports, so Node runs its tests directly.

export type ExchangeKind = 'night' | 'awards' | 'drops' | 'invites' | 'attendance'

/** The newest schema of each kind this version reads (section 9): a newer one is E_SCHEMA. */
export const EXCHANGE_SCHEMAS: Record<ExchangeKind, number> = { night: 1, awards: 1, drops: 1, invites: 1, attendance: 1 }

export type ExchangeCode =
  | 'E_NOT_IM' | 'E_VERSION' | 'E_KIND' | 'E_ENCODING' | 'E_MALFORMED' | 'E_TRUNCATED' | 'E_CHARS' | 'E_CHECKSUM' | 'E_PAYLOAD' | 'E_SCHEMA' | 'E_MULTIPLE'

/** Why a pasted string doesn't read: one of section 1.1's codes, and the details its message adds. */
export class ExchangeReadError extends Error {
  readonly code: ExchangeCode
  readonly detail: string
  readonly found?: string // the kind found, for E_KIND
  constructor(code: ExchangeCode, detail = '', found?: string) {
    super(`${code}${detail ? ` ${detail}` : ''}`)
    this.code = code
    this.detail = detail
    if (found !== undefined) this.found = found
  }
}

let crcTable: Uint32Array | undefined
const table = () => {
  if (crcTable) return crcTable
  crcTable = new Uint32Array(256)
  for (let n = 0; n < 256; n++) {
    let c = n
    for (let bit = 0; bit < 8; bit++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    crcTable[n] = c >>> 0
  }
  return crcTable
}

/** CRC-32 (zlib, PNG) of the text's UTF-8 bytes, as 8 lowercase hex digits. An envelope is ASCII, so its bytes are its characters. */
export function crc32(text: string): string {
  const bytes = new TextEncoder().encode(text)
  const lookup = table()
  let c = 0xffffffff
  for (const byte of bytes) c = lookup[(c ^ byte) & 0xff]! ^ (c >>> 8)
  return ((c ^ 0xffffffff) >>> 0).toString(16).padStart(8, '0')
}

// ---- Writing (sections 1 and 3)

export type Plain = { [key: string]: unknown }

/**
 * One object with its fields in canonical order. An absent value (undefined or null) and `false` are left out (section 3: producers never write null,
 * and write a boolean only when it is true). A field the spec does not have is a programming error, as in the reference tool.
 */
export function ordered(value: object, fields: readonly string[], where: string): Plain {
  const source = value as Plain
  const unknown = Object.keys(source).filter((key) => !fields.includes(key))
  if (unknown.length > 0) throw new Error(`${where}: unknown fields ${unknown.join(', ')}`)
  const out: Plain = {}
  for (const key of fields) {
    const field = source[key]
    if (field === undefined || field === null || field === false) continue
    out[key] = field
  }
  return out
}

// Integers only, and no text a reader must refuse as a whole: a lone surrogate is E_PAYLOAD (section 3), and neither Lua nor Firestore can store one.
function checkValues(value: unknown, where: string): void {
  if (typeof value === 'number') {
    if (!Number.isSafeInteger(value)) throw new Error(`${where}: ${value} is not an integer`)
  } else if (typeof value === 'string') {
    if (hasLoneSurrogate(value)) throw new Error(`${where}: a lone surrogate`)
  } else if (Array.isArray(value)) {
    value.forEach((item, index) => checkValues(item, `${where}[${index}]`))
  } else if (value !== null && typeof value === 'object') {
    for (const [key, item] of Object.entries(value)) checkValues(item, `${where}.${key}`)
  }
}

/**
 * Canonical JSON (section 3): no spaces, and ASCII only. JSON.stringify writes `"`, `\`, the short escapes (\b \f \n \r \t) and \u00xx for the other
 * control characters; then `|`, DEL and every non-ASCII character become \uxxxx in lowercase hex. Without the `u` flag, a character above U+FFFF matches
 * as its two halves, each escaped, which is the surrogate pair the spec asks for. `|` and DEL can only occur inside strings, so replacing them
 * everywhere is safe.
 */
export function canonicalJson(value: unknown): string {
  checkValues(value, 'string')
  return JSON.stringify(value).replace(/[\u007f-￿|]/g, (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'))
}

/** The envelope around a payload (section 1): the checksum covers everything from the `I` of IM1 to the `:` before it. */
export function envelope(kind: ExchangeKind, payload: string): string {
  const head = `IM1:${kind}:j:${payload.length}:${payload}:`
  return head + crc32(head)
}

/** The producer every string of the web app names (`by`, section 2). The app has no version constant, so it names the web app only, never a person. */
export const WEB_PRODUCER = 'RaidDesk/web'

/** A new string id: the kind's letter, `-` and twelve random letters and digits. */
export function newExchangeId(letter: string, random: (bytes: Uint8Array<ArrayBuffer>) => Uint8Array = (bytes) => crypto.getRandomValues(bytes)): string {
  const alphabet = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
  return `${letter}-` + [...random(new Uint8Array(12))].map((byte) => alphabet[byte % alphabet.length]).join('')
}

// ---- Reading (section 1.1)

/** What a string holds once it reads: its payload with section 3's reader rules applied, and the rows the content check rejected. */
export type ReadEnvelope = { kind: ExchangeKind; model: Record<string, unknown>; rowErrors: string[] }
/**
 * The content check of one kind (step 9): the row errors in the order met, or ExchangeReadError E_PAYLOAD for a broken top level. The importers pass their own;
 * without one, a string that passes steps 1 to 8 reads with no row errors.
 */
export type ContentCheck = (model: Record<string, unknown>) => string[]

const MAX_DEPTH = 16 // levels of lists and objects, the top-level object counting as the first (section 3)
const allowed = (code: number) => code >= 0x20 && code <= 0x7e && code !== 0x7c

/** Section 3's integers: whole numbers between -2^53 and 2^53 (so 2.0 is 2, and 2.5 is a wrong type). */
export const isExchangeInt = (value: unknown): value is number => typeof value === 'number' && Number.isInteger(value) && Math.abs(value) <= 2 ** 53

// A high surrogate not followed by a low one, or a low one not after a high one (a loop: lookbehind isn't in every browser the guild uses).
function hasLoneSurrogate(text: string): boolean {
  for (let index = 0; index < text.length; index++) {
    const code = text.charCodeAt(index)
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = text.charCodeAt(index + 1)
      if (!(next >= 0xdc00 && next <= 0xdfff)) return true
      index++
    } else if (code >= 0xdc00 && code <= 0xdfff) return true
  }
  return false
}

function depthOf(value: unknown): number {
  let deepest = 0
  const stack: [unknown, number][] = [[value, 1]]
  while (stack.length) {
    const [item, level] = stack.pop() as [unknown, number]
    if (item === null || typeof item !== 'object') continue
    deepest = Math.max(deepest, level)
    for (const child of Array.isArray(item) ? item : Object.values(item)) stack.push([child, level + 1])
  }
  return deepest
}

// Section 3's reader rules: null and false in a field are absent, null in a list is an error, a lone surrogate is an error. Integers need nothing
// here: JSON.parse already reads 2.0 and 2e0 as 2. Each field is defined, not assigned, so a "__proto__" key is an unknown field (as JSON.parse
// and the reference reader have it) and never sets the object's prototype.
function normalize(value: unknown): unknown {
  if (Array.isArray(value)) {
    if (value.some((entry) => entry === null)) throw new ExchangeReadError('E_PAYLOAD', 'null in a list')
    return value.map(normalize)
  }
  if (value !== null && typeof value === 'object') {
    const out: Record<string, unknown> = {}
    for (const [key, entry] of Object.entries(value)) {
      if (entry !== null && entry !== false) Object.defineProperty(out, key, { value: normalize(entry), enumerable: true, writable: true, configurable: true })
    }
    return out
  }
  if (typeof value === 'string' && hasLoneSurrogate(value)) throw new ExchangeReadError('E_PAYLOAD', 'lone surrogate')
  return value
}

function decodePayload(payload: string): Record<string, unknown> {
  let parsed: unknown
  try {
    parsed = JSON.parse(payload)
  } catch (error) {
    throw new ExchangeReadError('E_PAYLOAD', error instanceof Error ? error.message : 'not JSON')
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new ExchangeReadError('E_PAYLOAD', 'not an object')
  if (depthOf(parsed) > MAX_DEPTH) throw new ExchangeReadError('E_PAYLOAD', 'nested too deeply')
  return normalize(parsed) as Record<string, unknown>
}

// Steps 1 and 2: the pasted text without CR, LF and tab, and where its first envelope starts.
function prepare(text: string): { data: string; start: number } {
  const data = text.replace(/[\r\n\t]/g, '')
  const start = data.indexOf('IM1:')
  if (start < 0) throw new ExchangeReadError(/IM[0-9]+:/.test(data) ? 'E_VERSION' : 'E_NOT_IM')
  return { data, start }
}

// Steps 3 to 9 for the envelope that starts at `start` (the I of IM1).
function readOne(data: string, start: number, box: ExchangeKind, check?: ContentCheck): ReadEnvelope & { end: number } {
  const parts: string[] = []
  let pos = start + 4
  for (let part = 0; part < 3; part++) {
    const end = data.indexOf(':', pos)
    if (end < 0) throw new ExchangeReadError('E_MALFORMED', 'header')
    parts.push(data.slice(pos, end))
    pos = end + 1
  }
  const [kind, encoding, length] = parts as [string, string, string]
  if (!/^(0|[1-9][0-9]*)$/.test(length)) throw new ExchangeReadError('E_MALFORMED', 'length')
  if (kind !== box) throw new ExchangeReadError('E_KIND', kind, kind)
  if (encoding !== 'j') throw new ExchangeReadError('E_ENCODING', encoding)
  const payloadEnd = pos + Number(length)
  const stop = payloadEnd + 9 // the payload, a ":" and 8 hex digits
  // Before the length is trusted: a pasted "smart" quote counts differently in Lua's bytes and JavaScript's units, but everything before it is ASCII,
  // so both readers stop at the same character.
  for (let index = start; index < Math.min(stop, data.length); index++) {
    if (!allowed(data.charCodeAt(index))) throw new ExchangeReadError('E_CHARS', `at character ${index - start + 1}`)
  }
  if (data.length < stop) throw new ExchangeReadError('E_TRUNCATED', `${data.length - start} of ${stop - start}`)
  const crc = data.slice(payloadEnd + 1, stop)
  if (data[payloadEnd] !== ':' || !/^[0-9a-f]{8}$/.test(crc)) throw new ExchangeReadError('E_MALFORMED', 'checksum')
  if (crc32(data.slice(start, payloadEnd + 1)) !== crc) throw new ExchangeReadError('E_CHECKSUM')
  const model = decodePayload(data.slice(pos, payloadEnd))
  const schema = model.schema
  if (!isExchangeInt(schema)) throw new ExchangeReadError('E_PAYLOAD', 'schema')
  if (schema < 1 || schema > EXCHANGE_SCHEMAS[box]) throw new ExchangeReadError('E_SCHEMA', String(schema))
  return { kind: box, model, rowErrors: check ? check(model) : [], end: stop }
}

/**
 * The app's importer (step 10): every envelope in the pasted text, in order, so two loot masters' strings pasted together both read. The whole paste
 * fails with the first error, whichever string it is in: a damaged paste is copied again, never half imported.
 */
export function readEnvelopes(text: string, box: ExchangeKind, check?: ContentCheck): ReadEnvelope[] {
  const { data, start } = prepare(text)
  const found: ReadEnvelope[] = []
  for (let at = start; at >= 0;) {
    const { end, ...envelope } = readOne(data, at, box, check)
    found.push(envelope)
    at = data.indexOf('IM1:', end)
  }
  return found
}

/** The addon's import box: exactly one envelope. Another "IM1:" after it is E_MULTIPLE, whatever follows, so a broken second string is never read. */
export function readSingleEnvelope(text: string, box: ExchangeKind, check?: ContentCheck): ReadEnvelope {
  const { data, start } = prepare(text)
  const { end, ...envelope } = readOne(data, start, box, check)
  if (data.indexOf('IM1:', end) >= 0) throw new ExchangeReadError('E_MULTIPLE')
  return envelope
}

// ---- The messages (section 1.1's table, the same on both sides)

const KIND_LABEL: Record<ExchangeKind, string> = { night: 'night', awards: 'awards', drops: 'drops', invites: 'invites', attendance: 'attendance' }
const WHERE_IT_GOES: Record<ExchangeKind, string> = {
  night: 'Paste night strings into the addon.',
  awards: 'Paste awards strings into the Raid Desk importer.',
  drops: "Paste drops strings into the Raid Desk's drop list import.",
  invites: "Paste invites strings into the addon's Invites tab.",
  attendance: "Paste attendance strings into the Raid Desk's attendance editor.",
}
const article = (word: string) => (/^[aeiou]/i.test(word) ? 'an' : 'a')
const isKind = (value: string | undefined): value is ExchangeKind => value !== undefined && Object.hasOwn(EXCHANGE_SCHEMAS, value)

/** What the person who pasted reads: the spec's message for the code, with its details in parentheses where the table has them. */
export function exchangeMessage(error: ExchangeReadError, box: ExchangeKind): string {
  switch (error.code) {
    case 'E_NOT_IM': return 'This is not an Intrepid Manager string.'
    case 'E_VERSION': return 'This string was made by a newer version. Update the addon (or reload the Raid Desk) and try again.'
    case 'E_KIND': {
      const found = error.found ?? error.detail
      const base = `This is ${article(found)} ${found} string; this box takes ${KIND_LABEL[box]} strings.`
      return isKind(found) ? `${base} ${WHERE_IT_GOES[found]}` : base
    }
    case 'E_ENCODING': return 'This string uses a format this version cannot read. Update the addon (or reload the Raid Desk).'
    case 'E_MALFORMED': return 'This string is damaged. Copy it again from the source.'
    case 'E_TRUNCATED': {
      const [got, expected] = error.detail.split(' of ')
      return `Only part of the string arrived (${got} of ${expected} characters). Copy it again, all of it.`
    }
    case 'E_CHARS': return 'The string contains characters it should not (often a word processor or chat app changed quotes). Copy it again from the source.'
    case 'E_CHECKSUM': return 'The string was changed after it was copied. Copy it again from the source.'
    case 'E_PAYLOAD': return `The string is complete but its contents cannot be read (${error.detail || 'unknown'}). Tell the addon maintainers.`
    case 'E_SCHEMA': return `This string uses schema ${error.detail}; this version reads up to ${EXCHANGE_SCHEMAS[box]}. Update the addon (or reload the Raid Desk).`
    case 'E_MULTIPLE': return `More than one string was pasted. Paste one ${KIND_LABEL[box]} string.`
  }
}
