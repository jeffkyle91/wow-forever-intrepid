// The attendance string (docs/spec/exchange-v0.md section 16, RAID-005): what the attendance editor's box reads. Every name and id here is invented.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, test } from 'node:test'
import { checkAttendance, readAttendancePaste } from '../../src/features/raid-history/attendanceString.ts'
import { canonicalJson, envelope, exchangeMessage, ExchangeReadError, readEnvelopes } from '../../src/shared/lib/exchangeString.ts'

const fixture = (name: string) => readFileSync(new URL(`../../docs/spec/fixtures/${name}`, import.meta.url), 'utf8')
type Case = { file: string; box: string; expect: string; rowErrors?: string[]; sameAs?: string; envelopes?: number }
const cases = (JSON.parse(fixture('cases/cases.json')) as Case[]).filter((entry) => entry.box === 'attendance')
const small = () => JSON.parse(fixture('attendance-small.model.json'))
const paste = (model: object) => readAttendancePaste(envelope('attendance', canonicalJson(model)))

describe('the attendance box and the spec cases', () => {
  test('there are cases for it', () => assert.ok(cases.length >= 15))
  for (const entry of cases) {
    test(`${entry.file}: ${entry.expect}${entry.rowErrors ? ` without ${entry.rowErrors.length} people` : ''}`, () => {
      const result = readAttendancePaste(fixture(entry.file))
      if (!result.ok) { assert.equal(result.code, entry.expect); assert.ok(result.message.length > 10); return }
      assert.equal('OK', entry.expect)
      if (entry.envelopes !== undefined) assert.equal(result.rolls.length, entry.envelopes)
      if (entry.sameAs) assert.deepEqual(result.rolls[0].roll, JSON.parse(fixture(`${entry.sameAs}.model.json`)))
      const errors = readEnvelopes(fixture(entry.file), 'attendance', checkAttendance).flatMap((one) => one.rowErrors)
      assert.deepEqual(errors, entry.rowErrors ?? [])
      assert.equal(result.rolls.reduce((sum, one) => sum + one.unread, 0), errors.length)
    })
  }

  test('the people that could not be read are left out, the others stay', () => {
    const result = readAttendancePaste(fixture('cases/attendance-ok-row-errors.txt'))
    assert.ok(result.ok)
    assert.deepEqual(result.rolls[0].roll.people.map((person) => person.name), ['Edda Pyre'])
  })
})

describe('the content check', () => {
  test('a person: seen at a check means seen, both times or neither, checks in order', () => {
    const broken = (change: (person: Record<string, unknown>) => void) => {
      const model = small()
      change(model.people[0])
      const result = paste(model)
      assert.ok(result.ok)
      return result.rolls[0].unread
    }
    assert.equal(broken(() => {}), 0)
    assert.equal(broken((person) => { delete person.last }), 1)
    assert.equal(broken((person) => { delete person.first; delete person.last }), 1)
    assert.equal(broken((person) => { delete person.first; delete person.last; person.there = [] }), 0)
    assert.equal(broken((person) => { person.there = [] }), 0) // (seen between two checks only)
    assert.equal(broken((person) => { person.there = [1, 1] }), 1)
    assert.equal(broken((person) => { person.there = [0] }), 1)
    assert.equal(broken((person) => { person.name = 'x'.repeat(161) }), 1)
    assert.equal(broken((person) => { person.future = { nested: true } }), 0)
  })

  test('a broken check stops the string: the people point at them', () => {
    for (const change of [
      (model: ReturnType<typeof small>) => { model.checks[1].kind = 'wipe' },
      (model: ReturnType<typeof small>) => { delete model.checks[2].at },
      (model: ReturnType<typeof small>) => { model.checks[1].name = 'x'.repeat(101) },
      (model: ReturnType<typeof small>) => { model.checks = Array.from({ length: 61 }, (_, index) => ({ at: 1, kind: index ? 'look' : 'start' })) },
    ]) {
      const model = small()
      change(model)
      const result = paste(model)
      assert.equal(result.ok, false)
      assert.equal(!result.ok && result.code, 'E_PAYLOAD')
    }
  })
})

test('an attendance string in another box, and another string in this one, say where they go', () => {
  const other = readAttendancePaste(fixture('awards-small.j.txt'))
  assert.equal(!other.ok && other.message, 'This is an awards string; this box takes attendance strings. Paste awards strings into the Raid Desk importer.')
  assert.equal(exchangeMessage(new ExchangeReadError('E_KIND', 'attendance', 'attendance'), 'awards'), "This is an attendance string; this box takes awards strings. Paste attendance strings into the Raid Desk's attendance editor.")
  assert.equal(!readAttendancePaste('hello').ok, true)
})
