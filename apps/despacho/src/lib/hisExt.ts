import type { LoteHis } from './dictamenHis.ts';
import { kgTexto } from './turnos.ts';

/** Entrega sin la cantidad. La pide quien entrega y la autoriza otra persona de Producción o Gerencia, con su cuenta. Solo «vigente» deja entregar; la aprobación sigue bloqueada. */
export interface ExcepcionHis {
  id: string; responsable: string; causa: string; plazo: string; por: string | null; en: string; estado: 'solicitada' | 'autorizada' | 'rechazada' | 'vencida'; vigente: boolean; vencida: boolean;
  autoriza: string | null; autoriza_en: string | null; respuesta: string | null;
}
/** Solicitud que espera respuesta (his_ext_excepciones_pendientes). «puede»: quien mira no la pidió ni registró el turno. */
export interface ExcepcionPendiente { turno_id: string; fecha: string; linea: string; turno: string | null; estado_turno: string; excepcion: ExcepcionHis; puede: boolean }
export interface IncidenciaHis { id: string; nota: string; responsable: string | null; por: string | null; en: string; datos: { tipo: string; lote?: string; kg?: number; estado_lote?: string; dictamen?: LoteHis['dictamen']; turno_estado: string; /** Fue la respuesta del turno a si se usó HIS-EXT. */ declara?: boolean } }

/** Ingreso que se guardó después del cierre del turno: no se declara hasta que otra persona respalde a qué hora entró. */
export interface IngresoTardio { movimiento_id: string; lote: string; silo: string; kg: number | null; guardado_en: string; por: string | null; producido: string }
export interface RespaldoHis {
  id: string; lote: string; silo: string; kg: number | null; hora_efectiva: string; guardado_en: string; documento: string; motivo: string; por: string | null; en: string;
  anulado_en: string | null; anulado_por: string | null; motivo_anulacion: string | null;
}
export interface RespaldosHis { aplica: boolean; cierre?: string | null; /** Puede dar el respaldo de este turno. */ puede?: boolean; /** Es de Producción o Gerencia. */ autoriza?: boolean; tardios?: IngresoTardio[]; respaldos?: RespaldoHis[] }

/** HIS-EXT solo por registro (turno_his_ext_ver): lo declarado, lo que falta declarar y la constancia. */
export interface HisExtTurno {
  aplica: boolean; silo?: string | null; saldo_kg?: number; registrado_kg?: number; pendiente_kg?: number; puede?: boolean;
  registros?: { id: string; kg: number; estimada: boolean; nota: string | null; registrado_en: string }[];
  confirmacion?: { nota: string | null; registrado_en: string; registrado_kg: number } | null;
  /** Sin la migración 20280812000100 estos datos no vienen y no se muestran. */
  silos_soya?: string | null; usado?: LoteHis[]; fondo?: LoteHis[]; incidencias?: IncidenciaHis[]; /** Quien mira dictamina en Calidad. */ dictamina?: boolean;
  /** Sin la migración 20280819000100 no viene. */ respaldo?: RespaldosHis;
  entrega?: { falta: boolean; /** Nadie dijo si se usó, haya o no saldo. */ sin_declarar: boolean; autoriza: boolean; tope_h: number; obligatoria: boolean; excepcion: ExcepcionHis | null };
}

