import { useCallback, useEffect, useRef, useState } from 'react'
import { formatRaidTime, raidTimeOf, type RaidRecord } from '../../guildApi'
import type { AttendanceRecord } from '../../shared/raids/attendance'
import type { TabContext } from '../../shared/tabs/types'
import { AttendanceEditor } from './AttendanceEditor'
import { AttendanceGrid } from './AttendanceGrid'
import { AttendanceRecordView } from './AttendanceRecordView'
import { prefillAttendance, unplacedCount } from './attendancePrefill'
import { ATTENDANCE_PAGE_SIZE, earliestDate, raidDateLabel, recordableRaids, rowsFromRecord } from './attendanceRows'
import { snapshotFailureMessage } from './history'
import { useAttendanceIndex, usePrefillSnapshot, useRaidAttendance } from './useAttendance'
import './RaidAttendance.css'

const MINUTE = 60_000

/**
 * Raid History's Attendance section (RAID-005), for Guild and Raid Leaders only: RaidHistoryTab mounts it only for them, so a Member or a VIEW AS Member
 * preview never runs its reads. It lists the raids that have started and are not cancelled, newest first, each marked Recorded or Not recorded (one
 * listener for the records of the raids shown). Opening one shows its record, with Edit attendance and its history, or the editor prefilled from its
 * starting snapshot. Opening another raid while the editor holds unsaved changes asks first. The Grid view (slice 2) mounts the first time it is opened;
 * both views then stay mounted, so an edit in progress survives a look at it.
 */
