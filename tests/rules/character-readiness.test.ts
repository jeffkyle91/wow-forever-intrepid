import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { deleteDoc, getDoc, getDocs, serverTimestamp, setDoc, Timestamp, updateDoc } from 'firebase/firestore'
import { ANY_ROLE, PLAYER_1, PLAYER_2, PLAYER_3, UID, rosterDoc, without } from './support/fixtures.ts'
import { asAdmin, dbFor, expectAllowed, expectDenied, guildCollection, guildDoc, setUpGuildEmulator, stored } from './support/harness.ts'
import { emptyReadinessChecklist, readinessChecks } from '../../src/shared/members/readiness.ts'

setUpGuildEmulator()
const flag = (uid = UID.member, ready = true) => ({
  schemaVersion: 2, checklist: Object.fromEntries(readinessChecks.map(({ key }) => [key, ready])),
  ready: false, reviewStatus: ready ? 'pending' : 'incomplete', updatedBy: uid, updatedAt: serverTimestamp(),
})
async function link(uid = UID.member) {
  await asAdmin(async (db) => {
    await updateDoc(guildDoc(db, `members/${uid}`), { playerId: PLAYER_1 })
    await updateDoc(guildDoc(db, `roster/${PLAYER_1}`), { linkedUid: uid })
    await updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_1 })
  })
}

describe('character readiness authorization', () => {
  for (const who of ANY_ROLE) {
    test(`${who} manages own main and direct alt independently`, async () => {
      const uid = UID[who as keyof typeof UID]
      await link(uid)
      await expectAllowed(setDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`), flag(uid)))
      await expectAllowed(setDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_2}`), flag(uid, false)))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.ready, false)
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.reviewStatus, 'pending')
      assert.equal((await stored(`characterReadiness/${PLAYER_2}`))?.ready, false)
    })
  }
  for (const who of ['member', 'raidLeader'] as const) {
    test(`${who} cannot manage someone else's or unlinked character`, async () => {
      await link()
      await expectDenied(setDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_3}`), flag(UID[who])))
    })
  }
  test('Guild Leader can manage any existing character, but not a missing character', async () => {
    await expectAllowed(setDoc(guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_3}`), flag(UID.guildLeader)))
    await expectDenied(setDoc(guildDoc(dbFor('guildLeader'), 'characterReadiness/missing'), flag(UID.guildLeader)))
  })
  for (const who of ['anonymous', 'stranger', 'otherGuildLeader'] as const) {
    test(`${who} cannot read, list or write`, async () => {
      await expectDenied(getDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`)))
      await expectDenied(getDocs(guildCollection(dbFor(who), 'characterReadiness')))
      await expectDenied(setDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`), flag()))
    })
  }
  test('Removed member cannot read or write even with a stale reciprocal link', async () => {
    await link()
    await asAdmin((db) => updateDoc(guildDoc(db, `members/${UID.member}`), { role: 'Removed' }))
    await expectDenied(getDocs(guildCollection(dbFor('member'), 'characterReadiness')))
    await expectDenied(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag()))
  })
  test('active members can read and list', async () => {
    for (const who of ANY_ROLE) {
      await expectAllowed(getDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`)))
      await expectAllowed(getDocs(guildCollection(dbFor(who), 'characterReadiness')))
    }
  })
  for (const broken of ['no-member-link', 'no-roster-link', 'nested-alt', 'linked-alt', 'main-is-alt']) {
    test(`refuses ownership from ${broken}`, async () => {
      await link()
      await asAdmin(async (db) => {
        if (broken === 'no-member-link') await updateDoc(guildDoc(db, `members/${UID.member}`), { playerId: null })
        if (broken === 'no-roster-link') await updateDoc(guildDoc(db, `roster/${PLAYER_1}`), { linkedUid: null })
        if (broken === 'nested-alt') await updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_3 })
        if (broken === 'linked-alt') await updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { linkedUid: 'another-account' })
        if (broken === 'main-is-alt') await updateDoc(guildDoc(db, `roster/${PLAYER_1}`), { mainId: PLAYER_3 })
      })
      await expectDenied(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_2}`), flag()))
    })
  }
  test('renames and main promotion preserve per-character flags and ownership', async () => {
    await link()
    await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_2}`), flag()))
    await asAdmin(async (db) => {
      await setDoc(guildDoc(db, `roster/${PLAYER_1}`), rosterDoc('Oldmain', { mainId: PLAYER_2 }))
      await setDoc(guildDoc(db, `roster/${PLAYER_2}`), rosterDoc('Newmain', { linkedUid: UID.member }))
      await updateDoc(guildDoc(db, `members/${UID.member}`), { playerId: PLAYER_2 })
    })
    assert.equal((await stored(`characterReadiness/${PLAYER_2}`))?.reviewStatus, 'pending')
    await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag(UID.member, false)))
    await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_2}`), flag()))
  })
})

