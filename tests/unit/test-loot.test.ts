import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { AwardChanges, AwardRecord, NewImportedAward, TestAwardRecord } from '../../src/guildApi.ts'
import { appChangeText, identifyAddonRows, IMPORT_REASONS, planImport, previewImport, type ImportChoices, type ImportContext } from '../../src/features/loot/awardImport.ts'
import { saveImport, type ImportWriters } from '../../src/features/loot/awardImportSave.ts'
import { lootKind, readAwardsPaste } from '../../src/features/loot/awardsString.ts'
import { envelope } from '../../src/features/loot/nightString.ts'
import { deleteTestLabel, saveTestLabel, testCount, testLastChanges, testLootInOrder } from '../../src/features/loot/testLoot.ts'

// Test loot (LOOT-016, docs/design/award-import.md section 12): a string of the addon's test sessions through Import awards. Invented names only.
const ROSTER = [{ id: 'p-jorren', name: 'Jorren', surname: 'Ashvale' }, { id: 'p-mirelle', name: 'Mirelle', surname: 'Dunmore' }]
const REV = 1798434000

type Raw = Record<string, unknown>
const raw = (n: number, overrides: Raw = {}): Raw => ({
  id: `s-tqqok0-7els-${n}`, rev: REV, session: 's-tqqok0-7els', at: REV, date: '2026-12-26', itemId: 900000 + n, item: `Example Blade ${n}`, toId: 'p-jorren', to: 'Jorren Ashvale',
  decision: 'roll', label: 'Practice Hall', delivery: { state: 'assigned' }, master: 'Bram Tollet', test: true, ...overrides,
})
const stringOf = (...awards: Raw[]) => envelope('awards', JSON.stringify({ schema: 1, id: 'a-test-0001', at: REV, by: 'IntrepidManager/test', awards }))
const read = (text: string) => { const paste = readAwardsPaste(text); assert.ok(paste.ok); return paste.awards }
const context = (tests: TestAwardRecord[], overrides: Partial<ImportContext> = {}): ImportContext =>
  ({ roster: ROSTER, awards: tests, settings: { phaseHistory: [] }, today: '2026-12-27', test: true, lastChanges: testLastChanges(tests), ...overrides })

