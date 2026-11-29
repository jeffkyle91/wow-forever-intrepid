import { useMemo, useSyncExternalStore } from 'react'
import { readCollapsed, withCollapsed } from './collapse'

// The dungeon and boss headings someone closed on Loot priorities (UX-012). The list toolbar and the list are separate components, so both read
// this store. The choice is kept in this browser only (localStorage): it is never written to the guild's data, so nobody else sees it, and the
// person's other browsers keep their own. Two tabs of one browser follow each other. When the browser keeps nothing (private mode), the choice
// lasts until the page is reloaded.
//
// While the list is searched or filtered (collapseScope in collapse.ts), every heading starts open, and what is closed then is kept in memory for
// that search only; the saved choice is untouched and shows again once the search is cleared.
const storageKey = 'intrepid-loot-collapsed'

type State = { saved: readonly string[]; scope: string; during: readonly string[] }

function load(): readonly string[] {
  try {
    return readCollapsed(localStorage.getItem(storageKey))
  } catch {
    return []
  }
}

let state: State = { saved: load(), scope: '', during: [] }
const listeners = new Set<() => void>()
const notify = () => listeners.forEach((listener) => listener())

function save(saved: readonly string[]) {
  try {
    if (saved.length) localStorage.setItem(storageKey, JSON.stringify(saved))
    else localStorage.removeItem(storageKey)
  } catch {
    // Private mode or storage full: the choice lasts until the page is reloaded.
  }
}

if (typeof window !== 'undefined') {
  window.addEventListener('storage', (event) => {
    if (event.key !== storageKey && event.key !== null) return
    state = { ...state, saved: event.key === null ? [] : readCollapsed(event.newValue) }
    notify()
  })
}

const closedIn = (current: State, scope: string) => (scope ? (current.scope === scope ? current.during : []) : current.saved)

/** Closes (or opens) the headings `keys` in the list as it is searched now (`scope`, from collapseScope; '' when it is not searched). */
export function setGroupsClosed(scope: string, keys: readonly string[], closed: boolean) {
  if (!keys.length) return
  if (scope) {
    state = { ...state, scope, during: withCollapsed(closedIn(state, scope), keys, closed) }
  } else {
    state = { ...state, saved: withCollapsed(state.saved, keys, closed) }
    save(state.saved)
  }
  notify()
}

/** The keys of the headings closed in the list as it is searched now (`scope`, from collapseScope). */
export function useClosedGroups(scope: string): ReadonlySet<string> {
  const current = useSyncExternalStore((listener) => { listeners.add(listener); return () => { listeners.delete(listener) } }, () => state)
  return useMemo(() => new Set(closedIn(current, scope)), [current, scope])
}
