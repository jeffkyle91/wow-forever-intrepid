export function validSignupSpec(spec) {
  return spec && typeof spec === 'object' && !Array.isArray(spec)
    && Object.keys(spec).length === 4 && ['main', 'off'].includes(spec.kind)
    && typeof spec.className === 'string' && spec.className.length > 0 && spec.className.length <= 50
    && typeof spec.specialization === 'string' && spec.specialization.length > 0 && spec.specialization.length <= 50
    && ['Tank', 'Healer', 'Melee', 'Ranged'].includes(spec.role)
}
