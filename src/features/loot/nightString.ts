// The night string's writer (ADDON-002, issue #193): a night model (docs/spec/exchange-v0.md section 5.1) to the one line the loot master pastes into the
// addon's import box. Section 1 is the envelope (IM1:night:j:<length>:<payload>:<crc>), section 3 the canonical JSON. The fixtures in
// docs/spec/fixtures/ are the authority, and the unit tests compare this writer's output with them byte for byte. Its one import, the shared envelope writer,
// has no runtime imports either, so Node runs the tests directly. copyForAddon.ts builds the model from the app's own data.

import { canonicalJson, crc32, envelope, ordered, type Plain } from '../../shared/lib/exchangeString.ts'

export type NightRaid = { id: string; date: string; name?: string; size?: 10 | 20 | 40 }
export type NightKnown = { id: string; rev: number }
/** What a copy covers (draft 6): every shown priority of the phase (no zones), or only these zones plus the priorities with no zone. */
export type NightScope = { zones?: number[] }
export type NightPlayer = { k: number; id: string; name: string; surname?: string; class?: string; role?: string; main?: number; locked?: true }
export type NightBoss = { npcId: number; name: string; zoneId?: number }
/** A zone's name (draft 7), for the addon's zone headings: 1 to 80 characters. */
export type NightZone = { zoneId: number; name: string }
/** A line (section 5.1). `awardedAt` (draft 8): the date of the award an awarded line stands on, YYYY-MM-DD, when it is a day on the calendar. */
export type NightLine = { k: number; awarded?: true; awardedAt?: string } | { name: string; awarded?: true; awardedAt?: string } | { text: string; done?: true }
/**
 * An award of the item that no line stands on (draft 9): who received it, as the Raid Desk shows the name (`to`), their roster id when the copy's roster has
 * them, how it was decided when the award says so, and its date when that is a day on the calendar.
 */
export type NightOutside = { toId?: string; to: string; decision?: 'council' | 'roll' | 'other'; awardedAt?: string }
/** `outside` (draft 9): the awards outside the list, oldest first; `outsideMore`: how many earlier ones were left out. */
export type NightPriority = { id: string; rev?: number; item: string; itemId?: number; encounter?: string; npcId?: number; zoneId?: number; note?: string; lines: NightLine[]; outside?: NightOutside[]; outsideMore?: number }
export type NightModel = {
  schema: 1
  id: string
  at: number
  by: string
  phase: number
  scope?: NightScope
  raid?: NightRaid
  known?: NightKnown[]
  roster: NightPlayer[]
  bosses?: NightBoss[]
  zones?: NightZone[]
  priorities: NightPriority[]
}

// The canonical field order of every object (the tables of section 5.1; addon/tools/exchange_fixtures.py has the same lists).
const NIGHT = ['schema', 'id', 'at', 'by', 'phase', 'scope', 'raid', 'known', 'roster', 'bosses', 'zones', 'priorities']
const SCOPE = ['zones']
const RAID = ['id', 'date', 'name', 'size']
const KNOWN = ['id', 'rev']
const PLAYER = ['k', 'id', 'name', 'surname', 'class', 'role', 'main', 'locked']
const BOSS = ['npcId', 'name', 'zoneId']
const ZONE = ['zoneId', 'name']
const PRIORITY = ['id', 'rev', 'item', 'itemId', 'encounter', 'npcId', 'zoneId', 'note', 'lines', 'outside', 'outsideMore']
const LINE = ['k', 'name', 'text', 'awarded', 'awardedAt', 'done']
const OUTSIDE = ['toId', 'to', 'decision', 'awardedAt']

/** The model with every object's fields in canonical order. */
export function canonicalNight(model: NightModel): Plain {
  const out = ordered(model, NIGHT, 'night')
  if (model.scope) out.scope = ordered(model.scope, SCOPE, 'scope')
  if (model.raid) out.raid = ordered(model.raid, RAID, 'raid')
  if (model.known) out.known = model.known.map((entry, index) => ordered(entry, KNOWN, `known[${index}]`))
  out.roster = model.roster.map((player, index) => ordered(player, PLAYER, `roster[${index}]`))
  if (model.bosses) out.bosses = model.bosses.map((boss, index) => ordered(boss, BOSS, `bosses[${index}]`))
  if (model.zones) out.zones = model.zones.map((zone, index) => ordered(zone, ZONE, `zones[${index}]`))
  out.priorities = model.priorities.map((priority, index) => ({
    ...ordered(priority, PRIORITY, `priorities[${index}]`),
    lines: priority.lines.map((line, at) => ordered(line, LINE, `priorities[${index}].lines[${at}]`)),
    ...(priority.outside ? { outside: priority.outside.map((entry, at) => ordered(entry, OUTSIDE, `priorities[${index}].outside[${at}]`)) } : {}),
  }))
  return out
}

// The writer the exchange strings share (shared/lib/exchangeString.ts); exported here too, as before.
export { canonicalJson, crc32, envelope }

/** The night string for a model, exactly as the fixtures have it. Throws on a field the spec does not have, a number that is not an integer or a lone surrogate. */
export function encodeNight(model: NightModel): string {
  return envelope('night', canonicalJson(canonicalNight(model)))
}
