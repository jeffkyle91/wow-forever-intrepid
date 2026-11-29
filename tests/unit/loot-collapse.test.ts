import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { COLLAPSED_MAX, bossCollapseKey, collapseScope, dungeonCollapseKey, readCollapsed, withCollapsed } from '../../src/features/loot/collapse.ts'
import { encounterOptions, groupPriorities } from '../../src/features/loot/groupPriorities.ts'

// Invented dungeons and bosses.
const noFilters = { encounter: '', player: '', slot: '' }

describe('the keys of the collapsed headings', () => {
  it('are the encounter filter values of the same dungeon and boss', () => {
    const priorities = [{ encounter: 'Test Hall · Hall Warden' }, { encounter: 'Test Hall · Cave Queen' }]
    const [group] = groupPriorities(priorities)
    const keys = [dungeonCollapseKey(group.key), ...group.bosses.map((boss) => bossCollapseKey(boss.key))]
    assert.deepEqual(keys, encounterOptions(priorities).map((option) => option.value))
  })
  it('ignore case and extra spaces, like the groups', () => {
    const [a] = groupPriorities([{ encounter: 'Test  Hall · HALL Warden' }])
    const [b] = groupPriorities([{ encounter: 'test hall·hall warden' }])
    assert.equal(bossCollapseKey(a.bosses[0].key), bossCollapseKey(b.bosses[0].key))
  })
})

describe('readCollapsed', () => {
  it('reads the keys saved in the browser', () => assert.deepEqual(readCollapsed('["d:test hall","b:test hall|hall warden"]'), ['d:test hall', 'b:test hall|hall warden']))
  it('reads nothing from a missing, damaged or foreign value', () => {
    for (const text of [null, '', 'not json', '{"d:test hall":true}', '"d:test hall"', '42', 'null']) assert.deepEqual(readCollapsed(text), [], String(text))
  })
  it('keeps only keys of a dungeon or a boss, once each', () => {
    assert.deepEqual(readCollapsed(JSON.stringify(['d:a', 7, null, 'x:a', 'b:a|b', 'd:a', `d:${'a'.repeat(500)}`])), ['d:a', 'b:a|b'])
  })
  it('keeps the newest keys when there are too many', () => {
    const many = Array.from({ length: COLLAPSED_MAX + 20 }, (_, index) => `d:zone ${index}`)
    const read = readCollapsed(JSON.stringify(many))
    assert.equal(read.length, COLLAPSED_MAX)
    assert.equal(read[0], 'd:zone 20')
    assert.equal(read.at(-1), `d:zone ${COLLAPSED_MAX + 19}`)
  })
})

describe('withCollapsed', () => {
  it('closes and opens headings, the newest last', () => {
    const one = withCollapsed([], ['b:a|x'], true)
    assert.deepEqual(one, ['b:a|x'])
    assert.deepEqual(withCollapsed(one, ['d:a', 'b:a|y'], true), ['b:a|x', 'd:a', 'b:a|y'])
    assert.deepEqual(withCollapsed(['b:a|x', 'd:a'], ['b:a|x'], true), ['d:a', 'b:a|x'])
    assert.deepEqual(withCollapsed(['b:a|x', 'd:a', 'b:a|y'], ['b:a|x', 'b:a|y', 'b:a|z'], false), ['d:a'])
  })
  it('lists a key once when it is given twice', () => assert.deepEqual(withCollapsed([], ['d:a', 'd:a'], true), ['d:a']))
  it('drops the oldest keys past the limit', () => {
    const full = Array.from({ length: COLLAPSED_MAX }, (_, index) => `d:zone ${index}`)
    const next = withCollapsed(full, ['d:new'], true)
    assert.equal(next.length, COLLAPSED_MAX)
    assert.equal(next[0], 'd:zone 1')
    assert.equal(next.at(-1), 'd:new')
  })
  it('never changes the list it is given', () => {
    const before = ['d:a']
    withCollapsed(before, ['d:a'], false)
    withCollapsed(before, ['d:b'], true)
    assert.deepEqual(before, ['d:a'])
  })
})

describe('collapseScope', () => {
  it('is empty when the list is neither searched nor filtered', () => assert.equal(collapseScope('', noFilters), ''))
  it('is set by a search, the encounter filter, the player filter or the slot filter', () => {
    const scopes = [collapseScope('cloak', noFilters), collapseScope('', { ...noFilters, encounter: 'd:test hall' }), collapseScope('', { ...noFilters, player: 'p-1' }), collapseScope('', { ...noFilters, slot: 'Back' })]
    for (const scope of scopes) assert.notEqual(scope, '')
    assert.equal(new Set(scopes).size, scopes.length)
  })
  it('ignores the case of the search', () => assert.equal(collapseScope('Cloak', noFilters), collapseScope('cLOAK', noFilters)))
  it('changes when the search changes', () => assert.notEqual(collapseScope('clo', noFilters), collapseScope('cloak', noFilters)))
})
