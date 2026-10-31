import { useState } from 'react'
import type { TabContext } from '../../shared/tabs/types'
import { AllRaidsTab } from './AllRaidsTab'
import { AttendanceTab } from './AttendanceTab'
import { AuditInfoTab } from './AuditInfoTab'
import './RaidHistory.css'

// Two sections. All raids (RAID-019) is the one shown first; Audit Info is the published start snapshots, as before. Both stay mounted and the other is hidden, so Audit
// Info loads its snapshots when the tab opens, exactly as it did, and keeps its selection and what it has read when the viewer switches back. All raids is added after
// Audit Info, so no existing element changes position.
//
// A third, Attendance (RAID-005), is for Guild and Raid Leaders only and comes after All raids, so again nothing moves. Its button and panel are rendered only for
// them (ctx.identity.canEditRaidData), so a Member or a VIEW AS Member preview never mounts it or its reads, and its content mounts the first time it is opened,
// so opening Raid History reads no attendance until a leader asks for it.
type Section = 'audit' | 'raids' | 'attendance'

export function RaidHistoryTab({ ctx }: { ctx: TabContext }) {
  const [picked, setSection] = useState<Section>('raids')
  const [attendanceOpened, setAttendanceOpened] = useState(false)
  const leader = ctx.identity.canEditRaidData
  // A Member preview of a leader who was on Attendance sees All raids.
  const section: Section = picked === 'attendance' && !leader ? 'raids' : picked
  const tabClass = (id: Section) => section === id ? 'raid-history-subtab selected' : 'raid-history-subtab'
  return <div className="raid-history-feature">
    <nav className="raid-history-subtabs" role="tablist" aria-label="Raid history sections">
      <button type="button" className={tabClass('audit')} role="tab" id="raid-history-audit-tab" aria-selected={section === 'audit'} aria-controls="raid-history-audit-panel" onClick={() => setSection('audit')}>Audit Info</button>
      <button type="button" className={tabClass('raids')} role="tab" id="raid-history-raids-tab" aria-selected={section === 'raids'} aria-controls="raid-history-raids-panel" onClick={() => setSection('raids')}>All raids</button>
      {leader && <button type="button" className={tabClass('attendance')} role="tab" id="raid-history-attendance-tab" aria-selected={section === 'attendance'} aria-controls="raid-history-attendance-panel" onClick={() => { setSection('attendance'); setAttendanceOpened(true) }}>Attendance</button>}
    </nav>
    <section id="raid-history-audit-panel" role="tabpanel" aria-labelledby="raid-history-audit-tab" hidden={section !== 'audit'}>
      <AuditInfoTab ctx={ctx} />
    </section>
    <section id="raid-history-raids-panel" role="tabpanel" aria-labelledby="raid-history-raids-tab" hidden={section !== 'raids'}>
      <AllRaidsTab ctx={ctx} />
    </section>
    {leader && <section id="raid-history-attendance-panel" role="tabpanel" aria-labelledby="raid-history-attendance-tab" hidden={section !== 'attendance'}>
      {attendanceOpened && <AttendanceTab ctx={ctx} />}
    </section>}
  </div>
}
