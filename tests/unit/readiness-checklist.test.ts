import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { test } from 'node:test'
import { Timestamp } from 'firebase/firestore'
import { emptyReadinessChecklist, isReadinessChecklist, isTeamEligible, normalizeReadiness, readinessChecks, readinessLabel, readinessProgress, readinessSubmission } from '../../src/shared/members/readiness.ts'
import { isRaidReady, isTeamEligible as serverTeamEligible } from '../../functions/readiness.js'

const { Timestamp: AdminTimestamp } = createRequire(new URL('../../functions/package.json', import.meta.url))('firebase-admin/firestore')
const stamps = { updatedBy: 'invented-account', updatedAt: Timestamp.fromMillis(10) }
const complete = () => Object.fromEntries(readinessChecks.map(({ key }) => [key, true]))

test('nine checks with three preparation checks and four acknowledgments; every completion combination agrees with backend eligibility', () => {
  assert.equal(readinessChecks.length, 9)
  assert.deepEqual(readinessChecks.filter((entry) => 'preparation' in entry).map(({ key }) => key), ['gear', 'professions', 'talentsAndAbilities'])
  assert.deepEqual(readinessChecks.filter((entry) => 'acknowledgment' in entry).map(({ key }) => key), ['enchants', 'rotation', 'consumables', 'raidKnowledge'])
  for (let mask = 0; mask < 512; mask++) {
    const checklist = { ...emptyReadinessChecklist() }
    readinessChecks.forEach(({ key }, index) => { checklist[key] = !!(mask & (1 << index)) })
    const completed = readinessChecks.filter(({ key }) => checklist[key]).length
    const ready = mask === 511
    assert.equal(isReadinessChecklist(checklist), true)
    assert.deepEqual(readinessProgress(checklist), { completed, total: 9, percent: Math.round(completed / 9 * 100), ready })
    const record = { schemaVersion: 1, checklist, ready, ...stamps }
    assert.equal(normalizeReadiness('main', record)?.ready, ready)
    assert.equal(isRaidReady(record), ready)
    assert.equal(isTeamEligible(normalizeReadiness('main', record) ?? undefined), checklist.level60)
    assert.equal(serverTeamEligible({ ...record, updatedAt: AdminTimestamp.fromMillis(10) }), checklist.level60)
    assert.equal(normalizeReadiness('main', { ...record, ready: !ready }), null)
    assert.equal(isRaidReady({ ...record, ready: !ready }), false)
    assert.equal(serverTeamEligible({ ...record, ready: !ready, updatedAt: AdminTimestamp.fromMillis(10) }), false)
  }
})

test('legacy ready and not-ready flags have zero assumed progress and cannot qualify in backend', () => {
  for (const ready of [true, false]) {
    const legacy = { ready, ...stamps }
    assert.deepEqual(normalizeReadiness('main', legacy), { id: 'main', ready: false, checklist: null, ...stamps })
    assert.equal(isRaidReady(legacy), false)
    assert.equal(serverTeamEligible(legacy), false)
  }
  assert.equal(isRaidReady(undefined), false)
})

test('malformed checklists, schema versions and stamps are rejected instead of becoming valid empty checklists', () => {
  const checklist = complete()
  const valid = { schemaVersion: 1, checklist, ready: true, ...stamps }
  for (const value of [null, [], true, {}, { ...checklist, extra: true }, ...readinessChecks.flatMap(({ key }) => [
    Object.fromEntries(Object.entries(checklist).filter(([field]) => field !== key)),
    { ...checklist, [key]: 'true' },
    { ...checklist, [key]: 1 },
  ])]) {
    assert.equal(isReadinessChecklist(value), false)
    assert.equal(normalizeReadiness('main', { ...valid, checklist: value }), null)
    assert.equal(isRaidReady({ ...valid, checklist: value }), false)
    assert.equal(serverTeamEligible({ ...valid, checklist: value, updatedAt: AdminTimestamp.fromMillis(10) }), false)
  }
  for (const schemaVersion of [undefined, 0, 2, '1']) {
    assert.equal(normalizeReadiness('main', { ...valid, schemaVersion }), null)
    assert.equal(isRaidReady({ ...valid, schemaVersion }), false)
    assert.equal(serverTeamEligible({ ...valid, schemaVersion, updatedAt: AdminTimestamp.fromMillis(10) }), false)
  }
  for (const change of [{ ready: 'true' }, { updatedBy: '' }, { updatedAt: 10 }]) {
    assert.equal(normalizeReadiness('main', { ...valid, ...change }), null)
    assert.equal(serverTeamEligible({ ...valid, updatedAt: AdminTimestamp.fromMillis(10), ...change }), false)
  }
})

