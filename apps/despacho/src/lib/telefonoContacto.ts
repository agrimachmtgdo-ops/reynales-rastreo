/**
 * Corrección 1 · teléfonos de los contactos del cliente (la misma regla que la base: contacto_telefono).
 * - 8 dígitos → se agrega +591.
 * - 9 dígitos que empiezan en 9 → parece de Perú: se pide +51 (no se guarda sin código).
 * - Con «+» o «00», se respeta el código escrito.
 * Sin dependencias: se usa en la pantalla, en el servidor y en las pruebas.
 */

export type TelefonoContacto = { ok: true; digitos: string } | { ok: false; mensaje: string } | { ok: null };

// Códigos de país que se separan al mostrar el número (los de clientes frecuentes). Son prefijos que no se pisan entre sí.
const CODIGOS = ['591', '593', '595', '598', '51', '52', '54', '55', '56', '57', '58'];

export function normalizarTelefonoContacto(texto: string | null | undefined): TelefonoContacto {
  const t = (texto ?? '').trim();
  const d = t.replace(/\D/g, '');
  if (!d) return { ok: null };
  if (t.startsWith('+') || d.startsWith('00')) {
    const n = d.replace(/^00/, '');
    if (n.startsWith('591')) return /^591[2-7]\d{7}$/.test(n) ? { ok: true, digitos: n } : { ok: false, mensaje: 'Un número de Bolivia tiene 8 dígitos después de +591.' };
    if (n.startsWith('51')) return /^51[1-9]\d{7,8}$/.test(n) ? { ok: true, digitos: n } : { ok: false, mensaje: 'Un número de Perú tiene 9 dígitos después de +51.' };
    return /^[1-9]\d{7,14}$/.test(n) ? { ok: true, digitos: n } : { ok: false, mensaje: 'Teléfono no válido: revise el código de país y los dígitos.' };
  }
  if (d.length === 8) {
    return /^[2-7]/.test(d) ? { ok: true, digitos: `591${d}` }
      : { ok: false, mensaje: 'No parece un número de Bolivia: escríbalo con su código de país (ej. +591 71234567).' };
  }
  if (d.length === 9 && d.startsWith('9')) {
    return { ok: false, mensaje: 'Parece de Perú: escríbalo con +51 (ej. +51 955 120 044). No se guarda sin código.' };
  }
  if (/^591[2-7]\d{7}$/.test(d) || /^51[1-9]\d{7,8}$/.test(d)) return { ok: true, digitos: d };
  return { ok: false, mensaje: 'Escriba el número con su código de país (ej. +591 71234567 o +51 955 120 044).' };
}

/** «59167601782» → código «591» y resto «67601782». */
export function partesTelefono(t: string): { codigo: string; resto: string } {
  const codigo = CODIGOS.find((c) => t.startsWith(c) && t.length > c.length + 6) ?? '';
  return { codigo, resto: t.slice(codigo.length) };
}

/** «59173355232» → «+591 73355232». */
export function telefonoConCodigo(t: string): string {
  const { codigo, resto } = partesTelefono(t);
  return codigo ? `+${codigo} ${resto}` : `+${t}`;
}

/** Para cada contacto, las posiciones (en su número) que cambian frente a otro número casi igual (1 a 3 dígitos). */
export function digitosQueCambian(contactos: { contacto_id: string; telefono: string }[]): Map<string, Set<number>> {
  const salida = new Map<string, Set<number>>();
  for (let i = 0; i < contactos.length; i++) {
    for (let j = i + 1; j < contactos.length; j++) {
      const a = contactos[i]!;
      const b = contactos[j]!;
      if (a.telefono.length !== b.telefono.length || a.telefono === b.telefono) continue;
      const distintas: number[] = [];
      for (let k = 0; k < a.telefono.length; k++) if (a.telefono[k] !== b.telefono[k]) distintas.push(k);
      if (distintas.length === 0 || distintas.length > 3) continue;
      for (const c of [a, b]) {
        const s = salida.get(c.contacto_id) ?? new Set<number>();
        distintas.forEach((k) => s.add(k));
        salida.set(c.contacto_id, s);
      }
    }
  }
  return salida;
}
