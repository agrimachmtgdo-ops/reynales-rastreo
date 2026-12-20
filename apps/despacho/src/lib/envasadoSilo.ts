/**
 * Envasado desde silo (obs. 44, 48, 49 y 57 del registro guiado del 13/12/2026): tope por saldo del silo,
 * código PT del lote de sacos y textos del resumen. Funciones puras (pruebas/envasadoSilo.test.ts).
 * La base aplica el mismo tope en envasar_desde_silo (interruptor «envasado_tope_silo»).
 */

/** Tope del silo según tope_envasado_silo (o calculado aquí si la base aún no lo tiene). */
export interface TopeSilo {
  activo: boolean;
  saldo_kg: number;
  tolerancia_pct: number;
  tope_kg: number;
  conteo_kg: number | null;
  conteo_en: string | null;
}

const r1 = (n: number) => Math.round(n * 10) / 10;

/** Tope en kg: el saldo a granel (o el conteo firmado vigente, si muestra más) + la tolerancia. */
export function topeKg(saldoKg: number, toleranciaPct: number, conteoKg: number | null = null): number {
  return r1(Math.max(saldoKg, conteoKg ?? 0) * (1 + toleranciaPct / 100));
}

/** Tope calculado aquí, igual que la base (para cuando la migración aún no está). */
export function topeLocal(saldoKg: number, toleranciaPct = 2, activo = true): TopeSilo {
  return { activo, saldo_kg: r1(saldoKg), tolerancia_pct: toleranciaPct, tope_kg: topeKg(saldoKg, toleranciaPct), conteo_kg: null, conteo_en: null };
}

/** Sacos o big bags enteros que caben en el tope. */
export function maxUnidades(tope: number, kgPorUnidad: number): number {
  return kgPorUnidad > 0 ? Math.max(0, Math.floor(tope / kgPorUnidad + 1e-9)) : 0;
}

/** Estado del envasado frente al tope: «ok», «sobre» (pasa el saldo pero cabe en la tolerancia) o «excede». */
export function estadoTope(kg: number, t: Pick<TopeSilo, 'activo' | 'saldo_kg' | 'tope_kg'>): 'ok' | 'sobre' | 'excede' {
  if (kg <= t.saldo_kg + 0.05) return 'ok';
  if (!t.activo) return 'sobre';
  return kg <= t.tope_kg + 0.05 ? 'sobre' : 'excede';
}

/** Código PT- que tendría el lote de sacos que sale del lote de silo «origen» (como codigo_lote_pt en la base). */
export function codigoPt(origen: string, existentes: Iterable<string> = []): string {
  const base = `PT-${origen.trim().toUpperCase()}`.slice(0, 36);
  const usados = new Set([...existentes].map((c) => c.toUpperCase()));
  if (!usados.has(base)) return base;
  let n = 2;
  while (usados.has(`${base}-${n}`)) n += 1;
  return `${base}-${n}`;
}

/** Porcentaje del saldo que sale (0 a 100) para la barra del resumen. */
export function pctSale(kg: number, saldoKg: number): number {
  if (saldoKg <= 0) return kg > 0 ? 100 : 0;
  return Math.min(100, Math.max(0, Math.round((kg / saldoKg) * 100)));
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
