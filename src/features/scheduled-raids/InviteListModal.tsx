import { useEffect, useRef, useState, type FormEvent } from 'react'
import { ClipboardCopy } from 'lucide-react'
import { DEFAULT_RAID_TIME, type RaidRecord } from '../../guildApi'
import { newExchangeId, WEB_PRODUCER } from '../../shared/lib/exchangeString'
import { signupRoster } from '../../shared/raids/signupSpec'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import { buildInvites, inviteListLabel, inviteNight } from './inviteString'
import { useNightLineups } from './useNightLineups'
import '../../shared/ui/AddonCopy.css'

const seconds = () => Math.floor(Date.now() / 1000)
const counted = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/**
 * Copy invite list (ADDON-008): every team of the night this raid is on, for the addon's Invites tab, built by inviteString.ts. One copy has all the raids of that date
 * that are not cancelled, so whoever invites pastes once and picks the raid in the addon. It reads the saved lineups live while it is open, and the sign-ups for the role
 * each signed up with (MEMBER-015), so what is copied is what the Groups tab shows. It writes nothing. For Guild and Raid Leaders, as the button is: for anyone else (a
 * VIEW AS preview too) Copy is off.
 */
export function InviteListModal({ raid: opened, close, live }: { raid: RaidRecord; close: () => void; live: TabContext }) {
  const { raids, roster } = live.data
  const date = raids.find((entry) => entry.id === opened.id)?.date ?? opened.date
  const night = inviteNight(raids, date, DEFAULT_RAID_TIME)
  const saved = useNightLineups(night.map((raid) => raid.id))
  const [previewId] = useState(() => newExchangeId('i'))
  const [previewAt] = useState(seconds)
  const [copied, setCopied] = useState<{ text: string; failed: boolean } | null>(null)
  const box = useRef<HTMLTextAreaElement>(null)
  const build = (id: string, at: number) => buildInvites({ id, at, by: WEB_PRODUCER, raids: night.map((raid) => ({ raid, lineups: saved.lineups(raid.id), roster: signupRoster(roster, saved.signups(raid.id)) })) })
  const preview = build(previewId, previewAt)
  const lists = preview.ok ? preview.model.lists : []
  const warnings = [...(preview.ok ? preview.warnings : []), ...(saved.signupsFailed ? ['Could not load every sign-up, so some roles are the main spec\'s.'] : [])]
  const ready = saved.ready && !saved.error && preview.ok && live.identity.canEditRaidData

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
      {saved.error ? <p className="addon-copy-problem" role="alert">Could not load the lineups: {saved.error} <button type="button" className="button button-secondary" onClick={saved.retry}>Retry</button></p>
        : !saved.ready ? <p role="status">Loading the lineups...</p>
          : !preview.ok ? <p className="addon-copy-problem" role="alert">{preview.error}</p>
            : <ul className="addon-copy-lists">{lists.map((list, index) => <li key={index}><span>{inviteListLabel(list, lists)}</span><span className="addon-copy-counts">{counted(list.players.length, 'player', 'players')} · {list.bench?.length ?? 0} on the bench</span></li>)}</ul>}
      {saved.ready && !saved.error && warnings.length > 0 && <div className="addon-copy-warnings"><ul>{warnings.map((warning) => <li key={warning}>{warning}</li>)}</ul></div>}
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
