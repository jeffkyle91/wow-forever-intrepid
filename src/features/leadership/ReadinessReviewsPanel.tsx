import { useState } from 'react'
import { ChevronRight, ShieldCheck } from 'lucide-react'
import { reviewCharacterReadiness } from '../../guildApi'
import type { TabContext } from '../../shared/tabs/types'
import { classAccent } from '../../shared/game/classes'
import { ClassAvatar } from '../../shared/ui/ClassAvatar'
import { READINESS_REVIEW_NOTE_MAX, readinessChecks, type CharacterReadiness } from '../../shared/members/readiness'
import './Leadership.css'
import '../../shared/members/RaidReadinessControl.css'

export function ReadinessReviewsPanel({ ctx }: { ctx: TabContext }) {
  const allowed = ctx.identity.canEditRoster && !ctx.identity.isPreviewing
  const pending = ctx.data.readiness.filter((record) => record.reviewStatus === 'pending')
  const nameOf = (id: string) => {
    const character = ctx.data.roster.find((entry) => entry.id === id)
    return character ? [character.name, character.surname].filter(Boolean).join(' ') : 'Character no longer on roster'
  }
  const records = [...pending].sort((a, b) => nameOf(a.id).localeCompare(nameOf(b.id)) || a.id.localeCompare(b.id))
  return <section className="leadership-card" aria-label="Readiness Reviews">
    <h3><ShieldCheck size={15} aria-hidden="true" />Readiness Reviews</h3>
    <p>Review completed character checklists. Expand a character to inspect their submission. Only Guild Leaders can approve readiness or request changes.</p>
    {!allowed ? <p role="alert">Only Guild Leaders can review readiness, outside VIEW AS.</p>
      : ctx.data.readinessError || ctx.data.dataError ? <p role="alert">{ctx.data.readinessError || ctx.data.dataError}</p>
        : !ctx.data.readinessLoaded || !ctx.data.raidPlanningLoaded ? <p role="status">Loading readiness reviews...</p>
          : !records.length ? <p>No completed checklists are awaiting review.</p>
            : <ul className="readiness-review-list">{records.map((record) => <ReadinessReviewItem key={record.id} record={record} name={nameOf(record.id)} ctx={ctx} />)}</ul>}
  </section>
}

function ReadinessReviewItem({ record, name, ctx }: { record: CharacterReadiness; name: string; ctx: TabContext }) {
  const [expanded, setExpanded] = useState(false)
  const character = ctx.data.roster.find((entry) => entry.id === record.id)
  return <li><details open={expanded} onToggle={(event) => setExpanded(event.currentTarget.open)}>
    <summary className={`team-member-row${character ? ` ${classAccent(character.className)}` : ''}`} title={name}>{character ? <ClassAvatar player={character} /> : <span aria-hidden="true" />}<span className="team-member-info"><strong>{name}</strong>{character && <small>{character.specialization || character.className} · {character.role}</small>}<small>{character ? character.mainId ? 'Alt Character' : 'Main Character' : 'Character No Longer On Roster'} · Pending Leader Review</small></span><ChevronRight size={16} aria-hidden="true" /></summary>
    {expanded && <ReadinessReviewForm record={record} close={() => setExpanded(false)} live={ctx} />}
  </details></li>
}

function ReadinessReviewForm({ record, close, live }: { record: CharacterReadiness; close: () => void; live: TabContext }) {
  const [initial] = useState(record)
  const [note, setNote] = useState('')
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const current = live.data.readiness.find((entry) => entry.id === initial.id)
  const stale = !current || !current.updatedAt.isEqual(initial.updatedAt) || current.reviewStatus !== 'pending'
  const missingCharacter = !live.data.roster.some((entry) => entry.id === initial.id)
  const disabled = saving || live.feedback.busy || stale || missingCharacter || !live.identity.canEditRoster || live.identity.isPreviewing
  async function review(decision: 'approved' | 'rejected') {
    if (disabled) return
    setSaving(true)
    live.feedback.setBusy(true)
    setError('')
    try {
      await reviewCharacterReadiness(initial.id, initial.updatedAt, decision, note)
      live.feedback.setMutationError('')
      live.feedback.setNotice(decision === 'approved' ? 'Readiness approved. This character is now Raid Ready.' : 'Changes requested. The character remains not raid ready.')
      close()
    } catch (failure) {
      const message = failure instanceof Error ? failure.message : 'Could not review readiness.'
      setError(message)
      live.feedback.setMutationError(message)
    } finally {
      live.feedback.setBusy(false)
      setSaving(false)
    }
  }
  return <div className="raid-readiness-form">
    <p>Review all nine submitted checks before approving this character. Approval does not reserve a raid spot or verify in-game attendance.</p>
    <fieldset className="raid-readiness-checks"><legend>Submitted Checklist</legend>{readinessChecks.map(({ key, label }) => <label key={key} className="raid-readiness-check"><input type="checkbox" checked={initial.checklist?.[key] ?? false} disabled readOnly /><span>{label}</span></label>)}</fieldset>
    <div className="modal-form"><label>Review Note (Required When Requesting Changes)<textarea value={note} maxLength={READINESS_REVIEW_NOTE_MAX} rows={3} disabled={disabled} onChange={(event) => setNote(event.target.value)} /></label></div>
    {stale && <p role="alert">Readiness changed since this review opened. Collapse and reopen this character to review the latest checklist.</p>}
    {missingCharacter && <p role="alert">This character is no longer on the roster. Readiness cannot be approved.</p>}
    {error && <p role="alert">{error}</p>}
    <div className="modal-actions raid-readiness-review-actions"><button type="button" className="button button-secondary" disabled={saving || live.feedback.busy} onClick={close}>Cancel</button><button type="button" className="button button-secondary" disabled={disabled || !note.trim()} onClick={() => void review('rejected')}>Request Changes</button><button type="button" className="button button-primary" disabled={disabled} onClick={() => void review('approved')}>{saving ? 'Saving...' : 'Approve Readiness'}</button></div>
  </div>
}