describe('character readiness shape and lifecycle', () => {
  const invalid = [
    { ...flag(), ready: 'true' },
    { ...flag(), ready: 1 },
    { ...flag(), updatedBy: UID.guildLeader },
    { ...flag(), updatedAt: Timestamp.fromMillis(0) },
    { ...flag(), role: 'Guild Leader' },
    { ...flag(), schemaVersion: 1 },
    { ...flag(), schemaVersion: '1' },
    { ...flag(), checklist: [] },
    { ...flag(), checklist: null },
    { ...flag(), checklist: { ...flag().checklist, extra: true } },
    ...['schemaVersion', 'checklist', 'ready', 'reviewStatus', 'updatedBy', 'updatedAt'].map((key) => without(flag(), key)),
  ]
  invalid.forEach((payload, index) => test(`refuses malformed or forged flag ${index}`, async () => {
    await link()
    await expectDenied(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), payload))
  }))
  test('owner can save incomplete progress after submission but nobody can delete', async () => {
    await link()
    await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag()))
    await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag(UID.member, false)))
    for (const who of ANY_ROLE) await expectDenied(deleteDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`)))
  })
  test('readiness cannot edit roster identity or team assignments', async () => {
    await link()
    await expectDenied(updateDoc(guildDoc(dbFor('member'), `roster/${PLAYER_1}`), { ready: true, name: 'Forged' }))
    await expectDenied(setDoc(guildDoc(dbFor('member'), `teamAssignments/${PLAYER_1}`), { team: 'red' }))
  })
  for (const { key } of readinessChecks) {
    test(`${key} is required, boolean, and required for ready even for a Guild Leader`, async () => {
      await link()
      const ref = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
      await expectDenied(setDoc(ref, { ...flag(), checklist: without(flag().checklist, key) }))
      await expectDenied(setDoc(ref, { ...flag(), checklist: { ...flag().checklist, [key]: 'true' } }))
      const incomplete = { ...flag().checklist, [key]: false }
      await expectDenied(setDoc(ref, { ...flag(), checklist: incomplete }))
      await expectDenied(setDoc(guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`), { ...flag(UID.guildLeader), checklist: incomplete }))
      await expectAllowed(setDoc(ref, { ...flag(), reviewStatus: 'incomplete', checklist: incomplete }))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.ready, false)
      await expectAllowed(setDoc(ref, flag()))
    })
  }
  test('partial progress stays incomplete; full completion requires pending review, not ready true', async () => {
    await link()
    const ref = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
    await expectAllowed(setDoc(ref, { ...flag(), reviewStatus: 'incomplete', checklist: { ...emptyReadinessChecklist(), level60: true, gear: true } }))
    await expectDenied(setDoc(ref, { ...flag(), ready: true }))
    await expectAllowed(setDoc(ref, flag()))
  })

  describe('leader readiness review', () => {
    const review = (uid: string, approved = true, reviewNote = '') => ({
      reviewStatus: approved ? 'approved' : 'rejected', ready: approved,
      reviewedBy: uid, reviewedAt: serverTimestamp(), reviewNote, updatedAt: serverTimestamp(),
    })
    async function submit() {
      await link()
      await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag()))
    }
    test('Guild Leader can approve a submitted checklist without changing its owner or checks', async () => {
      await submit()
      await expectAllowed(updateDoc(guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`), review(UID.guildLeader)))
      const saved = await stored(`characterReadiness/${PLAYER_1}`)
      assert.equal(saved?.ready, true)
      assert.equal(saved?.reviewedBy, UID.guildLeader)
      assert.equal(saved?.updatedBy, UID.member)
    })
    test('Guild Leader must submit before approving even their own or a directly edited checklist', async () => {
      await link(UID.guildLeader)
      const ref = guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`)
      await expectDenied(setDoc(ref, { ...flag(UID.guildLeader), ...review(UID.guildLeader) }))
      await expectAllowed(setDoc(ref, flag(UID.guildLeader)))
      await expectAllowed(updateDoc(ref, review(UID.guildLeader)))
    })
    test('Raid Leader cannot approve or reject readiness, including their own submission', async () => {
      await submit()
      const ref = guildDoc(dbFor('raidLeader'), `characterReadiness/${PLAYER_1}`)
      await expectDenied(updateDoc(ref, review(UID.raidLeader)))
      await expectDenied(updateDoc(ref, review(UID.raidLeader, false, 'Review preparation')))
      await expectDenied(updateDoc(ref, review(UID.guildLeader)))
      await link(UID.raidLeader)
      await expectAllowed(setDoc(ref, flag(UID.raidLeader)))
      await expectDenied(updateDoc(ref, review(UID.raidLeader)))
      await expectDenied(updateDoc(ref, review(UID.raidLeader, false, 'Review preparation')))
    })
    test('a member cannot forge approval, a reviewer, or downgrade back to version 1', async () => {
      await submit()
      const ref = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
      await expectDenied(updateDoc(ref, review(UID.member)))
      await expectDenied(updateDoc(ref, review(UID.guildLeader)))
      await expectDenied(setDoc(ref, { ...without(flag(), 'reviewStatus'), schemaVersion: 1, ready: true }))
    })
    test('review cannot change submitted checks, approve partial progress, or overwrite an approved review', async () => {
      await submit()
      const ref = guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`)
      await expectDenied(updateDoc(ref, { ...review(UID.guildLeader), checklist: { ...flag().checklist, gear: false } }))
      await expectAllowed(updateDoc(ref, review(UID.guildLeader)))
      await expectDenied(updateDoc(ref, review(UID.guildLeader, false, 'Changed decision')))
      await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag(UID.member, false)))
      await expectDenied(updateDoc(ref, review(UID.guildLeader)))
    })
    test('review requires a current timestamp and bounded reason; rejected checklists can be resubmitted', async () => {
      await submit()
      const ref = guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`)
      for (const patch of [{ reviewNote: '' }, { reviewNote: ' ' }, { reviewNote: 'x'.repeat(301) }, { reviewedAt: Timestamp.fromMillis(0) }, { reviewedBy: UID.member }]) {
        await expectDenied(updateDoc(ref, { ...review(UID.guildLeader, false, 'Please review your preparation'), ...patch }))
      }
      await expectAllowed(updateDoc(ref, review(UID.guildLeader, false, 'Please review your preparation')))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.ready, false)
      await expectAllowed(setDoc(guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`), flag()))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.reviewedBy, undefined)
      await expectAllowed(updateDoc(ref, review(UID.guildLeader)))
    })
    test('saving an unchecked step clears approval; completing again needs another review', async () => {
      await submit()
      const leaderRef = guildDoc(dbFor('guildLeader'), `characterReadiness/${PLAYER_1}`)
      await expectAllowed(updateDoc(leaderRef, review(UID.guildLeader)))
      const ownerRef = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
      await expectAllowed(setDoc(ownerRef, { ...flag(), reviewStatus: 'incomplete', checklist: { ...flag().checklist, gear: false } }))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.reviewedAt, undefined)
      await expectAllowed(setDoc(ownerRef, flag()))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.ready, false)
    })
    test('version-1 ready records remain readable; future saves require the approval schema', async () => {
      await link()
      const legacy = { schemaVersion: 1, checklist: flag().checklist, ready: true, updatedBy: UID.member, updatedAt: serverTimestamp() }
      await asAdmin((db) => setDoc(guildDoc(db, `characterReadiness/${PLAYER_1}`), legacy))
      const ref = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
      await expectAllowed(getDoc(ref))
      assert.equal((await getDoc(ref)).data()?.ready, true)
      await expectDenied(setDoc(ref, legacy))
      await expectAllowed(setDoc(ref, flag(UID.member, false)))
      await expectAllowed(setDoc(ref, flag()))
      assert.equal((await stored(`characterReadiness/${PLAYER_1}`))?.reviewStatus, 'pending')
    })
    for (const who of ['anonymous', 'stranger', 'otherGuildLeader'] as const) {
      test(`${who} cannot approve another guild's checklist`, async () => {
        await submit()
        await expectDenied(updateDoc(guildDoc(dbFor(who), `characterReadiness/${PLAYER_1}`), review(UID.guildLeader)))
      })
    }
  })
  test('legacy clients cannot create or overwrite readiness; owners can replace a legacy record with a checklist', async () => {
    await link()
    const legacy = { ready: true, updatedBy: UID.member, updatedAt: serverTimestamp() }
    const ref = guildDoc(dbFor('member'), `characterReadiness/${PLAYER_1}`)
    await expectDenied(setDoc(ref, legacy))
    await asAdmin((db) => setDoc(guildDoc(db, `characterReadiness/${PLAYER_1}`), legacy))
    await expectAllowed(setDoc(ref, flag()))
    await expectDenied(setDoc(ref, legacy))
    await expectDenied(updateDoc(ref, { ready: true, updatedAt: serverTimestamp() }))
  })
})
