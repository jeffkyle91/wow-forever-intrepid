import { useEffect, useState } from 'react'
import { subscribeTestAwards, type TestAwardRecord } from '../../guildApi'

export type TestLootState = { awards: TestAwardRecord[]; loaded: boolean; error: string }

/**
 * The test loot (LOOT-016), live while Import awards is open. That dialog opens for Guild and Raid Leaders only and never in the VIEW AS preview, and the
 * rules refuse everyone else. An error is only told where test loot is used: importing real loot never depends on it.
 */
export function useTestLoot(): TestLootState {
  const [state, setState] = useState<TestLootState>({ awards: [], loaded: false, error: '' })
  useEffect(() => subscribeTestAwards(
    (awards) => setState({ awards, loaded: true, error: '' }),
    () => setState({ awards: [], loaded: false, error: 'Test loot could not be read. Reload the page and try again.' }),
  ), [])
  return state
}
