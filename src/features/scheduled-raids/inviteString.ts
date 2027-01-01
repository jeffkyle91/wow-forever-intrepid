// "Copy invite list" (ADDON-008): every team of a night's scheduled raids, as the invites string of docs/spec/exchange-v0.md section 15, which each
// leader who invites pastes once into the addon's Invites tab and picks their raid there. Everything comes from the lineups and the roster the page
// already holds; nothing is saved. Pure, so Node tests it.
//
// What is in it:
// - One list per team that has somebody in its lineup, for every raid size a raid uses: the raids by start time, the larger size first (the 40 is
//   before the 20), then the lineup's own team order.
// - A list's raid has the name of the place its size goes to ("Onyxia's Lair" for the 40), not the scheduled raid's title, which covers all its sizes:
//   the addon says it in the whispers it answers.
// - A list's `players`: the characters in the team's lineup. Someone waiting for a lineup decision (overflow) is not in it yet, so they are left out
//   and named.
// - A list's `bench`: the lineup size's assigned bench, the same for every team of that size, kept apart: the addon invites nobody from it by itself.
// - The roster of a raid has the class and role each signed up with for it (signupRoster), as the Groups tab does: an off-spec healer is a Healer.
// - The game invites by full name, so a character with no surname on the roster goes in the list (the leader sees who is missing) but is named in a
//   warning: the addon cannot invite them.

import { canonicalJson, envelope, ordered, type Plain } from '../../shared/lib/exchangeString.ts'

type Size = 10 | 20 | 40
export type Invitee = { name: string; surname?: string; class?: string; role?: string }
export type InviteList = { raid: { id: string; date: string; name?: string; size?: Size }; team: string; players: Invitee[]; bench?: Invitee[] }
export type InvitesModel = { schema: 1; id: string; at: number; by: string; lists: InviteList[] }

// The canonical field order (section 15.1; addon/tools/exchange_fixtures.py has the same lists).
const INVITES = ['schema', 'id', 'at', 'by', 'lists']
const LIST = ['raid', 'team', 'players', 'bench']
const RAID = ['id', 'date', 'name', 'size']
const INVITEE = ['name', 'surname', 'class', 'role']

/** The invites string for a model, exactly as the fixtures have it. Throws on a field the spec does not have. */
export function encodeInvites(model: InvitesModel): string {
  const out: Plain = ordered(model, INVITES, 'invites')
  out.lists = model.lists.map((list, at) => {
    const entry: Plain = ordered(list, LIST, `lists[${at}]`)
    entry.raid = ordered(list.raid, RAID, `lists[${at}].raid`)
    entry.players = list.players.map((player, index) => ordered(player, INVITEE, `lists[${at}].players[${index}]`))
    if (list.bench) entry.bench = list.bench.map((player, index) => ordered(player, INVITEE, `lists[${at}].bench[${index}]`))
    return entry
  })
  return envelope('invites', canonicalJson(out))
}

// Structural types, so Node runs the tests directly: PlayerRecord, RaidRecord and ScheduledLineup satisfy them.
type Player = { id: string; name: string; surname?: string; className: string; role?: string }
type Team = { key: string; name: string; characterIds: readonly string[]; overflowCharacterIds?: readonly string[] }
type Raid = { id: string; date: string; time?: string; name: string; size: Size; zones?: readonly { name: string; size: Size }[]; status?: string }
type Lineup = { size: Size; teams: readonly Team[]; bench: readonly string[] }
export type InviteInput = {
  id: string
  at: number
  by: string
  /** The night's raids (inviteNight), each with its lineups as saved (none: nobody has made one yet) and the roster as signed up for that raid. */
  raids: readonly { raid: Raid; lineups: readonly Lineup[]; roster: readonly Player[] }[]
}
export type InviteResult = { ok: true; model: InvitesModel; text: string; warnings: string[] } | { ok: false; error: string }

const text = (value: string | undefined) => {
  const trimmed = value?.trim()
  return trimmed ? trimmed : undefined
}
const fullName = (player: Player) => [text(player.name), text(player.surname)].filter(Boolean).join(' ')
// The game's names compare with ASCII letters lowercased only (section 2).
const nameKey = (name: string) => name.replace(/ +/g, ' ').replace(/[A-Z]/g, (letter) => letter.toLowerCase())
const listed = (names: Iterable<string>) => [...new Set(names)].join(', ')

