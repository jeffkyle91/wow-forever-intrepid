import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import { newExchangeId, readSingleEnvelope, WEB_PRODUCER } from '../../src/shared/lib/exchangeString.ts'
import { signupRoster } from '../../src/shared/raids/signupSpec.ts'
import { buildInvites, encodeInvites, inviteListLabel, inviteNight, type InviteInput, type InvitesModel } from '../../src/features/scheduled-raids/inviteString.ts'

// docs/spec/exchange-v0.md section 15; its fixture is the authority. Every name in it and here is invented.
const fixture = (name: string) => readFileSync(new URL(`../../docs/spec/fixtures/${name}`, import.meta.url), 'utf8')
const small = JSON.parse(fixture('invites-small.model.json')) as InvitesModel

const player = (id: string, name: string, surname?: string, className = 'Warrior', role = 'Tank') => ({ id, name, surname, className, role })
const roster = [
  player('c1', 'Jorren', 'Ashvale'),
  player('c2', 'Mirelle', 'Dunmore', 'Priest', 'Healer'),
  player('c3', 'Zoë', 'Ærinwald', 'Mage', 'Ranged'),
  player('c4', 'Pell', undefined, 'Hunter', 'Ranged'),
  player('c5', 'Bram', 'Tollet', 'Paladin', 'Healer'),
  player('c6', 'Ness', 'Coyle', 'Rogue', 'Melee'),
]
type NightRaid = InviteInput['raids'][number]
const lineup = (size: 10 | 20 | 40, teams: NightRaid['lineups'][number]['teams'], bench: string[] = []) => ({ size, teams, bench })
const night = (): NightRaid => ({
  raid: { id: 'raid-1230', date: '2026-12-30', time: '20:00', name: 'Wednesday Test Night', size: 40, zones: [{ name: 'Test Summit', size: 20 }, { name: 'Hollow Test Barrow', size: 40 }] },
  lineups: [
    lineup(10, [{ key: 'blue', name: 'Blue Team', characterIds: ['c1'] }]),
    lineup(20, [
      { key: 'green', name: 'Green Team', characterIds: ['c2', 'c1', 'c3'] },
      { key: 'pink', name: 'Pink Team', characterIds: ['c6'] },
      { key: 'custom', name: 'Empty Team', characterIds: [] },
    ], ['c5']),
    lineup(40, [{ key: 'brown', name: 'Brown Team', characterIds: ['c1', 'c2', 'c5', 'c6'] }]),
  ],
  roster,
})
const build = (...raids: NightRaid[]) => buildInvites({ id: 'i-test00000001', at: 1798664400, by: WEB_PRODUCER, raids })
const built = (...raids: NightRaid[]) => {
  const result = build(...raids)
  if (!result.ok) throw new Error(result.error)
  return result
}
const only = (teams: NightRaid['lineups'][number]['teams'], bench: string[] = [], who = roster): NightRaid => ({ ...night(), lineups: [lineup(20, teams, bench)], roster: who })
const green = (...characterIds: string[]) => ({ key: 'green', name: 'Green Team', characterIds })
const names = (players: readonly { name: string; surname?: string }[] | undefined) => players?.map((entry) => [entry.name, entry.surname].filter(Boolean).join(' '))

describe('encodeInvites', () => {
  it('writes the fixture byte for byte from its model', () => assert.equal(encodeInvites(small), fixture('invites-small.j.txt')))

  it('writes the fields in canonical order and leaves absent ones out', () => {
    const turned = <T extends object>(value: T) => Object.fromEntries(Object.entries(value).reverse()) as T
    const reversed = turned({ ...small, lists: small.lists.map((list) => turned({ ...list, raid: turned(list.raid), players: list.players.map(turned), bench: list.bench?.map(turned) })) })
    assert.equal(encodeInvites(reversed), fixture('invites-small.j.txt'))
    assert.doesNotMatch(encodeInvites({ ...small, lists: [{ ...small.lists[1], bench: undefined }] }), /bench|null/)
  })

  it('refuses a field the spec does not have', () => {
    assert.throws(() => encodeInvites({ ...small, lists: [{ ...small.lists[0], players: [{ name: 'Tess', uid: 'u1' }] }] } as unknown as InvitesModel), /lists\[0\]\.players\[0\]: unknown fields uid/)
  })
})