export function AttendanceTab({ ctx }: { ctx: TabContext }) {
  const [now, setNow] = useState(Date.now)
  const [shown, setShown] = useState(ATTENDANCE_PAGE_SIZE)
  const [selectedId, setSelectedId] = useState('')
  const [view, setView] = useState<'raid' | 'grid'>('raid')
  const [gridOpened, setGridOpened] = useState(false)
  const [unsaved, setUnsaved] = useState(false)
  // The raid someone picked while another one's editor held unsaved changes: nothing opens until they choose.
  const [asking, setAsking] = useState<RaidRecord | null>(null)
  const detail = useRef<HTMLDivElement>(null)
  const noteUnsaved = useCallback((value: boolean) => {
    setUnsaved(value)
    if (!value) setAsking(null)
  }, [])
  // A raid joins the list when it starts, so the list looks again every minute.
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), MINUTE)
    return () => window.clearInterval(timer)
  }, [])
  const raids = recordableRaids(ctx.data.raids, now)
  const visible = raids.slice(0, shown)
  const index = useAttendanceIndex(earliestDate(visible))
  const selected = raids.find((raid) => raid.id === selectedId) ?? null

  if (ctx.data.dataError) return <p role="alert">Raids could not be loaded: {ctx.data.dataError}. Reload to retry.</p>
  if (!ctx.data.raidPlanningLoaded) return <p role="status">Loading raids...</p>

  // The question's buttons go when it is answered, so the keyboard's place moves to the raid shown.
  const answer = (raidId: string) => {
    setAsking(null)
    setSelectedId(raidId)
    window.setTimeout(() => detail.current?.querySelector('h2')?.focus(), 0)
  }

  const open = (raid: RaidRecord) => {
    if (unsaved && raid.id !== selectedId) {
      setAsking(raid)
      return
    }
    setAsking(null)
    setSelectedId(raid.id)
    // On a phone the record is under the list: bring it into view.
    if (window.matchMedia('(max-width: 760px)').matches) window.setTimeout(() => detail.current?.scrollIntoView({ block: 'start', behavior: 'smooth' }), 0)
  }

  const openFromGrid = (raid: RaidRecord) => {
    setShown((current) => Math.max(current, raids.findIndex((entry) => entry.id === raid.id) + 1))
    setView('raid')
    open(raid)
    // The click came from a page of its own, so the record comes to the top with the keyboard's place on it. (The question about unsaved changes takes both itself.)
    if (!unsaved || raid.id === selectedId) window.setTimeout(() => {
      detail.current?.scrollIntoView({ block: 'start' })
      detail.current?.querySelector('h2')?.focus({ preventScroll: true })
    }, 0)
  }

  return <div className="raid-attendance">
    <div className="segmented-control raid-attendance-views" role="group" aria-label="Attendance view">
      <button type="button" className={view === 'raid' ? 'segment selected' : 'segment'} aria-pressed={view === 'raid'} onClick={() => setView('raid')}>By raid</button>
      <button type="button" className={view === 'grid' ? 'segment selected' : 'segment'} aria-pressed={view === 'grid'} onClick={() => { setView('grid'); setGridOpened(true) }}>Grid</button>
    </div>
    <div className="raid-attendance-view" hidden={view !== 'raid'}>
      <p className="raid-attendance-intro">Record who came to each raid once it has started. Only Guild and Raid Leaders can see attendance, and every save is kept in the raid's history.</p>
      {index.error && <p className="raid-history-inline-error" role="alert">{index.error}</p>}
      {!raids.length
        ? <div className="empty-state raid-history-empty"><strong>No raid has started yet</strong><p>A raid appears here once it starts, unless it is cancelled.</p></div>
        : <div className="raid-attendance-browser">
          <section className="raid-attendance-list" aria-label="Raids that have started, newest first">
            <ul className="raid-attendance-raids">
              {visible.map((raid) => {
                const recorded = index.records.has(raid.id)
                return <li key={raid.id}>
                  <button type="button" className={raid.id === selected?.id ? 'raid-attendance-raid selected' : 'raid-attendance-raid'} aria-pressed={raid.id === selected?.id} onClick={() => open(raid)}>
                    <strong>{raid.name}</strong>
                    <small>{raidDateLabel(raid.date)} · {formatRaidTime(raidTimeOf(raid))}</small>
                    {index.loaded && !index.error && <span className={`raid-attendance-mark ${recorded ? 'raid-attendance-mark-recorded' : 'raid-attendance-mark-open'}`}>{recorded ? 'Recorded' : 'Not recorded'}</span>}
                  </button>
                </li>
              })}
            </ul>
            <div className="raid-history-more">
              <span>Showing {visible.length} of {raids.length} {raids.length === 1 ? 'raid' : 'raids'}</span>
              {visible.length < raids.length && <button type="button" className="button button-secondary" onClick={() => setShown((current) => current + ATTENDANCE_PAGE_SIZE)}>Show more</button>}
            </div>
          </section>
          <div className="raid-attendance-detail" ref={detail}>
            {selected && asking && <div key={asking.id} className="raid-attendance-caution raid-attendance-unsaved" role="alert">
              <strong>{selected.name}, {raidDateLabel(selected.date)}, has unsaved attendance.</strong>
              <span>Opening {asking.name}, {raidDateLabel(asking.date)}, now would lose it.</span>
              <div className="raid-attendance-actions">
                <button type="button" className="button button-secondary" disabled={ctx.feedback.busy} onClick={() => answer(asking.id)}>Discard changes</button>
                <button type="button" className="button button-primary" autoFocus onClick={() => answer(selected.id)}>Keep editing</button>
              </div>
            </div>}
            {selected
              ? <RaidAttendance key={selected.id} raid={selected} ctx={ctx} onUnsaved={noteUnsaved} />
              : <p className="raid-attendance-pick">Pick a raid to record its attendance or see its record.</p>}
          </div>
        </div>}
    </div>
    {gridOpened && <div className="raid-attendance-view" hidden={view !== 'grid'}><AttendanceGrid ctx={ctx} now={now} onOpenRaid={openFromGrid} /></div>}
  </div>
}

type View = { kind: 'record' } | { kind: 'first' } | { kind: 'edit'; base: AttendanceRecord; session: number }

/**
 * One raid. What is shown follows the record until the leader acts and then stays where they put it, so a save by someone else never takes an editor away
 * from under them: the editor sees the newer record and refuses to save over it.
 */
