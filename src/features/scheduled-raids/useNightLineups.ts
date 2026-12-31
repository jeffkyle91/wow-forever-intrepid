import { useEffect, useState } from 'react'
import { subscribeRaidSignups, type RaidSignup } from '../../raidSignups'
import { subscribeScheduledRoster } from '../../scheduledRaids'
import type { ScheduledRoster } from '../../shared/raids/planning'

type Entry = { roster?: ScheduledRoster | null; error?: string; signups?: RaidSignup[]; signupsFailed?: boolean }

/**
 * The saved lineups and the sign-ups of a night's raids, live while the dialog that uses it is open (InviteListModal). A raid is `ready` once both have come;
 * sign-ups that cannot be read count as none (`signupsFailed`), a lineup that cannot be read is an `error`.
 */
export function useNightLineups(raidIds: readonly string[]) {
  const [entries, setEntries] = useState<Record<string, Entry>>({})
  const [attempt, setAttempt] = useState(0)
  const wanted = raidIds.join('/') // (a document id has no slash)
  useEffect(() => {
    const change = (raidId: string, part: Entry) => setEntries((held) => ({ ...held, [raidId]: { ...held[raidId], ...part } }))
    const stops = wanted.split('/').filter(Boolean).flatMap((raidId) => [
      subscribeScheduledRoster(raidId, (roster) => change(raidId, { roster, error: undefined }), (failure) => change(raidId, { error: failure.message })),
      subscribeRaidSignups(raidId, (signups) => change(raidId, { signups, signupsFailed: false }), () => change(raidId, { signups: [], signupsFailed: true })),
    ])
    return () => stops.forEach((stop) => stop())
  }, [wanted, attempt])
  const found = raidIds.map((raidId) => entries[raidId] ?? {})
  return {
    lineups: (raidId: string) => entries[raidId]?.roster?.lineups ?? [],
    signups: (raidId: string) => entries[raidId]?.signups ?? [],
    ready: found.every((entry) => entry.roster !== undefined && entry.signups !== undefined),
    error: found.find((entry) => entry.error)?.error,
    signupsFailed: found.some((entry) => entry.signupsFailed),
    retry: () => setAttempt((value) => value + 1),
  }
}
