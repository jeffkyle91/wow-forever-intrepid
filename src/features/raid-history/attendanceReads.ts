// The one read behind the attendance prefill (RAID-005): a raid's starting snapshot, read only when a leader opens that raid to record it, never for every
// raid. Firestore only, kept apart from the hook (like snapshotReads.ts), so a local check can run exactly this read against the emulators. Reads: the
// query Audit Info already runs for the raid, then, for a complete snapshot only, its character and account records (one query each).
import { collection, getDocs, query, where, type Firestore } from 'firebase/firestore'
import {
  readSnapshotAccount,
  readSnapshotCharacter,
  readSnapshotManifest,
  SnapshotDataError,
  visibleSnapshotStatuses,
  type SnapshotAccount,
  type SnapshotCharacter,
} from './history.ts'

/** What the prefill can start from: a complete snapshot's records, or why there are none (no snapshot yet, still being taken, or failed). */
export type PrefillSnapshot =
  | { status: 'complete'; characters: SnapshotCharacter[]; accounts: SnapshotAccount[] }
  | { status: 'none' }
  | { status: 'capturing' }
  | { status: 'failed'; failureCode: string | null }

export async function readPrefillSnapshot(database: Firestore, guildId: string, raidId: string): Promise<PrefillSnapshot> {
  const snapshots = await getDocs(query(
    collection(database, 'guilds', guildId, 'raids', raidId, 'snapshots'),
    where('status', 'in', [...visibleSnapshotStatuses]),
  ))
  if (snapshots.empty) return { status: 'none' }
  if (snapshots.size !== 1 || snapshots.docs[0].id !== 'start') throw new SnapshotDataError(`Raid ${raidId} has unexpected snapshot records.`)
  const manifest = readSnapshotManifest(raidId, snapshots.docs[0].data())
  // A started or failed capture may be missing people: the list starts empty rather than from part of it (RAID-015).
  if (manifest.status === 'capturing') return { status: 'capturing' }
  if (manifest.status === 'failed') return { status: 'failed', failureCode: manifest.failureCode }
  const path = `guilds/${guildId}/raids/${raidId}/snapshots/start`
  const [characters, accounts] = await Promise.all([getDocs(collection(database, path, 'characters')), getDocs(collection(database, path, 'accounts'))])
  if (manifest.counts && (characters.size !== manifest.counts.characters || accounts.size !== manifest.counts.accounts)) {
    throw new SnapshotDataError('The starting snapshot is missing some of its records.')
  }
  return {
    status: 'complete',
    characters: characters.docs.map((entry) => readSnapshotCharacter(entry.id, entry.data())),
    accounts: accounts.docs.map((entry) => readSnapshotAccount(entry.id, entry.data())),
  }
}
