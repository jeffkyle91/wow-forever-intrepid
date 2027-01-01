import { Timestamp } from 'firebase-admin/firestore'

const checks = ['level60', 'raidRequirements', 'gear', 'enchants', 'professions', 'talentsAndAbilities', 'rotation', 'consumables', 'raidKnowledge']

function validReview(record, complete) {
  const status = record.reviewStatus
  if (!['incomplete', 'pending', 'approved', 'rejected'].includes(status)
    || complete !== (status !== 'incomplete') || record.ready !== (status === 'approved')) return false
  if (status === 'approved' || status === 'rejected') {
    return typeof record.reviewedBy === 'string' && !!record.reviewedBy
      && record.reviewedAt instanceof Timestamp && record.updatedAt instanceof Timestamp
      && record.reviewedAt.isEqual(record.updatedAt) && typeof record.reviewNote === 'string'
      && record.reviewNote.length <= 300 && record.reviewNote === record.reviewNote.trim()
      && (status !== 'rejected' || !!record.reviewNote)
  }
  return record.reviewedBy === undefined && record.reviewedAt === undefined && record.reviewNote === undefined
}

export function isTeamEligible(record) {
  const checklist = record?.checklist
  return (record?.schemaVersion === 1 || record?.schemaVersion === 2) && typeof record.updatedBy === 'string' && !!record.updatedBy
    && record.updatedAt instanceof Timestamp && typeof record.ready === 'boolean'
    && checklist !== null && typeof checklist === 'object' && !Array.isArray(checklist)
    && Object.keys(checklist).length === checks.length && checks.every((key) => typeof checklist[key] === 'boolean')
    && (record.schemaVersion === 1 ? record.ready === checks.every((key) => checklist[key]) : validReview(record, checks.every((key) => checklist[key])))
    && checklist.level60 === true
}

export function isRaidReady(record) {
  const checklist = record?.checklist
  return (record?.schemaVersion === 1 || record?.schemaVersion === 2) && record.ready === true
    && checklist !== null && typeof checklist === 'object' && !Array.isArray(checklist)
    && Object.keys(checklist).length === checks.length && checks.every((key) => checklist[key] === true)
    && (record.schemaVersion === 1 || isTeamEligible(record))
}