/** Estado en una línea: qué salió y qué falta decidir. Nunca presenta lo no declarado como cero. */
export function estadoHisExt(v: HisExtTurno): { tono: 'oro' | 'verde'; texto: string } {
  const reg = Number(v.registrado_kg ?? 0), pend = Number(v.pendiente_kg ?? 0);
  if (v.confirmacion) return { tono: 'verde', texto: reg > 0 ? `Confirmado: se usaron ${kgTexto(reg)}.` : 'Confirmado: no se usó HIS-EXT en este turno.' };
  if (pend > 0) return { tono: 'oro', texto: `${reg > 0 ? `Registrado ${kgTexto(reg)}. ` : ''}Por declarar: hasta ${kgTexto(pend)}. No se descuenta hasta que lo registre o confirme.` };
  if ((v.incidencias ?? []).some((i) => i.datos.declara)) return { tono: 'oro', texto: 'Declarado con una incidencia: no se descontó ningún kilo.' };
  if (v.entrega?.sin_declarar) return { tono: 'oro', texto: 'Falta decir si se usó HIS-EXT. En libros no hay saldo, pero eso no lo responde.' };
  return { tono: 'verde', texto: reg > 0 ? `Registrado ${kgTexto(reg)}. No queda más HIS-EXT disponible.` : 'No hay HIS-EXT disponible por declarar.' };
}
export const TIPO_INCIDENCIA: Record<string, string> = { sin_dictamen: 'Se usó sin dictamen de Calidad', no_liberado: 'Se usó un lote sin liberar', sin_saldo: 'Se usó y no figura en libros', cantidad: 'La cantidad no coincide', otro: 'Otra incidencia' };
/** El estado de la excepción en una frase, para planta y para quien revisa. */
export function textoExcepcionHis(x: ExcepcionHis, fecha: (iso: string) => string): { tono: 'rojo' | 'oro'; titulo: string; detalle: string } {
  const lo = `Lo declara ${x.responsable}.`;
  if (x.estado === 'autorizada') return { tono: 'oro', titulo: `Puede entregar hasta el ${fecha(x.plazo)}.`, detalle: `${lo} Autorizó ${x.autoriza ?? 'Producción'}. El turno no se aprueba hasta declararlo.` };
  if (x.estado === 'solicitada') return { tono: 'oro', titulo: 'La excepción espera autorización.', detalle: `${lo} Todavía no permite entregar: la autoriza otra persona de Producción o Gerencia, con su cuenta.` };
  if (x.estado === 'rechazada') return { tono: 'rojo', titulo: 'La excepción no se autorizó.', detalle: `${x.autoriza ?? 'Producción'}: «${x.respuesta ?? ''}»` };
  return { tono: 'rojo', titulo: `${x.autoriza ? 'La excepción' : 'La solicitud'} venció el ${fecha(x.plazo)}.`, detalle: `${lo} Ya no permite entregar.` };
}
/** Tope, usado y pendiente del turno frente al saldo que comparten todos. */
export function cuentaHisExt(v: HisExtTurno): { etiqueta: string; kg: number; nota: string }[] {
  // Con un conteo físico abierto los lotes llegan sin saldo: aquí no se muestra ninguno.
  if ((v.fondo ?? []).some((l) => l.saldo_kg == null)) return [];
  return [
    { etiqueta: 'Saldo compartido', kg: (v.fondo ?? []).reduce((s, l) => s + Number(l.saldo_kg), 0), nota: 'Uno solo para todos los turnos' },
    { etiqueta: 'Puede declarar', kg: Number(v.saldo_kg ?? 0), nota: 'Lo que ya estaba y sigue liberado' },
    { etiqueta: 'Usado en este turno', kg: Number(v.registrado_kg ?? 0), nota: v.confirmacion ? 'Confirmado' : 'Declarado hasta ahora' },
    { etiqueta: 'Por declarar', kg: Number(v.pendiente_kg ?? 0), nota: 'Hasta esta cantidad' },
  ];
}
/** Qué falta para usar lo que se guardó tarde. Null: no hay nada pendiente. */
export function avisoRespaldo(r: RespaldosHis | null | undefined): string | null {
  const n = r?.tardios?.length ?? 0;
  if (!r?.aplica || !n) return null;
  return `${n === 1 ? 'Un ingreso se guardó' : `${n} ingresos se guardaron`} después del cierre y no se ${n === 1 ? 'puede' : 'pueden'} declarar sin respaldo. ${r.puede ? 'Escriba la hora en que entró al silo, el documento y el motivo.' : r.autoriza ? 'Usted registró este turno: lo da otra persona de Producción o Gerencia.' : 'Lo da una persona de Producción o Gerencia que no haya registrado el turno.'}`;
}