describe('buildInvites', () => {
  it('has every team of the night with somebody in it: the 40 before the 20s, only the sizes the raid uses, each with its own bench', () => {
    const { model, text, warnings } = built(night())
    assert.deepEqual(model.lists.map((list) => [list.raid.size, list.team, list.players.length, list.bench?.length ?? 0]), [[40, 'Brown Team', 4, 0], [20, 'Green Team', 3, 1], [20, 'Pink Team', 1, 1]])
    assert.deepEqual(names(model.lists[1].players), ['Jorren Ashvale', 'Mirelle Dunmore', 'Zoë Ærinwald'])
    assert.deepEqual(names(model.lists[1].bench), ['Bram Tollet'])
    assert.deepEqual(warnings, [])
    assert.deepEqual(readSingleEnvelope(text, 'invites').model, JSON.parse(JSON.stringify(model)))
  })

  it('has the other raids of the night too, and names one that has no lineup yet', () => {
    const later: NightRaid = { raid: { id: 'raid-late', date: '2026-12-30', time: '23:00', name: 'Late Test Raid', size: 20 }, lineups: [lineup(20, [green('c6')])], roster }
    const bare: NightRaid = { raid: { id: 'raid-bare', date: '2026-12-30', name: 'Bare Test Raid', size: 10 }, lineups: [], roster }
    const { model, warnings } = built(night(), later, bare)
    assert.deepEqual(model.lists.map((list) => list.raid.id), ['raid-1230', 'raid-1230', 'raid-1230', 'raid-late'])
    assert.deepEqual(model.lists.map((list) => list.raid.name), ['Hollow Test Barrow', 'Test Summit', 'Test Summit', 'Late Test Raid'])
    assert.deepEqual(warnings, ['Nobody is in a lineup yet, so not on the list: Bare Test Raid.'])
  })

  it('names two zones of one size with a plus, a zone once, and cuts what is too long', () => {
    const named = (...zones: string[]) => built({ ...night(), raid: { ...night().raid, zones: [...zones.map((name) => ({ name, size: 40 as const })), { name: 'Test Summit', size: 20 }] } }).model.lists[0].raid.name
    assert.equal(named('Hollow Test Barrow', ' Test Lair ', 'Test Lair'), 'Hollow Test Barrow + Test Lair')
    assert.equal(named('  '), 'Wednesday Test Night')
    const long = named('Æ'.repeat(80), 'B'.repeat(80))!
    assert.equal(long.length, 120)
    assert.match(long, /^Æ{80} \+ B{34}\.\.\.$/)
  })

  it('uses the size of a raid without zones, and nothing in the string identifies an account', () => {
    const { model, text } = built({ ...night(), raid: { ...night().raid, zones: undefined, size: 10 } })
    assert.deepEqual(model.lists.map((list) => [list.team, list.raid.name]), [['Blue Team', 'Wednesday Test Night']])
    assert.doesNotMatch(text, /"c1"|uid|linked/)
  })

  it('has the role each signed up with for that raid, and the main spec for whoever has not answered', () => {
    const spec = { kind: 'off', className: 'Warrior', specialization: 'Arms', role: 'Melee' } as const
    const answered = signupRoster(roster as Parameters<typeof signupRoster>[0], [{ id: 'u1', characterId: 'c1', status: 'accept', spec }, { id: 'u2', characterId: 'c2', status: 'accept' }])
    const other: NightRaid = { ...night(), raid: { ...night().raid, id: 'raid-other' } }
    const { model } = built({ ...night(), roster: answered }, other)
    assert.deepEqual(model.lists[1].players.map((entry) => entry.role), ['Melee', 'Healer', 'Ranged'])
    assert.equal(model.lists[4].players[0].role, 'Tank')
  })

  it('leaves the bench out when nobody is on it', () => assert.equal(built(only([green('c1')])).model.lists[0].bench, undefined))

  it('keeps a character with no surname on the list and says once to invite by hand', () => {
    const { model, warnings } = built(only([green('c6', 'c4'), { key: 'pink', name: 'Pink Team', characterIds: ['c1'] }], ['c4']))
    assert.deepEqual(model.lists[0].players.map((entry) => entry.surname), ['Coyle', undefined])
    assert.deepEqual(warnings, ['No surname on the roster, so invite by hand: Pell.'])
  })

  it('counts a blank surname as none', () => {
    const { warnings } = built(only([green('c1', 'c3')], [], roster.map((entry) => (entry.id === 'c3' ? { ...entry, surname: '  ' } : entry))))
    assert.deepEqual(warnings, ['No surname on the roster, so invite by hand: Zoë.'])
  })

  it('names who is waiting for a lineup decision and leaves them out', () => {
    const { model, warnings } = built(only([{ ...green('c1'), overflowCharacterIds: ['c6'] }]))
    assert.equal(model.lists[0].players.length, 1)
    assert.deepEqual(warnings, ['Waiting for a lineup decision, so not on the list: Ness Coyle.'])
  })

  it('counts each character that left the roster once', () => {
    const { model, warnings } = built({ ...night(), lineups: [lineup(40, [{ key: 'brown', name: 'Brown Team', characterIds: ['c1', 'gone'] }]), lineup(20, [green('c1', 'gone')], ['gone-too'])] })
    assert.deepEqual(model.lists.map((list) => list.players.length), [1, 1])
    assert.deepEqual(warnings, ['2 characters are no longer on the roster, so not on the list.'])
  })

  it('says when two roster entries on one list have the same full name; the same player on two lists is no problem', () => {
    const { warnings } = built(only([green('c1')], ['c7'], [...roster, player('c7', 'jorren', 'ASHVALE')]))
    assert.deepEqual(warnings, ['On the roster twice with the same full name: jorren ASHVALE. The addon invites the name once.'])
  })

  it('makes no string for a night with nobody in a lineup', () => {
    assert.deepEqual(build(only([green()])), { ok: false, error: 'Nobody is in a lineup of this night yet.' })
    assert.equal(build().ok, false)
  })
})