function RaidAttendance({ raid, ctx, onUnsaved }: { raid: RaidRecord; ctx: TabContext; onUnsaved: (unsaved: boolean) => void }) {
  const { record, loaded, error, retry } = useRaidAttendance(raid.id)
  const [view, setView] = useState<View | null>(null)
  const [sessions, setSessions] = useState(0)
  if (loaded && !error && view === null) setView(record ? { kind: 'record' } : { kind: 'first' })
  const showRecord = () => setView({ kind: 'record' })

  const heading = <div className="raid-attendance-heading">
    <h2 tabIndex={-1}>{raid.name}</h2>
    <p>{raidDateLabel(raid.date)} · {formatRaidTime(raidTimeOf(raid))}</p>
  </div>
  let body
  if (error) body = <p className="raid-history-inline-error" role="alert">{error} <button type="button" className="button button-secondary" onClick={retry}>Retry</button></p>
  else if (!loaded || view === null) body = <p role="status">Loading attendance...</p>
  else if (view.kind === 'record') {
    body = record
      ? <AttendanceRecordView raid={raid} record={record} ctx={ctx} onEdit={() => { setSessions((count) => count + 1); setView({ kind: 'edit', base: record, session: sessions + 1 }) }} />
      : <p role="status">Loading the record...</p>
  } else if (view.kind === 'edit') {
    body = <AttendanceEditor key={`edit-${view.session}`} raid={raid} ctx={ctx} base={view.base} current={record} initialRows={rowsFromRecord(view.base)} onSaved={showRecord} onCancel={showRecord} onUnsaved={onUnsaved} />
  } else body = <FirstRecord raid={raid} ctx={ctx} current={record} onSaved={showRecord} onUnsaved={onUnsaved} />
  return <section className="raid-attendance-panel" aria-label={`${raid.name} attendance`}>{heading}{body}</section>
}

/** The first record of a raid: the editor, prefilled from the starting snapshot when it is complete, else empty and saying why. */
function FirstRecord({ raid, ctx, current, onSaved, onUnsaved }: { raid: RaidRecord; ctx: TabContext; current: AttendanceRecord | null; onSaved: () => void; onUnsaved: (unsaved: boolean) => void }) {
  const { prefill, version, reload } = usePrefillSnapshot(raid.id)
  if (prefill.status === 'loading') return <p role="status">Reading the starting snapshot...</p>
  const displayNames = new Map(ctx.data.members.map((member) => [member.id, member.displayName]))
  const rows = prefill.status === 'complete' ? prefillAttendance(prefill, ctx.data.roster, displayNames) : []
  const unplaced = prefill.status === 'complete' ? unplacedCount(rows, prefill.characters) : 0
  const again = <button type="button" className="button button-secondary" onClick={reload}>Read the snapshot again</button>
  const note = prefill.status === 'complete'
    ? <>
      <p className="raid-attendance-note">Prefilled from the starting snapshot: everyone who was placed, benched, signed up or invited. These are suggestions; change anything before saving.</p>
      {unplaced > 0 && <p className="raid-attendance-caution">{unplaced === 1 ? '1 person' : `${unplaced} people`} had no confirmed place in the lineup when the raid started: check whether they came.</p>}
    </>
    : prefill.status === 'capturing'
      ? <p className="raid-attendance-note">The starting snapshot is still being taken, so the list starts empty. Read it again in a few minutes, or add people from the roster. {again}</p>
      : prefill.status === 'failed'
        ? <p className="raid-attendance-note">The starting snapshot failed, so the list starts empty: add people from the roster. {snapshotFailureMessage(prefill.failureCode)}</p>
        : prefill.status === 'none'
          ? <p className="raid-attendance-note">This raid has no starting snapshot yet, so the list starts empty. A raid's snapshot is usually taken a few minutes after it starts, and a failed try is retried later. Read it again in a few minutes, or add people from the roster. {again}</p>
          : <p className="raid-history-inline-error" role="alert">{prefill.message} {again}</p>
  // A new read starts the list over, so the editor is made again for each one.
  return <AttendanceEditor key={`first-${version}`} raid={raid} ctx={ctx} base={null} current={current} initialRows={rows} note={note} onSaved={onSaved} onCancel={current ? onSaved : undefined} onUnsaved={onUnsaved} />
}
