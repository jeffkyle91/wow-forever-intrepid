// The first suggestion for a raid's attendance (RAID-005), read from its starting snapshot (RAID-001): the accounts give who was invited, their sign-up
// and its bench kind; the characters give their placements, their main, their account, and their role, class and spec. Pure, so Node tests it. Everything
// it fills in is a suggestion the leader can change before saving, and a sign-up or a snapshot alone never counts as attendance until a leader saves it.
import type { PlayerRecord } from '../../shared/game/players.ts'
import { personKey } from '../../shared/raids/attendance.ts'
import { characterLabel, personName, roleOrNull, type EditorRow } from './attendanceRows.ts'
import type { SnapshotAccount, SnapshotCharacter } from './history.ts'

export type PrefillCharacter = Pick<SnapshotCharacter, 'id' | 'name' | 'surname' | 'className' | 'specialization' | 'role' | 'accountUid' | 'mainId' | 'placements'>
export type PrefillAccount = Pick<SnapshotAccount, 'uid' | 'displayName' | 'invited' | 'invitationMainId' | 'signup'>
type RosterCharacter = Pick<PlayerRecord, 'id' | 'name' | 'surname' | 'className' | 'specialization' | 'role' | 'linkedUid' | 'mainId'>

type Person = { placed: string[]; benched: string[]; account: PrefillAccount | null }

/**
 * The rows a complete starting snapshot suggests, one per person (an account, or an unlinked main with its alts), by name. In order:
 * - placed in a team of any lineup: In, or Late with no step yet when they signed up Late (the leader picks how late before saving);
 * - otherwise on a lineup's bench: Bench (guild), not ticked ready;
 * - otherwise not invited: not listed when signed up Absent (dates marked unavailable write that by themselves), else Not counted. A raid someone was not
 *   invited to is never a missed raid, as in Participation;
 * - otherwise signed up Bench (the voluntary bench): Bench (self), not ticked ready;
 * - otherwise signed up Absent (unavailable dates are Absent sign-ups by the start): Absent, scheduled;
 * - otherwise signed up to come (Accept, Tentative or Late) but not placed: Bench (guild), not ticked ready;
 * - otherwise no response to the invitation: Absent, last-minute.
 * Anyone else is not listed. The character a row names is the one placed (the signed-up one when it is), else the one on the bench, else the sign-up's,
 * else the invited main. `displayNames` are account names the viewer can read (a Guild Leader's members list); a snapshot's own copy comes first.
 */
export function prefillAttendance(
  snapshot: { characters: readonly PrefillCharacter[]; accounts: readonly PrefillAccount[] },
  roster: readonly RosterCharacter[],
  displayNames: ReadonlyMap<string, string> = new Map(),
): EditorRow[] {
  const characters = new Map(snapshot.characters.map((character) => [character.id, character]))
  const rosterById = new Map(roster.map((character) => [character.id, character]))
  // The account a character belongs to is the one that was invited with it or signed up with it, as the snapshot recorded; else its own link, else its main's.
  const accountOf = new Map<string, string>()
  for (const account of snapshot.accounts) {
    if (account.invitationMainId) accountOf.set(account.invitationMainId, account.uid)
    if (account.signup) accountOf.set(account.signup.characterId, account.uid)
  }
  const mainIdOf = (id: string) => characters.get(id)?.mainId ?? rosterById.get(id)?.mainId ?? null
  const linkOf = (id: string) => characters.get(id)?.accountUid ?? rosterById.get(id)?.linkedUid ?? null
  const keyOf = (id: string) => {
    const account = accountOf.get(id)
    if (account) return `uid:${account}`
    const mainId = mainIdOf(id)
    return personKey(linkOf(id) ?? (mainId ? linkOf(mainId) : null), id, mainId)
  }

  const people = new Map<string, Person>()
  const personOf = (key: string) => {
    let person = people.get(key)
    if (!person) people.set(key, person = { placed: [], benched: [], account: null })
    return person
  }
  for (const character of snapshot.characters) {
    for (const placement of character.placements) {
      const person = personOf(keyOf(character.id))
      const list = placement.bench ? person.benched : person.placed
      if (!list.includes(character.id)) list.push(character.id)
    }
  }
  for (const account of snapshot.accounts) personOf(`uid:${account.uid}`).account = account

  const rows: EditorRow[] = []
  for (const [key, person] of people) {
    const signup = person.account?.signup ?? null
    const prefer = (ids: string[]) => signup && ids.includes(signup.characterId) ? signup.characterId : ids[0]
    let category: EditorRow['category']
    let characterId: string | null
    if (person.placed.length) {
      category = signup?.status === 'late' ? 'late' : 'in'
      characterId = prefer(person.placed)
    } else if (person.benched.length) {
      category = 'bench-guild'
      characterId = prefer(person.benched)
    } else if (!person.account?.invited) {
      if (!signup || signup.status === 'absent') continue
      category = 'not-counted'
      characterId = signup.characterId
    } else if (signup?.status === 'bench') {
      category = 'bench-self'
      characterId = signup.characterId
    } else if (signup?.status === 'absent') {
      category = 'absent-scheduled'
      characterId = signup.characterId
    } else if (signup) {
      category = 'bench-guild'
      characterId = signup.characterId
    } else {
      category = 'absent-last-minute'
      characterId = person.account.invitationMainId
    }
    if (!characterId) continue
    const character = characters.get(characterId) ?? rosterById.get(characterId)
    if (!character) continue
    const characterName = characterLabel(character)
    // The main's name, for a person with no display name: the invited main, else the main of the character played, else the character itself.
    const mainId = person.account?.invitationMainId ?? mainIdOf(characterId) ?? characterId
    const main = characters.get(mainId) ?? rosterById.get(mainId)
    const names = person.account?.displayName ? new Map([[person.account.uid, person.account.displayName]]) : displayNames
    rows.push({
      key,
      name: personName(key, names, main ? characterLabel(main) : null, characterName),
      category,
      lateStep: null,
      ready: false,
      characterId,
      characterName,
      className: character.className || null,
      specialization: character.specialization || null,
      role: roleOrNull(character.role),
      savedLate: null,
    })
  }
  return rows.sort((left, right) => left.name.localeCompare(right.name) || left.key.localeCompare(right.key))
}

/**
 * How many suggested rows are Bench (guild) or Absent, last-minute only because the person had no place in any lineup when the raid started. The snapshot
 * does not keep who was still waiting for a leader's Confirm (RAID-023, UX-014), so such a row can be someone nobody benched.
 */
export function unplacedCount(rows: readonly Pick<EditorRow, 'category' | 'characterId'>[], characters: readonly Pick<PrefillCharacter, 'id' | 'placements'>[]): number {
  const inLineup = new Set(characters.filter((character) => character.placements.length).map((character) => character.id))
  return rows.filter((row) => (row.category === 'bench-guild' || row.category === 'absent-last-minute') && !inLineup.has(row.characterId)).length
}
