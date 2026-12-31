// The attendance string a leader pastes into the attendance editor (RAID-005): the addon's roll of one raid of the night, as docs/spec/exchange-v0.md
// section 16 has it. This reads and checks it; attendanceFill.ts says what it means for the list. Pure, with no imports beyond the envelope reader, so
// Node tests it on the shared cases (docs/spec/fixtures/).
import { ExchangeReadError, exchangeMessage, isExchangeInt, readEnvelopes } from '../../shared/lib/exchangeString.ts'

export type RollCheck = { at: number; kind: 'start' | 'boss' | 'look'; name?: string; id?: number }
export type RollPerson = {
  name: string; class?: string; list?: 'team' | 'bench'; asked?: number; invited?: number
  first?: number // seconds, as every time here: first and last seen inside since the start (absent: never)
  last?: number
  there: number[] // the checks they were there for, from 1
}
export type AttendanceRoll = {
  schema: number; id: string; at: number; by: string
  raid: { id: string; date: string; name?: string; size?: 10 | 20 | 40 }
  team: string
  start: number
  how: 'fight' | 'boss' | 'hand'
  last: number
  blind?: true
  checks: RollCheck[]
  people: RollPerson[]
}

const MAX_CHECKS = 60
const MAX_PEOPLE = 150
const ID = /^[A-Za-z0-9_-]{1,64}$/
const DATE = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/

type Loose = Record<string, unknown>
const isObject = (value: unknown): value is Loose => value !== null && typeof value === 'object' && !Array.isArray(value)
const whole = (value: unknown, low: number, high?: number): value is number => isExchangeInt(value) && value >= low && (high === undefined || value <= high)
/** Section 2's text: code points up to the limit and no NUL. */
const isText = (value: unknown, limit: number): value is string => typeof value === 'string' && [...value].length <= limit && !value.includes('\u0000')
const isFilled = (value: unknown, limit: number): value is string => isText(value, limit) && value.replace(/^ +| +$/g, '') !== ''
const optional = (value: unknown, test: (value: unknown) => boolean) => value === undefined || test(value)
const topLevel = (ok: boolean, what: string) => { if (!ok) throw new ExchangeReadError('E_PAYLOAD', what) }

const raidOk = (raid: unknown) => isObject(raid) && typeof raid.id === 'string' && ID.test(raid.id) && typeof raid.date === 'string' && DATE.test(raid.date)
  && optional(raid.name, (value) => isText(value, 120)) && (raid.size === undefined || raid.size === 10 || raid.size === 20 || raid.size === 40)

const checkOk = (check: unknown, index: number) => isObject(check) && whole(check.at, 0) && optional(check.name, (value) => isText(value, 100))
  && optional(check.id, (value) => whole(value, 1)) && (index === 0 ? check.kind === 'start' : check.kind === 'boss' || check.kind === 'look')

function personOk(person: unknown, checks: number): boolean {
  if (!(isObject(person) && isFilled(person.name, 160) && optional(person.class, (value) => isText(value, 40))
    && (person.list === undefined || person.list === 'team' || person.list === 'bench')
    && [person.asked, person.invited, person.first, person.last].every((time) => optional(time, (value) => whole(value, 0))))) return false
  if ((person.first === undefined) !== (person.last === undefined)) return false
  if (person.first !== undefined && (person.first as number) > (person.last as number)) return false
  const there = person.there
  return Array.isArray(there) && there.every((n, index) => whole(n, 1, checks) && (index === 0 || n > there[index - 1])) && (person.first !== undefined || !there.length)
}

/** Section 16.1's content check: the people that break a rule as `person:N`, or E_PAYLOAD for anything else that does. */
export function checkAttendance(model: Loose): string[] {
  topLevel(typeof model.id === 'string' && ID.test(model.id) && whole(model.at, 0) && isFilled(model.by, 60), 'header')
  topLevel(raidOk(model.raid), 'raid')
  topLevel(isFilled(model.team, 60), 'team')
  topLevel(whole(model.start, 0) && (model.how === 'fight' || model.how === 'boss' || model.how === 'hand') && whole(model.last, 0) && (model.blind === undefined || model.blind === true), 'start')
  const { checks, people } = model
  topLevel(Array.isArray(checks) && checks.length >= 1 && checks.length <= MAX_CHECKS && checks.every(checkOk), 'checks')
  topLevel(Array.isArray(people) && people.length >= 1 && people.length <= MAX_PEOPLE, 'people')
  return (people as unknown[]).flatMap((person, index) => personOk(person, (checks as unknown[]).length) ? [] : [`person:${index + 1}`])
}

/** One roll as read: without the people that failed, and how many those were. */
export type ReadRoll = { roll: AttendanceRoll; unread: number }
export type AttendancePaste = { ok: true; rolls: ReadRoll[] } | { ok: false; code: ExchangeReadError['code']; message: string }

/** Every attendance string in the pasted text. A damaged paste fails whole, with the spec's message for the person who pasted it. */
export function readAttendancePaste(text: string): AttendancePaste {
  try {
    const rolls = readEnvelopes(text, 'attendance', checkAttendance).map(({ model, rowErrors }) => {
      const failed = new Set(rowErrors)
      const people = (model.people as RollPerson[]).filter((_, index) => !failed.has(`person:${index + 1}`))
      return { roll: { ...(model as AttendanceRoll), people }, unread: rowErrors.length }
    })
    return { ok: true, rolls }
  } catch (error) {
    if (error instanceof ExchangeReadError) return { ok: false, code: error.code, message: exchangeMessage(error, 'attendance') }
    throw error
  }
}