/** Test loot as the app keeps it: importTestAward and changeTestAward without Firebase, and no way to a real award. */
function shelf() {
  const stored = new Map<string, TestAwardRecord>()

  const change = async (award: AwardRecord, changes: AwardChanges, reason: string) => {
    const next = { ...stored.get(award.id)!, ...changes, changeReason: reason, rev: (award.rev ?? 0) + 1 }
    for (const key of Object.keys(next) as (keyof typeof next)[]) if (next[key] === undefined) delete next[key]
    stored.set(award.id, next)
  }
  const writers: ImportWriters = {
    importAward: async (award: NewImportedAward) => {
      assert.equal(award.test, true, 'only an award that says test gets here')
      assert.ok(!stored.has(award.sourceId))
      stored.set(award.sourceId, { priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', ...award, test: true, id: award.sourceId, rev: 1 })
    },
    correctAward: change,
    removeAward: change,
  }
  const paste = async (text: string, choices: ImportChoices = {}) => {
    const rows = identifyAddonRows(read(text))
    const now = context([...stored.values()])
    const preview = previewImport(rows, now, choices)
    const plan = planImport(rows, now, choices)
    return { preview, plan, results: await saveImport(plan, preview, writers) }
  }
  return { stored, paste }
}

describe('which loot a paste is', () => {
  it('real, test, or both, which the dialog refuses; an award that does not read says nothing', () => {
    assert.equal(lootKind(read(stringOf(raw(1), raw(2)))), 'test')
    assert.equal(lootKind(read(stringOf(raw(1, { test: undefined }), raw(2, { test: false })))), 'real')
    assert.equal(lootKind(read(stringOf(raw(1), raw(2, { test: undefined })))), 'mixed')
    assert.equal(lootKind(read(`${stringOf(raw(1))}\n${stringOf(raw(2, { test: undefined }))}`)), 'mixed', 'two strings pasted together')
    assert.equal(lootKind(read(stringOf(raw(1), raw(2, { item: ' ', test: undefined })))), 'test')
    assert.equal(lootKind(read(stringOf(raw(1, { item: ' ' })))), 'real', 'nothing in it can be saved')
    assert.equal(lootKind([]), 'real')
  })
})

describe('a test session imported', () => {
  it('is saved as test loot, and the same string again saves nothing', async () => {
    const { stored, paste } = shelf()
    const first = await paste(stringOf(raw(1), raw(2, { toId: undefined, to: 'Mirelle Dunmore' })))
    assert.deepEqual(first.results.map((result) => result.kind), ['saved', 'saved'])
    assert.equal(saveTestLabel(first.plan.counts), 'Save 2 awards as test loot')
    assert.deepEqual([...stored.values()].map((award) => [award.id, award.recipient, award.test, award.recordedBy]), [
      ['addon-s-tqqok0-7els-1', 'Jorren', true, 'Bram Tollet'], ['addon-s-tqqok0-7els-2', 'Mirelle', true, 'Bram Tollet'],
    ])
    const again = await paste(stringOf(raw(1), raw(2, { toId: undefined, to: 'Mirelle Dunmore' })))
    assert.deepEqual(again.preview.map((row) => row.category), ['duplicate', 'duplicate'])
    assert.equal(again.plan.counts.writes, 0)
    assert.equal(stored.size, 2)
  })

  it('takes a changed winner and an award taken back from a later copy, as a real import does, and says nothing of a change in the app', async () => {
    const { stored, paste } = shelf()
    await paste(stringOf(raw(1), raw(2)))
    const later = stringOf(raw(1, { rev: REV + 60, toId: 'p-mirelle', to: 'Mirelle Dunmore' }), raw(2, { rev: REV + 60, status: 'removed' }))
    const asked = await paste(later)
    assert.deepEqual(asked.preview.map((row) => [row.category, row.suggested, row.changedInApp]), [['conflict', 'import', false], ['conflict', 'import', false]])
    assert.deepEqual(asked.results.map((result) => result.kind), ['skipped', 'skipped'], 'not answered, so nothing is written')
    const answered = await paste(later, { 1: { conflict: 'import' }, 2: { conflict: 'import' } })
    assert.deepEqual(answered.results.map((result) => result.kind), ['changed', 'changed'])
    assert.deepEqual([...stored.values()].map((award) => [award.recipient, award.status, award.sourceRev, award.rev, award.changeReason]), [
      ['Mirelle', undefined, REV + 60, 2, IMPORT_REASONS.addonChange], ['Jorren', 'removed', REV + 60, 2, IMPORT_REASONS.addonRemoved],
    ])
    const again = await paste(later)
    assert.deepEqual(again.preview.map((row) => [row.category, appChangeText(row)]), [['duplicate', ''], ['duplicate', '']])
  })

  it("keeps the app's version when asked, and the same copy doesn't ask again", async () => {
    const { paste } = shelf()
    await paste(stringOf(raw(1)))
    const later = stringOf(raw(1, { rev: REV + 60, decision: 'council' }))
    assert.deepEqual((await paste(later, { 1: { conflict: 'app' } })).results.map((result) => result.kind), ['kept'])
    assert.deepEqual((await paste(later)).preview.map((row) => row.category), ['duplicate'])
  })
})

describe('the test loot list', () => {
  it('has the newest night first and a night in the order it was given out', () => {
    const at = (id: string, awardedAt: string) => ({ id, awardedAt })
    assert.deepEqual(testLootInOrder([at('addon-s-a-10', '2026-12-26'), at('addon-s-b-1', '2026-12-27'), at('addon-s-a-9', '2026-12-26')]).map((award) => award.id), ['addon-s-b-1', 'addon-s-a-9', 'addon-s-a-10'])
  })
  it('says how many it deletes', () => {
    assert.deepEqual([testCount(1), testCount(12), deleteTestLabel(1), deleteTestLabel(12)], ['1 test award', '12 test awards', 'Delete 1 test award', 'Delete 12 test awards'])
  })
})
