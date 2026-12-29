import type { PlayerRecord } from '../game/players.ts'
import type { Role } from '../game/classes.ts'
import type { RaidSignup } from '../../raidSignups.ts'

export type SignupSpec = { kind: 'main' | 'off'; className: string; specialization: string; role: Role }

export function readSignupSpec(value: unknown): SignupSpec | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null
  const spec = value as Record<string, unknown>
  if (Object.keys(spec).length !== 4 || (spec.kind !== 'main' && spec.kind !== 'off')
    || typeof spec.className !== 'string' || !spec.className || spec.className.length > 50
    || typeof spec.specialization !== 'string' || !spec.specialization || spec.specialization.length > 50
    || (spec.role !== 'Tank' && spec.role !== 'Healer' && spec.role !== 'Melee' && spec.role !== 'Ranged')) return null
  return { kind: spec.kind, className: spec.className, specialization: spec.specialization, role: spec.role }
}

export function signupCharacter(character: PlayerRecord, response?: RaidSignup): PlayerRecord {
  if (response?.characterId !== character.id || !response.spec) return character
  return { ...character, className: response.spec.className, specialization: response.spec.specialization, role: response.spec.role }
}

export function signupRoster(roster: PlayerRecord[], responses: RaidSignup[]): PlayerRecord[] {
  const byCharacter = new Map(responses.map((response) => [response.characterId, response]))
  return roster.map((character) => signupCharacter(character, byCharacter.get(character.id)))
}
