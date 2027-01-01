// Test loot (LOOT-016, docs/design/award-import.md section 12): what Import awards saves from a string of the addon's test sessions. It has a collection of
// its own, for Guild and Raid Leaders, who can delete it. What these tests hold on to: it is checked as an addon award is, it can never become a real
// award or stand in for one, and a real award and its Log entry can still not be deleted by anyone. The writes are built as guildApi's importTestAward,
// changeTestAward and deleteTestAwards build them. All names are invented.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { deleteDoc, deleteField, doc, getDocs, serverTimestamp, setDoc, updateDoc, writeBatch, type DocumentData, type Firestore } from 'firebase/firestore'
import { LABEL, PLAYER_2, PLAYER_3, RAID_STAFF, UID, rosterDoc, without } from './support/fixtures.ts'
import { asAdmin, dbFor, expectAllowed, expectDenied, guildCollection, guildDoc, stored, setUpGuildEmulator } from './support/harness.ts'
import { clean, entry, entryId, manualAwardDoc, type Staff } from './support/audit.ts'
import { describeCreate, importedAwardCreateFields } from '../../src/shared/game/lootAudit.ts'

setUpGuildEmulator()

const ID = 'addon-s-tpt2u0-q4tz-1'
const REV = 1796866530
const WHO: Staff = 'raidLeader'
const CHANGED = 'Changed by an import from the addon'
const REMOVED = 'Removed in the addon'

/** A test award as the importer builds it: an addon award that says `test`. */
const testDoc = (overrides: DocumentData = {}): DocumentData => manualAwardDoc({
  item: 'Example Band', sourceKind: 'addon', sourceId: ID, sourceRev: REV, sourcePriority: 'pr-blade', itemId: 900011, recordedBy: 'Mirelle Dunmore', test: true, ...overrides,
})

const save = (db: Firestore, who: Staff, fields: DocumentData = testDoc(), id = ID, stamps: DocumentData = {}) =>
  setDoc(guildDoc(db, `testAwards/${id}`), clean({ ...fields, rev: 1, createdBy: UID[who], createdAt: serverTimestamp(), ...stamps }))

/** An import's change of the stored test award, as changeTestAward sends it. */
async function change(db: Firestore, who: Staff, changes: DocumentData, stamps: DocumentData = {}) {
  const current = (await stored(`testAwards/${ID}`))!
  return updateDoc(guildDoc(db, `testAwards/${ID}`), { ...changes, changeReason: CHANGED, rev: current.rev + 1, updatedBy: UID[who], updatedAt: serverTimestamp(), ...stamps })
}

/** Saved by an admin, so a test starts from a stored test award. */
const seed = (overrides: DocumentData = {}) => asAdmin((db) => setDoc(guildDoc(db, `testAwards/${ID}`), { ...testDoc(overrides), rev: 1, createdBy: UID[WHO], createdAt: new Date() }))

for (const who of RAID_STAFF as readonly Staff[]) {
  describe(`a ${LABEL[who]} and test loot`, () => {
    test('saves it, changes it from a later copy, takes it back and deletes it, with no Log entry', async () => {
      const db = dbFor(who)
      await expectAllowed(save(db, who))
      assert.equal((await stored(`testAwards/${ID}`))?.test, true)
      await expectAllowed(change(db, who, { recipient: rosterDoc(3).name, recipientId: PLAYER_3, sourceRev: REV + 5 }))
      await expectAllowed(change(db, who, { status: 'removed', removedReason: REMOVED, sourceRev: REV + 9 }, { changeReason: REMOVED }))
      await expectAllowed(change(db, who, { status: 'active', removedReason: deleteField() }))
      await expectAllowed(deleteDoc(guildDoc(db, `testAwards/${ID}`)))
      assert.equal(await stored(`testAwards/${ID}`), undefined)
      assert.equal(await stored(`awards/${ID}`), undefined, 'it was never an award')
      assert.equal(await stored(`auditLog/${entryId('award', ID, 1)}`), undefined, 'and the Log says nothing')
    })

    test('deletes it all, ten to a batch as the app sends them', async () => {
      const ids = Array.from({ length: 25 }, (_, i) => `addon-s-tpt2u0-q4tz-${i + 1}`)
      await asAdmin(async (db) => { for (const id of ids) await setDoc(guildDoc(db, `testAwards/${id}`), { ...testDoc({ sourceId: id }), rev: 1, createdBy: UID[WHO], createdAt: new Date() }) })
      const db = dbFor(who)
      for (let start = 0; start < ids.length; start += 10) {
        const batch = writeBatch(db)
        for (const id of ids.slice(start, start + 10)) batch.delete(guildDoc(db, `testAwards/${id}`))
        await expectAllowed(batch.commit())
      }
      assert.equal((await getDocs(guildCollection(db, 'testAwards'))).size, 0)
    })
  })
}

