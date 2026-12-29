import type { LoteHis } from './dictamenHis.ts';
import { kgTexto } from './turnos.ts';

/** Entrega sin la cantidad: quién la declara, hasta cuándo, por qué y quién lo autorizó. La aprobación sigue bloqueada. */
export interface ExcepcionHis { responsable: string; causa: string; plazo: string; autoriza: string; por: string | null; en: string; vencida: boolean }
export interface IncidenciaHis { id: string; nota: string; responsable: string | null; por: string | null; en: string; datos: { tipo: string; lote?: string; kg?: number; estado_lote?: string; dictamen?: LoteHis['dictamen']; turno_estado: string } }

/** HIS-EXT solo por registro (turno_his_ext_ver): lo declarado, lo que falta declarar y la constancia. */
export interface HisExtTurno {
  aplica: boolean; silo?: string | null; saldo_kg?: number; registrado_kg?: number; pendiente_kg?: number; puede?: boolean;
  registros?: { id: string; kg: number; estimada: boolean; nota: string | null; registrado_en: string }[];
  confirmacion?: { nota: string | null; registrado_en: string; registrado_kg: number } | null;
  /** Sin la migración 20280812000100 estos datos no vienen y no se muestran. */
  silos_soya?: string | null; usado?: LoteHis[]; fondo?: LoteHis[]; incidencias?: IncidenciaHis[]; entrega?: { falta: boolean; obligatoria: boolean; excepcion: ExcepcionHis | null };
}

/** Estado en una línea: qué salió y qué falta decidir. Nunca presenta lo no declarado como cero. */
export function estadoHisExt(v: HisExtTurno): { tono: 'oro' | 'verde'; texto: string } {
  const reg = Number(v.registrado_kg ?? 0), pend = Number(v.pendiente_kg ?? 0);
  if (v.confirmacion) return { tono: 'verde', texto: reg > 0 ? `Confirmado: se usaron ${kgTexto(reg)}.` : 'Confirmado: no se usó HIS-EXT en este turno.' };
  if (pend > 0) return { tono: 'oro', texto: `${reg > 0 ? `Registrado ${kgTexto(reg)}. ` : ''}Por declarar: hasta ${kgTexto(pend)}. No se descuenta hasta que lo registre o confirme.` };
  return { tono: 'verde', texto: reg > 0 ? `Registrado ${kgTexto(reg)}. No queda más HIS-EXT disponible.` : 'No hay HIS-EXT disponible por declarar.' };
}
export const TIPO_INCIDENCIA: Record<string, string> = { sin_dictamen: 'Se usó sin dictamen de Calidad', no_liberado: 'Se usó un lote sin liberar', cantidad: 'La cantidad no coincide', otro: 'Otra incidencia' };
/** Tope, usado y pendiente del turno frente al saldo que comparten todos. */
export function cuentaHisExt(v: HisExtTurno): { etiqueta: string; kg: number; nota: string }[] {
  // Con un conteo físico abierto los lotes llegan sin saldo: no se muestra el total.
  const comun = (v.fondo ?? []).some((l) => l.saldo_kg == null) ? [] : [{ etiqueta: 'Saldo compartido', kg: (v.fondo ?? []).reduce((s, l) => s + Number(l.saldo_kg), 0), nota: 'Uno solo para todos los turnos' }];
  return [
    ...comun,
    { etiqueta: 'Puede declarar', kg: Number(v.saldo_kg ?? 0), nota: 'Lo que ya estaba y sigue liberado' },
    { etiqueta: 'Usado en este turno', kg: Number(v.registrado_kg ?? 0), nota: v.confirmacion ? 'Confirmado' : 'Declarado hasta ahora' },
    { etiqueta: 'Por declarar', kg: Number(v.pendiente_kg ?? 0), nota: 'Hasta esta cantidad' },
  ];
}
