import { useState } from 'react'
import { ArrowLeft, Trash2 } from 'lucide-react'
import { deleteTestAwards } from '../../guildApi'
import { encounterLabel } from '../../shared/game/encounter'
import { phaseName, phaseNoOf } from '../../shared/game/phases'
import type { TabContext } from '../../shared/tabs/types'
import { fullNameOf } from './awardImport'
import { DECISIONS } from './manualAward'
import { deleteTestLabel, testCount, testLootInOrder } from './testLoot'
import type { TestLootState } from './useTestLoot'

// The test loot (LOOT-016) inside Import awards: every award imported from a test session, and Delete all test loot, which asks once with the number.
// It is no award: nothing outside this dialog reads it. The rules let only Guild and Raid Leaders read or delete it, and a real award can't be deleted.
export function TestLootList({ tests, live, back }: { tests: TestLootState; live: TabContext; back: () => void }) {
  const { busy, setBusy, setNotice } = live.feedback
  // The awards the question is about. One another leader imports meanwhile is not deleted; it stays on the list.
  const [asking, setAsking] = useState<string[] | null>(null)
  // Said here: the page's own error line is behind this dialog.
  const [problem, setProblem] = useState('')
  const roster = new Map(live.data.roster.map((player) => [player.id, player]))
  const list = testLootInOrder(tests.awards)

  async function remove() {
    if (!asking || busy || live.identity.isPreviewing || !live.identity.canEditRaidData) return
    setBusy(true)
    setProblem('')
    try {
      await deleteTestAwards(asking)
      setNotice(`Deleted ${testCount(asking.length)}.`)
    } catch (error) {
      setProblem(`The test loot could not be deleted. ${error instanceof Error ? error.message : ''}`.trim())
    } finally {
      setBusy(false)
      setAsking(null)
    }
  }

  return <>
    <p className="import-intro"><strong>Test loot</strong>: {tests.loaded ? `${list.length} award${list.length === 1 ? '' : 's'}` : tests.error || 'reading…'}</p>
    {list.length > 0 && <ol className="import-list">{list.map((award) => {
      const player = award.recipientId !== undefined ? roster.get(award.recipientId) : undefined
      const facts = [award.awardedAt, DECISIONS.find((option) => option.value === award.decision)?.label, phaseName(live.data.settings, phaseNoOf(award)), encounterLabel(award.encounter),
        award.awardNote && `Note: ${award.awardNote}`, award.recordedBy && `Recorded by ${award.recordedBy}`]
      return <li key={award.id} className="import-row import-test">
        <div className="import-row-head">
          <span className="import-tag import-test-tag">Test</span>
          <strong className="import-item">{award.item}</strong>
          <span className="import-who">{player ? fullNameOf(player) : award.recipient}</span>
        </div>
        <small className="import-facts">{facts.filter(Boolean).join(' · ')}</small>
        {award.status === 'removed' && <small className="import-reason">{award.removedReason}</small>}
      </li>
    })}</ol>}
    {problem && <p className="import-problems import-problem" role="alert">{problem}</p>}
    {asking === null
      ? <div className="modal-actions import-actions">
        <button type="button" className="button button-secondary" onClick={back} disabled={busy}><ArrowLeft size={15} /> Back</button>
        {list.length > 0 && <button type="button" className="button button-secondary" onClick={() => setAsking(list.map((award) => award.id))} disabled={busy}><Trash2 size={15} /> Delete all test loot</button>}
      </div>
      : <div className="import-confirm import-confirm-delete" role="group" aria-label="Delete all test loot">
        <p><strong>{deleteTestLabel(asking.length)}?</strong> They can&apos;t be brought back.</p>
        <div className="modal-actions import-actions">
          <button type="button" className="button button-secondary" onClick={() => setAsking(null)} disabled={busy} autoFocus>Keep them</button>
          <button type="button" className="button button-danger" onClick={() => void remove()} disabled={busy}><Trash2 size={15} /> {busy ? 'Deleting…' : deleteTestLabel(asking.length)}</button>
        </div>
      </div>}
  </>
}
