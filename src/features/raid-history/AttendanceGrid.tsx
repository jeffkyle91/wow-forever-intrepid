import { Fragment, useLayoutEffect, useRef, useState, type FocusEvent } from 'react'
import { ArrowDown, ArrowUp, ArrowUpDown, ChevronDown, ChevronRight } from 'lucide-react'
import type { RaidRecord } from '../../guildApi'
import { classColorKey } from '../../shared/game/classes'
import { currentPhaseNo, easternDateOf, hasPhaseStarts, phaseName, phaseStartOf } from '../../shared/game/phases'
import { attendanceCellText, attendancePercentText, creditSumText, totalsPercent, type AttendanceRow, type AttendanceTotals } from '../../shared/raids/attendance'
import type { TabContext } from '../../shared/tabs/types'
import { attendanceGrid, gridCellText, gridSince, shortDate, sortPeople, type GridColumn, type GridPeriod, type GridPerson, type GridSort } from './attendanceGridData'
import { raidDateLabel } from './attendanceRows'
import { phaseChoices } from './raidList'
import { useAttendanceIndex } from './useAttendance'
import './AttendanceGrid.css'

const RECENT_LABEL = 'Last 3 months'

/**
 * The grid of Raid History's Attendance section (RAID-005, slice 2), leaders only like the rest of it: everyone's recorded attendance over a loot phase or
 * the last three months, one column per raid, with both figures. One listener reads the records from the earliest raid it needs. A raid's heading opens its
 * record; a raider's name opens the raids behind their figures.
 */