describe('inviteNight', () => {
  const raid = (id: string, date: string, time?: string, status?: string) => ({ id, date, time, status, name: id, size: 20 as const })
  it("is every raid of the date that is not cancelled, by start time; one without a time starts at the usual one", () => {
    const raids = [raid('late', '2026-12-30', '23:00'), raid('usual', '2026-12-30'), raid('off', '2026-12-30', '20:00', 'cancelled'), raid('next', '2026-12-31', '20:00'), raid('early', '2026-12-30', '19:30')]
    assert.deepEqual(inviteNight(raids, '2026-12-30', '21:00').map((entry) => entry.id), ['early', 'usual', 'late'])
  })
})

describe('inviteListLabel', () => {
  it('names the size, the raid and the team, and numbers a later list of the same words', () => {
    const [first, second] = small.lists
    const later = { ...second, raid: { ...second.raid, id: 'raid-late' } }
    assert.equal(inviteListLabel(first, small.lists), '40-player Hollow Test Barrow, Brown Team')
    assert.deepEqual([second, later].map((list) => inviteListLabel(list, [first, second, later])), ['20-player Test Summit, Green Team', '20-player Test Summit, Green Team (2)'])
  })
})

describe('newExchangeId', () => {
  it('is the letter and twelve letters or digits, new each time', () => {
    assert.match(newExchangeId('i'), /^i-[A-Za-z0-9]{12}$/)
    assert.notEqual(newExchangeId('i'), newExchangeId('i'))
  })
})
