import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import { newExchangeId, readSingleEnvelope, WEB_PRODUCER } from '../../src/shared/lib/exchangeString.ts'
import { signupRoster } from '../../src/shared/raids/signupSpec.ts'
import { buildInvites, encodeInvites, inviteTeams, type InviteInput, type InvitesModel } from '../../src/features/scheduled-raids/inviteString.ts'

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
const base = (): InviteInput => ({
  id: 'i-test00000001', at: 1798664400, by: WEB_PRODUCER,
  raid: { id: 'raid-1230', date: '2026-12-30', name: 'Wednesday Test Night', size: 40 },
  lineup: {
    size: 20,
    teams: [
      { key: 'green', name: 'Green Team', characterIds: ['c2', 'c1', 'c3'] },
      { key: 'pink', name: 'Pink Team', characterIds: ['c6'] },
      { key: 'custom', name: 'Empty Team', characterIds: [] },
    ],
    bench: ['c5'],
  },
  teamKey: 'green', roster,
})
const built = (change: (input: InviteInput) => InviteInput = (input) => input) => {
  const result = buildInvites(change(base()))
  if (!result.ok) throw new Error(result.error)
  return result
}

describe('encodeInvites', () => {
  it('writes the fixture byte for byte from its model', () => assert.equal(encodeInvites(small), fixture('invites-small.j.txt')))

  it('writes the fields in canonical order and leaves absent ones out', () => {
    const reversed = Object.fromEntries(Object.entries(small).reverse()) as InvitesModel
    assert.equal(encodeInvites({ ...reversed, players: small.players.map((entry) => Object.fromEntries(Object.entries(entry).reverse()) as InvitesModel['players'][number]) }), fixture('invites-small.j.txt'))
    assert.doesNotMatch(encodeInvites({ ...small, bench: undefined }), /bench|null/)
  })

  it('refuses a field the spec does not have', () => {
    assert.throws(() => encodeInvites({ ...small, players: [{ name: 'Tess', uid: 'u1' }] } as unknown as InvitesModel), /players\[0\]: unknown fields uid/)
  })
})

describe('buildInvites', () => {
  it("has only the picked team's lineup, by name, and the bench apart", () => {
    const { model, text, warnings } = built()
    assert.deepEqual(model.players.map((entry) => `${entry.name} ${entry.surname}`), ['Jorren Ashvale', 'Mirelle Dunmore', 'Zoë Ærinwald'])
    assert.deepEqual(model.bench?.map((entry) => entry.name), ['Bram'])
    assert.equal(model.team, 'Green Team')
    assert.deepEqual(warnings, [])
    assert.deepEqual(readSingleEnvelope(text, 'invites').model, JSON.parse(JSON.stringify(model)))
  })

  it("sends the lineup's size, not the raid's own, and nothing that identifies an account", () => {
    const { model, text } = built()
    assert.equal(model.raid.size, 20)
    assert.doesNotMatch(text, /"c1"|uid|linked/)
  })

  it('has the role each signed up with for this raid, and the main spec for whoever has not answered', () => {
    const spec = { kind: 'off', className: 'Warrior', specialization: 'Arms', role: 'Melee' } as const
    const answered = signupRoster(roster as Parameters<typeof signupRoster>[0], [{ id: 'u1', characterId: 'c1', status: 'accept', spec }, { id: 'u2', characterId: 'c2', status: 'accept' }])
    const { model } = built((input) => ({ ...input, roster: answered }))
    assert.deepEqual(model.players.map((entry) => entry.role), ['Melee', 'Healer', 'Ranged'])
    assert.equal(built().model.players[0].role, 'Tank')
  })

  it('leaves the bench out when nobody is on it', () => assert.equal(built((input) => ({ ...input, lineup: { ...input.lineup, bench: [] } })).model.bench, undefined))

  it('keeps a character with no surname on the list and says to invite by hand', () => {
    const { model, warnings } = built((input) => ({ ...input, teamKey: 'pink', lineup: { ...input.lineup, teams: [{ key: 'pink', name: 'Pink Team', characterIds: ['c6', 'c4'] }] } }))
    assert.deepEqual(model.players.map((entry) => entry.surname), ['Coyle', undefined])
    assert.deepEqual(warnings, ['No surname on the roster, so invite by hand: Pell.'])
  })

  it('counts a blank surname as none', () => {
    const { warnings } = built((input) => ({ ...input, roster: roster.map((entry) => (entry.id === 'c3' ? { ...entry, surname: '  ' } : entry)) }))
    assert.deepEqual(warnings, ['No surname on the roster, so invite by hand: Zoë.'])
  })

  it('names who is waiting for a lineup decision and leaves them out', () => {
    const { model, warnings } = built((input) => ({ ...input, lineup: { ...input.lineup, teams: [{ key: 'green', name: 'Green Team', characterIds: ['c1'], overflowCharacterIds: ['c6'] }] } }))
    assert.equal(model.players.length, 1)
    assert.deepEqual(warnings, ['Waiting for a lineup decision, so not on the list: Ness Coyle.'])
  })

  it('counts characters that left the roster', () => {
    const { model, warnings } = built((input) => ({ ...input, lineup: { ...input.lineup, teams: [{ key: 'green', name: 'Green Team', characterIds: ['c1', 'gone'] }], bench: ['gone-too'] } }))
    assert.equal(model.players.length, 1)
    assert.deepEqual(warnings, ['2 characters are no longer on the roster, so not on the list.'])
  })

  it('says when two roster entries have the same full name', () => {
    const twin = player('c7', 'jorren', 'ASHVALE')
    const { warnings } = built((input) => ({ ...input, roster: [...roster, twin], lineup: { ...input.lineup, bench: ['c7'] } }))
    assert.deepEqual(warnings, ['On the roster twice with the same full name: jorren ASHVALE. The addon invites the name once.'])
  })

  it('makes no string for an empty or missing team', () => {
    assert.deepEqual(buildInvites({ ...base(), teamKey: 'custom' }), { ok: false, error: 'Nobody is in the lineup of Empty Team.' })
    assert.equal(buildInvites({ ...base(), teamKey: 'nope' }).ok, false)
  })
})

describe('inviteTeams', () => {
  it('offers the teams with someone in the lineup, with their counts', () => {
    assert.deepEqual(inviteTeams(base().lineup, roster), [{ key: 'green', name: 'Green Team', count: 3 }, { key: 'pink', name: 'Pink Team', count: 1 }])
  })
})

describe('newExchangeId', () => {
  it('is the letter and twelve letters or digits, new each time', () => {
    assert.match(newExchangeId('i'), /^i-[A-Za-z0-9]{12}$/)
    assert.notEqual(newExchangeId('i'), newExchangeId('i'))
  })
})
