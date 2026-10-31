// What Raid History's Attendance section says about a record's history (RAID-005): one entry per save, who and when, the reason, and per person what
// changed ("Jorren Ashvale: In → Late ½"). Pure, so Node tests the words.
import {
  ATTENDANCE_CATEGORIES,
  attendanceCategoryLabel,
  attendanceCounts,
  peopleChanges,
  personChangeText,
  readAttendanceRow,
  type AttendanceCategory,
  type AttendanceLogEntry,
} from '../../shared/raids/attendance.ts'

/** "In 30 · Late 2 · Bench (guild) 3": the categories that have anyone, in order. */
export function countsText(counts: Readonly<Record<AttendanceCategory, number>>): string {
  return ATTENDANCE_CATEGORIES.filter((category) => counts[category] > 0).map((category) => `${attendanceCategoryLabel[category]} ${counts[category]}`).join(' · ')
}

const plural = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/** The title of an entry: "Recorded by Local Raider" or "Corrected by Local Leader". */
export const entryTitle = (entry: Pick<AttendanceLogEntry, 'action' | 'byName'>) => `${entry.action === 'create' ? 'Recorded' : 'Corrected'} by ${entry.byName || 'a leader'}`

/**
 * The lines under an entry. The first record says how many people it listed and in which categories; a correction lists the raid's name or date when
 * they changed, then each person whose row changed.
 */
export function entryLines(entry: Pick<AttendanceLogEntry, 'action' | 'changed' | 'before' | 'after'>): string[] {
  if (entry.action === 'create') {
    const people = entry.after.people
    const rows = people && typeof people === 'object' ? Object.entries(people as Record<string, unknown>).flatMap(([key, row]) => {
      const read = readAttendanceRow(key, row)
      return read ? [read] : []
    }) : []
    return [rows.length ? `${plural(rows.length, 'person', 'people')}: ${countsText(attendanceCounts(rows))}` : 'Nobody was listed.']
  }
  const lines: string[] = []
  if (entry.changed.includes('raidName')) lines.push(`Raid name: ${String(entry.before.raidName ?? '')} → ${String(entry.after.raidName ?? '')}`)
  if (entry.changed.includes('raidDate')) lines.push(`Raid date: ${String(entry.before.raidDate ?? '')} → ${String(entry.after.raidDate ?? '')}`)
  if (entry.changed.includes('people')) {
    const changes = peopleChanges(entry.before.people, entry.after.people)
    lines.push(...(changes.length ? changes.map(personChangeText) : ['The list was corrected.']))
  }
  return lines
}

/** When an entry was written, in the viewer's own time. */
export function entryTime(entry: Pick<AttendanceLogEntry, 'at'>): string {
  return entry.at ? entry.at.toDate().toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' }) : 'Saving...'
}
