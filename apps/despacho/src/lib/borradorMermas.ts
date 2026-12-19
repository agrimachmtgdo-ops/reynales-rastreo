/**
 * J3 (jefe de turno): borrador de mermas por turno y reparto del peso del día.
 * El jefe anota lo aprovechado (HIS-EXT) en big bag por cuartos y el descarte en bolsas; el cierre del día reparte
 * cada peso entre los turnos según esas cantidades (misma regla que repartir_kg y registrar_cierre_dia en la base).
 */
export type UnidadBorrador = 'big_bag' | 'bolsa';

export interface MotivoBorrador { id: string; nombre: string; destino: string | null; unidad: UnidadBorrador; cantidad: number }
export interface BorradorTurno {
  aplica: boolean; editable: boolean; cierre_registrado: boolean; guardado_en: string | null; motivos: MotivoBorrador[];
}
export interface TurnoBorradorDia { turno_id: string; guardado_en: string | null; cantidades: Record<string, number> }

/** Como unidad_borrador_merma en la base: lo aprovechado en big bag; descarte y reproceso en bolsas. */
export function unidadDe(destino: string | null | undefined): UnidadBorrador {
  return destino === 'descarte' || destino === 'reproceso' ? 'bolsa' : 'big_bag';
}

/** Paso de cada toque: ¼ de big bag o 1 bolsa. */
export const paso = (u: UnidadBorrador) => (u === 'big_bag' ? 0.25 : 1);
export const tope = (u: UnidadBorrador) => (u === 'big_bag' ? 20 : 500);

/** Suma o resta un paso sin salir de 0..tope (y sin arrastrar decimales). */
export function mover(cantidad: number, u: UnidadBorrador, signo: 1 | -1): number {
  const v = Math.round((cantidad + signo * paso(u)) * 4) / 4;
  return Math.min(tope(u), Math.max(0, u === 'bolsa' ? Math.round(v) : v));
}

const CUARTOS: Record<number, string> = { 0: '', 1: '¼', 2: '½', 3: '¾' };

/** «1 ¾ big bag», «¾ big bag», «2 big bag», «9 bolsas», «1 bolsa», «0». */
export function cantidadTexto(cantidad: number, u: UnidadBorrador): string {
  if (!(cantidad > 0)) return '0';
  if (u === 'bolsa') return `${Math.round(cantidad)} ${Math.round(cantidad) === 1 ? 'bolsa' : 'bolsas'}`;
  const enteros = Math.floor(cantidad);
  const cuarto = CUARTOS[Math.round((cantidad - enteros) * 4)] ?? '';
  return `${[enteros > 0 ? String(enteros) : '', cuarto].filter(Boolean).join(' ')} big bag`;
}

/** Como repartir_kg en la base: proporcional a los pesos, redondeo a 0,1 kg; el último lleva el resto. Sin pesos, en partes iguales. */
export function repartirKg(total: number, pesos: number[]): number[] {
  const n = pesos.length;
  if (!n) return [];
  const suma = pesos.reduce((s, p) => s + Math.max(p || 0, 0), 0);
  const r1 = (x: number) => Math.round(x * 10) / 10;
  const out: number[] = [];
  let acum = 0;
  for (let i = 0; i < n; i++) {
    const parte = i === n - 1 ? r1(total - acum) : suma === 0 ? r1(total / n) : r1((total * Math.max(pesos[i] || 0, 0)) / suma);
    out.push(parte);
    acum += parte;
  }
  return out;
}

export interface FilaReparto { motivo_id: string; por: 'borrador' | 'envasado'; kg: number[]; cantidades: (number | null)[] }

/**
 * Reparto del día por motivo: por el borrador si TODOS los turnos lo dejaron y el motivo tiene cantidades;
 * si no, por lo envasado. Devuelve también la merma de cada turno (sin reproceso).
 */
export function repartoDia(
  turnos: { envasado_kg: number; guardado_en: string | null; cantidades: Record<string, number> }[],
  mermas: { motivo_id: string; kg: number; reproceso?: boolean }[],
): { completo: boolean; filas: FilaReparto[]; mermaTurno: number[] } {
  const completo = turnos.length > 0 && turnos.every((t) => !!t.guardado_en);
  const env = turnos.map((t) => Number(t.envasado_kg) || 0);
  const mermaTurno = turnos.map(() => 0);
  const filas = mermas.filter((m) => m.kg > 0).map((m) => {
    const cant = turnos.map((t) => Number(t.cantidades[m.motivo_id] ?? 0));
    const porBorrador = completo && cant.some((c) => c > 0);
    const kg = repartirKg(m.kg, porBorrador ? cant : env);
    if (!m.reproceso) kg.forEach((k, i) => { mermaTurno[i] = Math.round((mermaTurno[i]! + k) * 10) / 10; });
    return { motivo_id: m.motivo_id, por: porBorrador ? 'borrador' as const : 'envasado' as const, kg, cantidades: porBorrador ? cant : cant.map(() => null) };
  });
  return { completo, filas, mermaTurno };
}

/** «2026-12-18T07:20» (datetime-local, hora de La Paz) → ISO con su huso (-04:00). */
export function horaLocalAIso(v: string | null | undefined): string | null {
  if (!v || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v)) return null;
  return `${v}:00-04:00`;
}
