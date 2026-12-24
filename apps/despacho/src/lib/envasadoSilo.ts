/**
 * Envasado desde silo (obs. 44, 48, 49 y 57 del registro guiado del 13/12/2026): código PT del lote de sacos, conteo a
 * ciegas y mensaje al registrar. Funciones puras (pruebas/envasadoSilo.test.ts).
 * El tope por saldo lo aplica la base (interruptor «envasado_tope_silo»): la pantalla no conoce el saldo.
 */

/** Código PT- que tendría el lote de sacos que sale del lote de silo «origen» (como codigo_lote_pt en la base). */
export function codigoPt(origen: string, existentes: Iterable<string> = []): string {
  const base = `PT-${origen.trim().toUpperCase()}`.slice(0, 36);
  const usados = new Set([...existentes].map((c) => c.toUpperCase()));
  if (!usados.has(base)) return base;
  let n = 2;
  while (usados.has(`${base}-${n}`)) n += 1;
  return `${base}-${n}`;
}

/** Lee la cantidad escrita: «1.200» o «20» → número; vacío o inválido → 0. */
export function leerCantidad(t: string): number {
  const n = Number(t.trim().replace(/\./g, '').replace(',', '.'));
  return Number.isFinite(n) && n > 0 ? n : 0;
}

/**
 * Auditoría de turnos · Fase A · conteo a ciegas: el envasado se registra solo con el conteo confirmado (antes de ver el
 * saldo del sistema). Si se volvió a contar, la nota guarda el primer conteo y cuántas veces se recontó.
 */
export function notaConteo(d: { confirmado: boolean; recuentos: unknown; primero: unknown }, unidades: number): { confirmado: boolean; nota: string | null } {
  if (!d.confirmado) return { confirmado: false, nota: null };
  const recuentos = Math.max(0, Math.min(99, Math.floor(Number(d.recuentos ?? 0)) || 0));
  if (!recuentos) return { confirmado: true, nota: null };
  const primero = Number(String(d.primero ?? '').replace(/\./g, ''));
  const primeroTxt = Number.isInteger(primero) && primero > 0 ? primero.toLocaleString('es-BO') : 'sin dato';
  return { confirmado: true, nota: `Conteo a ciegas: primer conteo ${primeroTxt}, registrado ${unidades.toLocaleString('es-BO')} (recontado ${recuentos} ${recuentos === 1 ? 'vez' : 'veces'})` };
}

/** Lo que se dice DESPUÉS de registrar: cuánto tenía el sistema y si gerencia recibe un aviso. */
export function resultadoEnvasado(r: { saldo_sistema_kg?: number | null; diferencia_kg?: number | null; aviso?: string | null }, conCierre = false): string {
  const kg = (n: number) => `${Math.round(Math.abs(n)).toLocaleString('es-BO')} kg`;
  const partes: string[] = [];
  if (!conCierre && r.diferencia_kg != null && Math.abs(Number(r.diferencia_kg)) >= 1) {
    const d = Number(r.diferencia_kg);
    partes.push(`El sistema tenía ${kg(Number(r.saldo_sistema_kg ?? 0))} en el silo: ${kg(d)} ${d > 0 ? 'menos' : 'más'} de lo contado.`);
  }
  if (r.aviso) partes.push('Gerencia recibe un aviso para revisarlo.');
  return partes.join(' ');
}
