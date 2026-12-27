import type { AwardRecord } from '../../guildApi.ts'
import { saveLabel, type ImportPlan, type LastChange } from './awardImport.ts'

// Test loot (LOOT-016, docs/design/award-import.md section 12): what the dialog says about the awards of the addon's test sessions. Pure, with no React
// or Firebase, so Node tests it.

/** What the test award itself keeps about its last change; a real award has it in its Log entry. */
type Changed = Pick<AwardRecord, 'id' | 'rev'> & { changeReason?: string }

export const testCount = (n: number) => `${n} test award${n === 1 ? '' : 's'}`
export const deleteTestLabel = (n: number) => `Delete ${testCount(n)}`

/** The Save button of a test import: "Save 3 awards as test loot". */
export const saveTestLabel = (counts: ImportPlan['counts']) => `${saveLabel(counts)} as test loot`

/** Newest raid night first; one night's in the order they were given out (the addon numbers a session's awards). */
export function testLootInOrder<T extends Pick<AwardRecord, 'id' | 'awardedAt'>>(awards: readonly T[]): T[] {
  return [...awards].sort((a, b) => b.awardedAt.localeCompare(a.awardedAt) || a.id.localeCompare(b.id, 'en', { numeric: true }))
}

/** The last change of each test award, as ImportContext.lastChanges wants it. Only an import changes test loot, so there is no day or name to say. */
export function testLastChanges(awards: readonly Changed[]): Map<string, LastChange> {
  return new Map(awards.flatMap((award) => (award.changeReason ? [[award.id, { rev: award.rev ?? 0, day: '', byName: '', reason: award.changeReason }] as const] : [])))
}
