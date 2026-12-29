import { limpio } from './reglasInv.ts';

/** Panel gerencial · El plan vigente contra cada entrega (01.03-C). Solo cubre a tiempo lo que se produce antes, del mismo producto y de la misma clase. No programa ni cambia el plan. */
export interface PlanPT { fecha: string; kg: number; /** La clase exacta. */ producto_id: string; clase: string; /** El plan dice el producto, pero no la clase, y ese producto se vende por clases. */ sinClase: boolean }
export interface Necesidad { id: string; fecha: string; producto_id: string; kg: number }
/** Cuatro partes que suman lo que hay que producir. */
export interface CubiertoPT { /** Se produce antes del día de la entrega. */ aTiempo: number; /** Se produce el mismo día: el plan no guarda la hora. */ mismoDia: number; /** Llega después de la entrega. */ despues: number; /** Nadie lo programó. */ sinProgramar: number; /** Primer día del plan que llega tarde. */ tarde: string | null }
const T = 0.0005;
/** Cada kilo del plan se usa una vez: primero lo que llega antes, en orden de entrega; después lo del mismo día, y al final lo que llega tarde. */
export function cubrirPlan(ns: Necesidad[], plan: PlanPT[]): Map<string, CubiertoPT> {
  const orden = [...ns].sort((a, b) => a.fecha.localeCompare(b.fecha) || a.id.localeCompare(b.id)), hay = plan.filter((p) => !p.sinClase).map((p) => ({ ...p })).sort((a, b) => a.fecha.localeCompare(b.fecha)), r = new Map(orden.map((n) => [n.id, { aTiempo: 0, mismoDia: 0, despues: 0, sinProgramar: n.kg, tarde: null } as CubiertoPT]));
  for (const [k, sirve] of [['aTiempo', (p: string, e: string) => p < e], ['mismoDia', (p: string, e: string) => p === e], ['despues', (p: string, e: string) => p > e]] as const) for (const n of orden) {
    const x = r.get(n.id)!;
    for (const p of hay) { if (x.sinProgramar <= T) break; if (p.kg <= T || p.producto_id !== n.producto_id || !sirve(p.fecha, n.fecha)) continue; const usa = limpio(Math.min(x.sinProgramar, p.kg)); p.kg = limpio(p.kg - usa); x[k] = limpio(x[k] + usa); x.sinProgramar = limpio(x.sinProgramar - usa); if (k === 'despues') x.tarde ??= p.fecha; }
  }
  return r;
}