test('empty progress is independent and normalization preserves immutable character IDs', () => {
  const main = emptyReadinessChecklist()
  const alt = emptyReadinessChecklist()
  main.level60 = true
  assert.equal(alt.level60, false)
  const record = { schemaVersion: 1, checklist: main, ready: false, ...stamps }
  assert.equal(normalizeReadiness('unchanged-character-id', record)?.id, 'unchanged-character-id')
  assert.equal(readinessProgress(main).percent, 11)
  assert.equal(readinessProgress(alt).percent, 0)
})

test('full submission needs approval while level-60 eligibility survives pending and rejected review', () => {
  for (const ready of [false, true]) {
    const checklist = { ...emptyReadinessChecklist(), ...Object.fromEntries(readinessChecks.map(({ key }) => [key, ready])), level60: true }
    const submitted = { ...readinessSubmission(checklist), ...stamps }
    const normalized = normalizeReadiness('main', submitted)
    assert.equal(normalized?.reviewStatus, ready ? 'pending' : 'incomplete')
    assert.equal(normalized?.ready, false)
    assert.equal(isTeamEligible(normalized ?? undefined), true)
    assert.equal(serverTeamEligible({ ...submitted, updatedAt: AdminTimestamp.fromMillis(10) }), true)
    assert.equal(isRaidReady({ ...submitted, updatedAt: AdminTimestamp.fromMillis(10) }), false)
    assert.equal(readinessLabel(normalized ?? undefined), ready ? 'Pending Leader Review' : 'Not Raid Ready Yet')
  }
  const submission = { ...readinessSubmission({ ...emptyReadinessChecklist(), ...complete() }), ...stamps }
  for (const status of ['approved', 'rejected'] as const) {
    const reviewed = { ...submission, reviewStatus: status, ready: status === 'approved', reviewedBy: 'invented-leader', reviewedAt: stamps.updatedAt, reviewNote: status === 'rejected' ? 'Review your preparation' : '' }
    const normalized = normalizeReadiness('main', reviewed)
    assert.equal(normalized?.ready, status === 'approved')
    assert.equal(isTeamEligible(normalized ?? undefined), true)
    const serverRecord = { ...reviewed, updatedAt: AdminTimestamp.fromMillis(10), reviewedAt: AdminTimestamp.fromMillis(10) }
    assert.equal(serverTeamEligible(serverRecord), true)
    assert.equal(isRaidReady(serverRecord), status === 'approved')
    assert.equal(readinessLabel(normalized ?? undefined), status === 'approved' ? 'Raid Ready' : 'Changes Requested')
  }
})

test('approval metadata cannot qualify invalid readiness and new submissions discard prior approval', () => {
  const checklist = { ...emptyReadinessChecklist(), ...complete() }
  const approved = { ...readinessSubmission(checklist), ...stamps, ready: true, reviewStatus: 'approved', reviewedBy: 'invented-leader', reviewedAt: stamps.updatedAt, reviewNote: '' }
  const invalid = [
    { ready: false }, { reviewStatus: 'pending' }, { reviewStatus: 'incomplete' }, { reviewStatus: 'unknown' },
    { reviewedBy: '' }, { reviewedAt: Timestamp.fromMillis(9) }, { reviewNote: 'x'.repeat(301) },
    { reviewNote: ' untrimmed ' }, { checklist: { ...checklist, gear: false } },
  ]
  for (const patch of invalid) {
    const record = { ...approved, ...patch }
    assert.equal(normalizeReadiness('main', record), null)
    assert.equal(isRaidReady({ ...record, updatedAt: AdminTimestamp.fromMillis(record.updatedAt.toMillis()), reviewedAt: AdminTimestamp.fromMillis(record.reviewedAt.toMillis()) }), false)
  }
  for (const field of ['reviewedBy', 'reviewedAt', 'reviewNote']) {
    const record = Object.fromEntries(Object.entries(approved).filter(([key]) => key !== field))
    assert.equal(normalizeReadiness('main', record), null)
  }
  const incomplete = readinessSubmission({ ...checklist, gear: false })
  assert.equal(incomplete.reviewStatus, 'incomplete')
  assert.equal(incomplete.ready, false)
  assert.equal('reviewedBy' in incomplete, false)
  const resubmitted = readinessSubmission(checklist)
  assert.equal(resubmitted.reviewStatus, 'pending')
  assert.equal(resubmitted.ready, false)
})
