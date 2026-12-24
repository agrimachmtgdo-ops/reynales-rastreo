import { kgTexto } from './turnos.ts';

/** HIS-EXT solo por registro (turno_his_ext_ver): lo declarado, lo que falta declarar y la constancia. */
export interface HisExtTurno {
  aplica: boolean; silo?: string | null; saldo_kg?: number; registrado_kg?: number; pendiente_kg?: number; puede?: boolean;
  registros?: { id: string; kg: number; estimada: boolean; nota: string | null; registrado_en: string }[];
  confirmacion?: { nota: string | null; registrado_en: string; registrado_kg: number } | null;
}
export const METODOS_HIS = [
  { id: 'big_bags', nombre: 'Por big bags' }, { id: 'pesado', nombre: 'Pesada' }, { id: 'estimado', nombre: 'Estimada' },
] as const;

/** Estado en una línea: qué salió y qué falta decidir. Nunca presenta lo no declarado como cero. */
export function estadoHisExt(v: HisExtTurno): { tono: 'oro' | 'verde'; texto: string } {
  const reg = Number(v.registrado_kg ?? 0), pend = Number(v.pendiente_kg ?? 0);
  if (v.confirmacion) return { tono: 'verde', texto: reg > 0 ? `Confirmado: se usaron ${kgTexto(reg)}.` : 'Confirmado: no se usó HIS-EXT en este turno.' };
  if (pend > 0) return { tono: 'oro', texto: `${reg > 0 ? `Registrado ${kgTexto(reg)}. ` : ''}Por declarar: hasta ${kgTexto(pend)}. No se descuenta hasta que lo registre o confirme.` };
  return { tono: 'verde', texto: reg > 0 ? `Registrado ${kgTexto(reg)}. No queda más HIS-EXT disponible.` : 'No hay HIS-EXT disponible por declarar.' };
}
