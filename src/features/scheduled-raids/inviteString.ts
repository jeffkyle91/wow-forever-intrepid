// "Copy invite list" (ADDON-008): one team of a scheduled raid's lineup, as the invites string of docs/spec/exchange-v0.md section 15, which a leader
// pastes into the addon's Invites tab. Everything comes from the lineup and the roster the page already holds; nothing is saved. Pure, so Node tests it.
//
// Who is on it:
// - `players`: the characters in the team's lineup. Someone waiting for a lineup decision (overflow) is not in it yet, so they are left out and named.
// - `bench`: the lineup size's assigned bench, one list for every team of that size, kept apart: the addon invites them only when the leader says so.
// - The roster passed in has the class and role each signed up with for this raid (signupRoster), as the Groups tab does: an off-spec healer is a Healer.
// - The game invites by full name, so a character with no surname on the roster goes in the list (the leader sees who is missing) but is named in a
//   warning: the addon cannot invite them.

import { canonicalJson, envelope, ordered, type Plain } from '../../shared/lib/exchangeString.ts'

export type Invitee = { name: string; surname?: string; class?: string; role?: string }
export type InvitesModel = {
  schema: 1
  id: string
  at: number
  by: string
  raid: { id: string; date: string; name?: string; size?: 10 | 20 | 40 }
  team: string
  players: Invitee[]
  bench?: Invitee[]
}

// The canonical field order (section 15.1; addon/tools/exchange_fixtures.py has the same lists).
const INVITES = ['schema', 'id', 'at', 'by', 'raid', 'team', 'players', 'bench']
const RAID = ['id', 'date', 'name', 'size']
const INVITEE = ['name', 'surname', 'class', 'role']

/** The invites string for a model, exactly as the fixtures have it. Throws on a field the spec does not have. */
export function encodeInvites(model: InvitesModel): string {
  const out: Plain = ordered(model, INVITES, 'invites')
  out.raid = ordered(model.raid, RAID, 'raid')
  out.players = model.players.map((player, index) => ordered(player, INVITEE, `players[${index}]`))
  if (model.bench) out.bench = model.bench.map((player, index) => ordered(player, INVITEE, `bench[${index}]`))
  return envelope('invites', canonicalJson(out))
}

// Structural types, so Node runs the tests directly: PlayerRecord, RaidRecord and ScheduledLineup satisfy them.
type Player = { id: string; name: string; surname?: string; className: string; role?: string }
type Team = { key: string; name: string; characterIds: readonly string[]; overflowCharacterIds?: readonly string[] }
export type InviteInput = {
  id: string
  at: number
  by: string
  raid: { id: string; date: string; name: string; size: 10 | 20 | 40 }
  /** The lineup of one raid size, as saved with the raid. */
  lineup: { size: 10 | 20 | 40; teams: readonly Team[]; bench: readonly string[] }
  teamKey: string
  roster: readonly Player[]
}
export type InviteResult = { ok: true; model: InvitesModel; text: string; warnings: string[] } | { ok: false; error: string }

const text = (value: string | undefined) => {
  const trimmed = value?.trim()
  return trimmed ? trimmed : undefined
}
const fullName = (player: Player) => [text(player.name), text(player.surname)].filter(Boolean).join(' ')
// The game's names compare with ASCII letters lowercased only (section 2).
const nameKey = (name: string) => name.replace(/ +/g, ' ').replace(/[A-Z]/g, (letter) => letter.toLowerCase())
const listed = (names: readonly string[]) => names.join(', ')

/** The teams of a lineup that have someone to invite, in the lineup's order. */
export function inviteTeams(lineup: InviteInput['lineup'], roster: readonly { id: string }[]): { key: string; name: string; count: number }[] {
  const known = new Set(roster.map((player) => player.id))
  return lineup.teams.map((team) => ({ key: team.key, name: team.name, count: team.characterIds.filter((id) => known.has(id)).length })).filter((team) => team.count > 0)
}

/** The string for one team, with what the leader should know before copying it (who the addon cannot invite, and who is not on the list). */
export function buildInvites(input: InviteInput): InviteResult {
  const team = input.lineup.teams.find((entry) => entry.key === input.teamKey)
  if (!team) return { ok: false, error: 'This team is no longer in the lineup.' }
  const byId = new Map(input.roster.map((player) => [player.id, player]))
  const known = (ids: readonly string[]) => ids.flatMap((id) => byId.get(id) ?? []).sort((a, b) => fullName(a).localeCompare(fullName(b)))
  const players = known(team.characterIds)
  const bench = known(input.lineup.bench)
  if (players.length === 0) return { ok: false, error: `Nobody is in the lineup of ${team.name}.` }

  const warnings: string[] = []
  const noSurname = [...players, ...bench].filter((player) => !text(player.surname))
  if (noSurname.length > 0) warnings.push(`No surname on the roster, so invite by hand: ${listed(noSurname.map(fullName))}.`)
  const pending = known(team.overflowCharacterIds ?? [])
  if (pending.length > 0) warnings.push(`Waiting for a lineup decision, so not on the list: ${listed(pending.map(fullName))}.`)
  const gone = team.characterIds.length + input.lineup.bench.length - players.length - bench.length
  if (gone > 0) warnings.push(`${gone === 1 ? '1 character is' : `${gone} characters are`} no longer on the roster, so not on the list.`)
  const seen = new Set<string>()
  const twice = [...players, ...bench].filter((player) => {
    if (!text(player.surname)) return false
    const key = nameKey(fullName(player))
    if (seen.has(key)) return true
    seen.add(key)
    return false
  })
  if (twice.length > 0) warnings.push(`On the roster twice with the same full name: ${listed(twice.map(fullName))}. The addon invites the name once.`)

  const invitee = (player: Player): Invitee => ({ name: text(player.name) ?? '', surname: text(player.surname), class: text(player.className), role: text(player.role) })
  const model: InvitesModel = {
    schema: 1,
    id: input.id,
    at: input.at,
    by: input.by,
    raid: { id: input.raid.id, date: input.raid.date, name: text(input.raid.name), size: input.lineup.size },
    team: team.name,
    players: players.map(invitee),
    bench: bench.length > 0 ? bench.map(invitee) : undefined,
  }
  return { ok: true, model, text: encodeInvites(model), warnings }
}