export function AttendanceGrid({ ctx, now, onOpenRaid }: { ctx: TabContext; now: number; onOpenRaid: (raid: RaidRecord) => void }) {
  const { settings, raids, roster, members } = ctx.data
  const [picked, setPicked] = useState<GridPeriod | null>(null)
  const [sort, setSort] = useState<GridSort>({ key: 'name', direction: 'asc' })
  const [openKey, setOpenKey] = useState<string | null>(null)
  const scroller = useRef<HTMLDivElement>(null)

  const dated = hasPhaseStarts(settings)
  const phases = dated ? phaseChoices(settings) : []
  const current = currentPhaseNo(settings)
  const usual: GridPeriod = phaseStartOf(settings, current) ? current : 'recent'
  const period: GridPeriod = picked !== null && (picked === 'recent' || phases.some((option) => option.no === picked)) ? picked : usual
  const today = easternDateOf(now)
  const index = useAttendanceIndex(gridSince(raids, settings, period, now, today))
  const grid = attendanceGrid({ raids, records: index.records, roster, displayNames: new Map(members.map((member) => [member.id, member.displayName])), settings, period, now, today })

  // The newest raids are at the right end: start there, as when a period is picked.
  const ready = index.loaded && grid.columns.length > 0
  useLayoutEffect(() => {
    if (ready && scroller.current) scroller.current.scrollLeft = scroller.current.scrollWidth
  }, [ready, period])

  const periodLabel = period === 'recent' ? RECENT_LABEL : phaseName(settings, period)
  const figures: { key: 'period' | 'recent'; label: string }[] = [...(period === 'recent' ? [] : [{ key: 'period' as const, label: periodLabel }]), { key: 'recent', label: RECENT_LABEL }]
  // "Last 3 months" alone has no phase figure to sort by.
  const sorted: GridSort = sort.key === 'period' && period === 'recent' ? { ...sort, key: 'recent' } : sort
  const sortBy = (key: GridSort['key']) => setSort({ key, direction: sorted.key === key && sorted.direction === 'asc' ? 'desc' : 'asc' })
  const heading = (key: GridSort['key'], label: string, className: string) => {
    const active = sorted.key === key
    const Icon = !active ? ArrowUpDown : sorted.direction === 'asc' ? ArrowUp : ArrowDown
    return <th key={key} scope="col" className={className} aria-sort={active ? (sorted.direction === 'asc' ? 'ascending' : 'descending') : undefined}>
      <button type="button" className="attendance-grid-sort" onClick={() => sortBy(key)}>{label} <Icon size={12} aria-hidden="true" /></button>
    </th>
  }
  // Why the raids are there and no raider is: nothing recorded, or nothing recorded that counts.
  const nobody = grid.columns.some((column) => column.recorded)
    ? `Nobody has a raid that counts in ${period === 'recent' ? 'the last 3 months' : `${periodLabel} or the last 3 months`}.`
    : 'None of these raids is recorded yet. Pick a raid to record its attendance.'
  const noRaids = period === 'recent'
    ? 'No raid has started in the last 3 months.'
    : phases.some((option) => option.no === period && !option.dated) ? `${periodLabel} has no start date, so no raid is placed in it.` : `No raid has started in ${periodLabel} yet.`

  return <div className="attendance-grid">
    <div className="raid-history-filters">
      <label className="raid-history-phase">Show
        <select value={String(period)} onChange={(event) => { setPicked(event.target.value === 'recent' ? 'recent' : Number(event.target.value)); setOpenKey(null) }}>
          {phases.map((option) => <option key={option.no} value={option.no}>{option.name}{option.dated ? '' : ' (no start date)'}</option>)}
          <option value="recent">{RECENT_LABEL}</option>
        </select>
      </label>
      {!dated && <p className="raid-history-phase-why">No loot phase has a start date yet. A Guild Leader can set the dates in Settings, under Loot phases.</p>}
    </div>
    {index.error
      ? <p className="raid-history-inline-error" role="alert">{index.error}</p>
      : !index.loaded
        ? <p role="status">Loading attendance...</p>
        : <>
          {index.unreadable + grid.unreadable > 0 && <p className="raid-attendance-warning">Some stored attendance could not be read, so it is missing from these figures.</p>}
          {!grid.columns.length
            ? <div className="empty-state raid-history-empty"><strong>No raids to show</strong><p>{noRaids}</p></div>
            : <div className="table-scroll attendance-grid-scroll" ref={scroller} role="region" aria-label={`Attendance, ${periodLabel}`} tabIndex={0}>
              <table className={`attendance-grid-table attendance-grid-figures-${figures.length}`}>
                <thead>
                  <tr>
                    <td className="attendance-grid-name" />
                    {figures.map(({ key }, at) => <td key={key} className={`attendance-grid-figure attendance-grid-figure-${at}`} />)}
                    {grid.weeks.map(({ week, columns }) => <th key={week} scope="colgroup" colSpan={columns} className="attendance-grid-week">Week of {shortDate(week)}</th>)}
                  </tr>
                  <tr>
                    {heading('name', 'Raider', 'attendance-grid-name')}
                    {figures.map(({ key, label }, at) => heading(key, label, `attendance-grid-figure attendance-grid-figure-${at}`))}
                    {grid.columns.map((column) => <RaidHeading key={column.raid.id} column={column} onOpen={onOpenRaid} />)}
                  </tr>
                  <tr className="attendance-grid-played">
                    <th scope="row" className="attendance-grid-name">Played</th>
                    {figures.map(({ key }, at) => <td key={key} className={`attendance-grid-figure attendance-grid-figure-${at}`} />)}
                    {grid.columns.map(({ raid, played }) => <td key={raid.id}>{played === null ? 'Not recorded' : <strong>{played}</strong>}</td>)}
                  </tr>
                </thead>
                {grid.sections.map((section) => <tbody key={section.label}>
                  <tr className="attendance-grid-role">
                    <th scope="rowgroup" className="attendance-grid-name">{section.label} ({section.people.length})</th>
                    {figures.map(({ key }, at) => <td key={key} className={`attendance-grid-figure attendance-grid-figure-${at}`} />)}
                    {grid.columns.map(({ raid }, at) => <td key={raid.id}>{section.played[at] ?? ''}</td>)}
                  </tr>
                  {sortPeople(section.people, sorted).map((person) => {
                    const open = openKey === person.key
                    return <Fragment key={person.key}>
                      <tr className={person.className ? `class-color-${classColorKey(person.className)}` : undefined}>
                        <th scope="row" className="attendance-grid-name attendance-grid-person">
                          <button type="button" aria-expanded={open} onClick={() => setOpenKey(open ? null : person.key)}>
                            <span><strong>{person.name}</strong><small>{personDetail(person)}</small></span>
                            {open ? <ChevronDown size={14} aria-hidden="true" /> : <ChevronRight size={14} aria-hidden="true" />}
                          </button>
                        </th>
                        {figures.map(({ key }, at) => <Figure key={key} totals={person[key]} className={`attendance-grid-figure attendance-grid-figure-${at}`} />)}
                        {person.cells.map((row, at) => <Cell key={grid.columns[at].raid.id} row={row} />)}
                      </tr>
                      {open && <tr className="attendance-grid-detail">
                        <td colSpan={1 + figures.length + grid.columns.length}><PersonRaids person={person} periodLabel={period === 'recent' ? null : periodLabel} onOpen={onOpenRaid} /></td>
                      </tr>}
                    </Fragment>
                  })}
                </tbody>)}
              </table>
            </div>}
          {!grid.sections.length && grid.columns.length > 0 && <p className="raid-attendance-note">{nobody}</p>}
        </>}
  </div>
}

