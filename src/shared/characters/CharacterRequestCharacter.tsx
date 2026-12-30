import { classAccent } from '../game/classes'
import { ClassAvatar } from '../ui/ClassAvatar'

export function CharacterRequestCharacter({ name, surname, className, specialization, offSpecialization, offSpecChange, role, label }: {
  name: string
  surname?: string
  className: string
  specialization: string
  offSpecialization?: string
  offSpecChange?: { before: string; after: string }
  role?: string
  label: string
}) {
  return <div className={`character-request-character ${classAccent(className)}`}>
    <ClassAvatar player={{ name, className, specialization }} />
    <div><span className="character-request-kicker">{label}</span><strong>{name}{surname ? ` ${surname}` : ''}</strong><small>Main spec: {specialization} {className}{offSpecialization ? ` · Off-spec: ${offSpecialization}` : ''}</small>{offSpecChange && <small className="character-request-off-spec-change">Off-spec: <span>{offSpecChange.before}</span> <span aria-label="changes to">→</span> <strong>{offSpecChange.after}</strong></small>}</div>
    {role && <span className="character-request-role">{role}</span>}
  </div>
}