/** The raids of the night a raid is on: every raid of its date that is not cancelled, by start time. A raid saved without one starts at `usualTime`. */
export function inviteNight<T extends Raid>(raids: readonly T[], date: string, usualTime: string): T[] {
  return raids.filter((raid) => raid.date === date && raid.status !== 'cancelled').sort((a, b) => (a.time ?? usualTime).localeCompare(b.time ?? usualTime) || a.id.localeCompare(b.id))
}

const MAX_RAID_NAME = 120

/** Where a raid's lineup of a size goes: the names of its zones of that size ("Onyxia's Lair", or two with a plus), or the raid's own name when it has none. */
function placeName(raid: Raid, size: Size): string | undefined {
  const zones = new Set((raid.zones ?? []).flatMap((zone) => (zone.size === size ? text(zone.name) ?? [] : [])))
  const name = [...([...zones].join(' + ') || text(raid.name) || '')]
  return text((name.length > MAX_RAID_NAME ? [...name.slice(0, MAX_RAID_NAME - 3), '...'] : name).join(''))
}

const plainLabel = (list: InviteList) => `${list.raid.size}-player ${list.raid.name ?? 'raid'}, ${list.team}`

/** What a list is called in the dialog: "40-player Onyxia's Lair, Brown Team"; a later list of the night with the same words has its number after them. */
export function inviteListLabel(list: InviteList, lists: readonly InviteList[]): string {
  const label = plainLabel(list)
  const same = lists.filter((other) => plainLabel(other) === label)
  return same.indexOf(list) > 0 ? `${label} (${same.indexOf(list) + 1})` : label
}

/** The night's string, with what the leader should know before copying it (who the addon cannot invite, who is not on a list, and which raid has none). */
export function buildInvites(input: InviteInput): InviteResult {
  const lists: InviteList[] = []
  const noSurname: string[] = []
  const pending: string[] = []
  const twice: string[] = []
  const gone = new Set<string>()
  const empty: string[] = []

  for (const { raid, lineups, roster } of input.raids) {
    const byId = new Map(roster.map((player) => [player.id, player]))
    const known = (ids: readonly string[]) => ids.flatMap((id) => {
      const player = byId.get(id)
      if (!player) gone.add(id)
      return player ?? []
    }).sort((a, b) => fullName(a).localeCompare(fullName(b)))
    const invitee = (player: Player): Invitee => ({ name: text(player.name) ?? '', surname: text(player.surname), class: text(player.className), role: text(player.role) })
    const sizes = new Set(raid.zones?.length ? raid.zones.map((zone) => zone.size) : [raid.size])
    const used = lineups.filter((lineup) => sizes.has(lineup.size)).sort((a, b) => b.size - a.size)
    const before = lists.length
    for (const lineup of used) {
      const bench = known(lineup.bench)
      for (const team of lineup.teams) {
        const players = known(team.characterIds)
        pending.push(...(team.overflowCharacterIds ?? []).flatMap((id) => byId.get(id) ?? []).map(fullName))
        if (players.length === 0) continue
        const seen = new Set<string>()
        for (const player of [...players, ...bench]) {
          if (!text(player.surname)) {
            noSurname.push(fullName(player))
            continue
          }
          const key = nameKey(fullName(player))
          if (seen.has(key)) twice.push(fullName(player))
          seen.add(key)
        }
        lists.push({
          raid: { id: raid.id, date: raid.date, name: placeName(raid, lineup.size), size: lineup.size },
          team: team.name,
          players: players.map(invitee),
          bench: bench.length > 0 ? bench.map(invitee) : undefined,
        })
      }
    }
    if (lists.length === before) empty.push(raid.name)
  }
  if (lists.length === 0) return { ok: false, error: 'Nobody is in a lineup of this night yet.' }

  const warnings: string[] = []
  if (empty.length > 0) warnings.push(`Nobody is in a lineup yet, so not on the list: ${listed(empty)}.`)
  if (noSurname.length > 0) warnings.push(`No surname on the roster, so invite by hand: ${listed(noSurname)}.`)
  if (pending.length > 0) warnings.push(`Waiting for a lineup decision, so not on the list: ${listed(pending)}.`)
  if (gone.size > 0) warnings.push(`${gone.size === 1 ? '1 character is' : `${gone.size} characters are`} no longer on the roster, so not on the list.`)
  if (twice.length > 0) warnings.push(`On the roster twice with the same full name: ${listed(twice)}. The addon invites the name once.`)
  const model: InvitesModel = { schema: 1, id: input.id, at: input.at, by: input.by, lists }
  return { ok: true, model, text: encodeInvites(model), warnings }
}