describe('test loot is never an award', () => {
  const asAward = (db: Firestore, fields: DocumentData) => {
    const batch = writeBatch(db)
    batch.set(guildDoc(db, `awards/${ID}`), clean({ ...fields, rev: 1, createdBy: UID[WHO], createdAt: serverTimestamp() }))
    batch.set(guildDoc(db, `auditLog/${entryId('award', ID, 1)}`), clean(entry(WHO, 'award', ID, 1, { action: 'create', item: fields.item, ...describeCreate(fields, importedAwardCreateFields) })))
    return batch.commit()
  }

  test('awards refuses an award that says test, and takes the same one without it', async () => {
    await expectDenied(asAward(dbFor(WHO), testDoc()), 'an award with test: true')
    await expectDenied(asAward(dbFor(WHO), testDoc({ test: false })), 'an award with test: false')
    await expectAllowed(asAward(dbFor(WHO), without(testDoc(), 'test')))
  })

  test('testAwards refuses an award that does not say test: true', async () => {
    for (const fields of [without(testDoc(), 'test'), testDoc({ test: false }), testDoc({ test: 'true' })]) await expectDenied(save(dbFor(WHO), WHO, fields))
  })

  test('a real award, imported or not, and its Log entry still cannot be deleted, by any role', async () => {
    await expectAllowed(asAward(dbFor(WHO), without(testDoc(), 'test')))
    for (const who of [...RAID_STAFF, 'member'] as const) {
      await expectDenied(deleteDoc(guildDoc(dbFor(who), `awards/${ID}`)), `${LABEL[who]} deletes the award`)
      await expectDenied(deleteDoc(guildDoc(dbFor(who), 'awards/award-1')), `${LABEL[who]} deletes another award`)
      await expectDenied(deleteDoc(guildDoc(dbFor(who), `auditLog/${entryId('award', ID, 1)}`)), `${LABEL[who]} deletes its entry`)
    }
  })

  test('a batch that deletes test loot and an award together is refused whole', async () => {
    await seed()
    const db = dbFor(WHO)
    const batch = writeBatch(db)
    batch.delete(guildDoc(db, `testAwards/${ID}`))
    batch.delete(guildDoc(db, 'awards/award-1'))
    await expectDenied(batch.commit())
    assert.ok(await stored(`testAwards/${ID}`), 'the test award is still there')
  })

  test('an award cannot be marked as a test afterwards, nor a test award lose the mark', async () => {
    await expectAllowed(asAward(dbFor(WHO), without(testDoc(), 'test')))
    await expectDenied(updateDoc(guildDoc(dbFor(WHO), `awards/${ID}`), { test: true }))
    await seed()
    for (const value of [false, deleteField()]) await expectDenied(change(dbFor(WHO), WHO, { test: value }))
  })
})

describe('a test import is refused what a real one is', () => {
  const refused: [string, DocumentData][] = [
    ['a spreadsheet row', { sourceKind: 'sheet', sourceId: 'sheet-0123456789abcdef0123-1' }],
    ['no addon revision', { sourceRev: undefined }],
    ['a recipient who is not on the roster', { recipientId: 'nobody-here' }],
    ["another character's name", { recipient: 'Someone Else' }],
    ['no item', { item: '' }],
    ['an item of 121 characters', { item: 'x'.repeat(121) }],
    ['a place of 121 characters', { encounter: 'x'.repeat(121) }],
    ['a note of 501 characters', { awardNote: 'x'.repeat(501) }],
    ['a date that is no date', { awardedAt: '12/09/2026' }],
    ['another way of deciding', { decision: 'coin' }],
    ['a phase that has not started', { phaseNo: 7 }],
    ['a blank Recorded by', { recordedBy: '' }],
    ['a field no test award has', { priorityId: 'priority-1' }],
    ['a removed one', { status: 'removed', removedReason: REMOVED }],
  ]
  for (const [what, overrides] of refused) {
    test(what, async () => {
      const fields = testDoc(overrides)
      await expectDenied(save(dbFor(WHO), WHO, fields, String(fields.sourceId)))
    })
  }

  test('an id that is not its source id, and stamps that are not true', async () => {
    const db = dbFor(WHO)
    await expectDenied(save(db, WHO, testDoc(), 'addon-another'))
    await expectDenied(save(db, WHO, testDoc(), ID, { createdBy: UID.guildLeader }))
    await expectDenied(save(db, WHO, testDoc(), ID, { createdAt: new Date('2026-12-01T00:00:00Z') }))
    await expectDenied(save(db, WHO, testDoc(), ID, { rev: 2 }))
  })

  test('saving the same one twice never writes over it', async () => {
    await expectAllowed(save(dbFor(WHO), WHO))
    await expectDenied(save(dbFor('guildLeader'), 'guildLeader', testDoc({ awardNote: 'another copy' })))
    assert.equal((await stored(`testAwards/${ID}`))?.awardNote, testDoc().awardNote)
  })
})

describe('a later copy changes only what an award edit may', () => {
  test('never the item, the place, the phase, where it came from or who saved it', async () => {
    await seed()
    for (const changes of [{ item: 'Other Band' }, { encounter: 'Elsewhere' }, { phaseNo: 1 }, { itemId: 5 }, { sourceId: 'addon-other' }, { sourcePriority: 'pr-other' }, { recordedBy: 'Bram Tollet' }, { createdBy: UID.guildLeader }]) {
      await expectDenied(change(dbFor(WHO), WHO, changes), JSON.stringify(changes))
    }
  })

  test('at the next revision, never from an older copy, with a reason, and signed', async () => {
    await seed()
    const db = dbFor(WHO)
    const next = { decision: 'council', sourceRev: REV + 1 }
    await expectDenied(change(db, WHO, { ...next, sourceRev: REV - 1 }))
    await expectDenied(change(db, WHO, next, { rev: 3 }))
    await expectDenied(change(db, WHO, next, { changeReason: deleteField() }))
    await expectDenied(change(db, WHO, next, { updatedBy: UID.guildLeader }))
    await expectDenied(change(db, WHO, { status: 'removed' }))
    await expectDenied(change(db, WHO, { recipient: 'Someone Else' }))
    await expectAllowed(change(db, WHO, next))
  })

  test('a character deleted since does not stop a change of something else, and is not kept from being deleted by it', async () => {
    await seed()
    await asAdmin((db) => deleteDoc(doc(db, guildDoc(db, `roster/${PLAYER_2}`).path)))
    await expectAllowed(change(dbFor(WHO), WHO, { decision: 'council', sourceRev: REV + 1 }))
    await expectAllowed(deleteDoc(guildDoc(dbFor(WHO), `testAwards/${ID}`)))
  })
})
