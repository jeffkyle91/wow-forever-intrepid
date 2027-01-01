import { useEffect, useRef, useState, type FormEvent } from 'react'
import { ClipboardCopy } from 'lucide-react'
import type { RaidRecord, RaidSize } from '../../guildApi'
import { subscribeRaidSignups, type RaidSignup } from '../../raidSignups'
import { newExchangeId, WEB_PRODUCER } from '../../shared/lib/exchangeString'
import { signupRoster } from '../../shared/raids/signupSpec'
import { useScheduledRoster } from '../../shared/raids/useScheduledRoster'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import { buildInvites, inviteTeams } from './inviteString'
import '../../shared/ui/AddonCopy.css'

const seconds = () => Math.floor(Date.now() / 1000)
const counted = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/**
 * Copy invite list (ADDON-008): one team of this raid's lineup for the addon's Invites tab, built by inviteString.ts. It reads the raid's saved lineup live while it is
 * open, and the raid's sign-ups for the role each signed up with (MEMBER-015), so what is copied is what the Groups tab shows. It writes nothing. For Guild and Raid Leaders, as the button is: for anyone else (a VIEW AS preview too) Copy is off.
 */
export function InviteListModal({ raid: opened, size, close, live }: { raid: RaidRecord; size: RaidSize; close: () => void; live: TabContext }) {
  const raid = live.data.raids.find((entry) => entry.id === opened.id) ?? opened
  const state = useScheduledRoster(raid.id)
  const [signups, setSignups] = useState<{ raidId: string; responses: RaidSignup[]; failed: boolean } | null>(null)
  const [picked, setPicked] = useState('')
  const [previewId] = useState(() => newExchangeId('i'))
  const [previewAt] = useState(seconds)
  const [copied, setCopied] = useState<{ text: string; failed: boolean } | null>(null)
  const box = useRef<HTMLTextAreaElement>(null)
  const lineup = state.roster?.lineups.find((entry) => entry.size === size)
  const answers = signups?.raidId === raid.id ? signups : null
  const roster = signupRoster(live.data.roster, answers?.responses ?? [])
  const teams = lineup ? inviteTeams(lineup, roster) : []
  const teamKey = teams.some((team) => team.key === picked) ? picked : teams[0]?.key ?? ''
  const build = (id: string, at: number) => lineup && teamKey ? buildInvites({ id, at, by: WEB_PRODUCER, raid, lineup, teamKey, roster }) : null
  const preview = build(previewId, previewAt)
  const warnings = preview?.ok ? [...preview.warnings, ...(answers?.failed ? ['Could not load the sign-ups, so every role is the main spec\'s.'] : [])] : []
  const ready = preview?.ok === true && answers !== null && live.identity.canEditRaidData

  useEffect(() => subscribeRaidSignups(raid.id, (responses) => setSignups({ raidId: raid.id, responses, failed: false }),
    () => setSignups({ raidId: raid.id, responses: [], failed: true })), [raid.id])

  // When the browser refuses the clipboard, the string is shown selected, for Ctrl+C.
  useEffect(() => {
    if (copied?.failed) { box.current?.focus(); box.current?.select() }
  }, [copied])

  async function copy() {
    const result = ready ? build(newExchangeId('i'), seconds()) : null
    if (!result?.ok) return
    try {
      if (!navigator.clipboard) throw new Error('No clipboard')
      await navigator.clipboard.writeText(result.text)
      setCopied({ text: result.text, failed: false })
    } catch {
      setCopied({ text: result.text, failed: true })
    }
  }

  return <Modal title="Copy invite list" onClose={close}>
    <form className="modal-form addon-copy" onSubmit={(event: FormEvent<HTMLFormElement>) => { event.preventDefault(); void copy() }}>
      {state.error ? <p className="addon-copy-problem" role="alert">Could not load the lineup: {state.error} <button type="button" className="button button-secondary" onClick={state.retry}>Retry</button></p>
        : !state.loaded || !answers ? <p role="status">Loading the lineup...</p>
          : teams.length === 0 ? <p className="addon-copy-problem" role="alert">Nobody is in the {size}-player lineup of {raid.name} yet.</p>
            : <label>Team<select value={teamKey} onChange={(event) => { setPicked(event.target.value); setCopied(null) }}>
              {teams.map((team) => <option key={team.key} value={team.key}>{team.name} ({team.count})</option>)}
            </select></label>}
      {preview?.ok && answers && <p className="addon-copy-facts"><span>{raid.name}</span><span className="addon-copy-counts">{counted(preview.model.players.length, 'player', 'players')} · {preview.model.bench?.length ?? 0} on the bench</span></p>}
      {warnings.length > 0 && <div className="addon-copy-warnings"><ul>{warnings.map((warning) => <li key={warning}>{warning}</li>)}</ul></div>}
      {copied && !copied.failed && <p className="addon-copy-done" role="status"><strong>Copied.</strong> Paste it into the addon's Invites tab (<code>/im invites</code>).</p>}
      {copied?.failed && <>
        <p className="addon-copy-problem" role="alert">The browser did not let the page copy. The list is selected below: copy it with Ctrl+C (Cmd+C on a Mac), then paste it into the addon's Invites tab (<code>/im invites</code>).</p>
        <label>Invite list<textarea ref={box} className="addon-copy-text" value={copied.text} readOnly rows={4} spellCheck={false} onFocus={(event) => event.currentTarget.select()} /></label>
      </>}
      <div className="modal-actions">
        <button type="button" className="button button-secondary" onClick={close}>Close</button>
        <button className="button button-primary" disabled={!ready}><ClipboardCopy size={15} /> {copied ? 'Copy again' : 'Copy'}</button>
      </div>
    </form>
  </Modal>
}
