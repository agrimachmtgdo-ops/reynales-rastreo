/**
 * Llenado de los silos de harina por rebalse, en simulación. El cálculo vive en la base (simular_rebalse); aquí solo se
 * lee: cómo estaba cada silo a una hora y en qué se diferencia del sistema.
 */
import type { Permisos } from './perfiles.ts';

export type SiloSimulado = {
  id: string; codigo: string; capacidad_kg: number | null; inicial_kg: number; entro_kg: number; salio_kg: number; ajuste_kg: number; final_kg: number; maximo_kg: number; faltante_kg: number;
  origenes: string[]; confianza: 'alta' | 'media' | 'baja'; motivos: string[];
};
export type Punto = { en: string; kg: number[]; por_ubicar: number };
export type Tramo = { desde: string; hasta: string; produccion: number; por_ubicar: number; entra: Record<string, number>; sale: Record<string, number> };
export type Simulacion = {
  desde: string; hasta: string; silos: SiloSimulado[]; puntos: Punto[]; tramos: Tramo[];
  hechos: { en: string; silo: string; tipo: 'lleno' | 'con_lugar' }[];
  controles: { silo: string; en: string; medido_kg: number; simulado_kg: number; diferencia_kg: number; aplica: boolean; comprobado: boolean }[];
  ingresos: { id: string; turno: string; kg: number; silos: Record<string, number>; por_ubicar_kg: number }[];
  salidas: { id: string; silo: string; desde: string; kg: number; faltante_kg: number; origenes: string[] }[];
  total: { inicial_kg: number; producido_kg: number; envasado_kg: number; ajuste_kg: number; final_kg: number; por_ubicar_kg: number; faltante_kg: number; control_kg: number };
};
export type TurnoSimulado = { id: string; nombre: string; desde: string; hasta: string; kg: number; sistema: Record<string, number> | null; tarde: boolean; completo: boolean };
export type RespuestaSimulacion = { conteo_abierto: string | null; calculado_en: string; avisos: string[]; turnos: TurnoSimulado[]; simulacion: Simulacion | null; sistema: Record<string, number> };

/** Igual que la base: gerencia y el administrador. */
export const veSimulacionSilos = (p: Permisos) => p.esAdmin || p.perfiles.includes('gerencia');

/** Kilos de cada silo a una hora: entre dos puntos la línea es recta. En un salto vale lo que quedó después. */
export function kilosEn(puntos: Punto[], ms: number): { kg: number[]; por_ubicar: number } {
  let i = 0;
  while (i + 1 < puntos.length && Date.parse(puntos[i + 1]!.en) <= ms) i++;
  const a = puntos[i]!, b = puntos[i + 1];
  if (!b) return { kg: a.kg, por_ubicar: a.por_ubicar };
  const ta = Date.parse(a.en), f = Math.max(0, (ms - ta) / (Date.parse(b.en) - ta));
  return { kg: a.kg.map((k, n) => k + (b.kg[n]! - k) * f), por_ubicar: a.por_ubicar + (b.por_ubicar - a.por_ubicar) * f };
}

export const tramoEn = (tramos: Tramo[], ms: number) => tramos.find((t) => Date.parse(t.desde) <= ms && ms < Date.parse(t.hasta)) ?? null;

/** Separa las dos diferencias: kilos en otro silo (ubicación) y kilos de más o de menos en total (cantidad). */
export function comparar(s: Simulacion, sistema: Record<string, number>) {
  const filas = s.silos.map((x) => ({ silo: x, sistema: sistema[x.codigo] ?? 0, diferencia: x.final_kg - (sistema[x.codigo] ?? 0) }));
  const cantidad = s.total.final_kg + s.total.por_ubicar_kg - filas.reduce((n, f) => n + f.sistema, 0);
  const cambian = (filas.reduce((n, f) => n + Math.abs(f.diferencia), 0) + s.total.por_ubicar_kg - Math.abs(cantidad)) / 2;
  return { filas, cantidad_kg: Math.abs(cantidad) < 0.5 ? 0 : cantidad, ubicacion_kg: Math.max(0, cambian) };
}

/** Cada turno con sus kilos por silo en la simulación (suma sus extrusoras) y en el sistema. */
export function porTurno(r: RespuestaSimulacion) {
  return r.turnos.map((t) => {
    const suyos = (r.simulacion?.ingresos ?? []).filter((x) => x.turno === t.id), silos: Record<string, number> = {};
    for (const x of suyos) for (const [k, v] of Object.entries(x.silos)) silos[k] = (silos[k] ?? 0) + v;
    return { ...t, silos, por_ubicar_kg: suyos.reduce((n, x) => n + x.por_ubicar_kg, 0) };
  });
}
