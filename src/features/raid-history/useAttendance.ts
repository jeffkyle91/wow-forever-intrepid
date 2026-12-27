// The reads of Raid History's Attendance section (RAID-005), all for Guild and Raid Leaders only (the section is mounted for nobody else). Kept small: one
// listener for the records of the raids on the list (by date, one query), one for the opened raid's record and one for its history, and the opened
// raid's starting snapshot read once when it is recorded for the first time. Nothing here runs for every raid.
import { useCallback, useEffect, useState } from 'react'
import { db, guildId } from '../../firebase'
import { subscribeAttendanceLog, subscribeAttendanceSince, subscribeRaidAttendance } from '../../guildApi'
import type { AttendanceLogEntry, AttendanceRecord } from '../../shared/raids/attendance'
import { readPrefillSnapshot, type PrefillSnapshot } from './attendanceReads'
import { SnapshotDataError } from './history'

export function readErrorMessage(error: unknown, fallback: string) {
  const code = error && typeof error === 'object' && 'code' in error ? error.code : undefined
  if (code === 'permission-denied') return 'You do not have permission to read attendance. Only Guild and Raid Leaders can.'
  if (error instanceof SnapshotDataError) return error.message
  return error instanceof Error && error.message ? error.message : fallback
}

const EMPTY = new Map<string, AttendanceRecord>()

/** The records of raids dated `since` or later, by raid id, for the Recorded and Not recorded marks and the grid; `unreadable` counts those that could not be read. */
export function useAttendanceIndex(since: string | null) {
  const [state, setState] = useState<{ since: string | null; records: Map<string, AttendanceRecord>; unreadable: number; error: string }>({ since: null, records: EMPTY, unreadable: 0, error: '' })
  useEffect(() => {
    if (since === null) return
    return subscribeAttendanceSince(since,
      (records, unreadable) => setState({ since, records, unreadable, error: '' }),
      (error) => setState({ since, records: EMPTY, unreadable: 0, error: readErrorMessage(error, 'Could not check which raids are recorded.') }))
  }, [since])
  const current = state.since === since
  return { records: current ? state.records : EMPTY, unreadable: current ? state.unreadable : 0, loaded: since === null || current, error: current ? state.error : '' }
}

/** The opened raid's record, live: null until it is recorded. */
export function useRaidAttendance(raidId: string) {
  const [state, setState] = useState<{ raidId: string; record: AttendanceRecord | null; error: string }>({ raidId: '', record: null, error: '' })
  const [retry, setRetry] = useState(0)
  useEffect(() => subscribeRaidAttendance(raidId,
    (record) => setState({ raidId, record, error: '' }),
    (error) => setState({ raidId, record: null, error: readErrorMessage(error, "Could not read this raid's attendance.") })), [raidId, retry])
  const current = state.raidId === raidId
  return { record: current ? state.record : null, loaded: current, error: current ? state.error : '', retry: () => { setState({ raidId: '', record: null, error: '' }); setRetry((value) => value + 1) } }
}

/** The opened raid's history, newest first, while `enabled`. */
export function useAttendanceLog(raidId: string, enabled: boolean) {
  const [state, setState] = useState<{ raidId: string; entries: AttendanceLogEntry[]; error: string }>({ raidId: '', entries: [], error: '' })
  useEffect(() => {
    if (!enabled) return
    return subscribeAttendanceLog(raidId,
      (entries) => setState({ raidId, entries, error: '' }),
      (error) => setState({ raidId, entries: [], error: readErrorMessage(error, "Could not read this raid's attendance history.") }))
  }, [raidId, enabled])
  const current = state.raidId === raidId
  return { entries: current ? state.entries : [], loaded: current, error: current ? state.error : '' }
}

export type PrefillState = { status: 'loading' } | { status: 'error'; message: string } | PrefillSnapshot

/** The opened raid's starting snapshot, read once (and again on `reload`), for the first record's suggestion. */
export function usePrefillSnapshot(raidId: string) {
  const [state, setState] = useState<{ key: string; value: PrefillState }>({ key: '', value: { status: 'loading' } })
  const [version, setVersion] = useState(0)
  const key = `${raidId}|${version}`
  useEffect(() => {
    let cancelled = false
    const read = async () => {
      if (!db || !guildId) throw new Error('Guild Firestore is not configured.')
      return readPrefillSnapshot(db, guildId, raidId)
    }
    read().then((value) => { if (!cancelled) setState({ key, value }) })
      .catch((error: unknown) => { if (!cancelled) setState({ key, value: { status: 'error', message: readErrorMessage(error, 'Could not read the starting snapshot.') } }) })
    return () => { cancelled = true }
  }, [key, raidId])
  const reload = useCallback(() => setVersion((value) => value + 1), [])
  return { prefill: state.key === key ? state.value : { status: 'loading' } as PrefillState, version, reload }
}