const personDetail = (person: GridPerson<RaidRecord>) =>
  [person.mainName, [person.className, person.specialization].filter(Boolean).join(', '), person.onRoster ? '' : 'not on the roster'].filter(Boolean).join(' · ')

/**
 * A heading the keyboard moves to can sit under the columns that stay put, where the browser counts it as in view: this scrolls it clear of them (its scroll
 * margin is their width). Not for a mouse click, which would move the heading away from the pointer.
 */
function scrollClear({ currentTarget }: FocusEvent<HTMLElement>) {
  if (currentTarget.matches(':focus-visible')) currentTarget.scrollIntoView({ block: 'nearest', inline: 'nearest' })
}

function RaidHeading({ column, onOpen }: { column: GridColumn<RaidRecord>; onOpen: (raid: RaidRecord) => void }) {
  const { raid } = column
  return <th scope="col" className="attendance-grid-raid">
    <button type="button" title={`${raid.name}, ${raidDateLabel(raid.date)}`} onFocus={scrollClear} onClick={() => onOpen(raid)}><strong>{shortDate(raid.date, true)}</strong><small>{raid.name}</small></button>
  </th>
}

function Figure({ totals, className }: { totals: AttendanceTotals; className: string }) {
  return <td className={className}>
    <strong>{attendancePercentText(totalsPercent(totals))}</strong>
    {totals.counted > 0 && <small>{creditSumText(totals.credits)} of {totals.counted}</small>}
  </td>
}

function Cell({ row }: { row: AttendanceRow | null }) {
  const text = gridCellText(row)
  if (!row || !text) return <td />
  const unconfirmed = row.ready === false
  return <td>
    <span className={`attendance-grid-cell raid-attendance-chip-${row.category}${unconfirmed ? ' raid-attendance-chip-unconfirmed' : ''}`}><strong>{text.word}</strong>{text.detail && <small>{text.detail}</small>}</span>
  </td>
}

/** Every raid behind a raider's figures: what they were marked, what it earned and who they played. `periodLabel` is null when the period is the last 3 months. */
function PersonRaids({ person, periodLabel, onOpen }: { person: GridPerson<RaidRecord>; periodLabel: string | null; onOpen: (raid: RaidRecord) => void }) {
  const figure = (label: string, totals: AttendanceTotals) => `${label}: ${attendancePercentText(totalsPercent(totals))}${totals.counted ? ` (${creditSumText(totals.credits)} of ${totals.counted})` : ''}`
  return <div className="attendance-grid-raids">
    <p className="attendance-grid-totals">{[...(periodLabel ? [figure(periodLabel, person.period)] : []), figure(RECENT_LABEL, person.recent)].join(' · ')}</p>
    <table aria-label={`Raids of ${person.name}`}>
      <thead><tr><th scope="col">Raid</th><th scope="col">Marked</th><th scope="col">Earned</th><th scope="col">Played</th>{periodLabel && <th scope="col">Counts in</th>}</tr></thead>
      <tbody>
        {person.raids.map(({ raid, row, inPeriod, recent }) => {
          const counts = row.category !== 'not-counted'
          return <tr key={raid.id}>
            <td><button type="button" className="attendance-grid-link" onClick={() => onOpen(raid)}>{raid.name}</button><small>{raidDateLabel(raid.date)}</small></td>
            <td>{attendanceCellText(row)}</td>
            <td>{counts ? creditSumText(row.credit) : ''}</td>
            <td>{row.characterName}</td>
            {periodLabel && <td>{counts ? [inPeriod ? periodLabel : '', recent ? RECENT_LABEL : ''].filter(Boolean).join(', ') : ''}</td>}
          </tr>
        })}
      </tbody>
    </table>
  </div>
}
