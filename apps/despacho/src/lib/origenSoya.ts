import { kgTexto } from './turnos.ts';

/** De qué silo sale la soya de un turno de harina (turno_origen_soya_ver). El operador confirma el silo; los kilos los calcula el sistema. */
export type EstadoSilo = 'habilitado' | 'excepcional' | 'agotado' | 'requiere_autorizacion' | 'por_autorizar' | 'incompatible' | 'no_habilitado' | 'retenido' | 'mezclado' | 'posterior' | 'vacio';
export interface SiloSoya {
  id: string; codigo: string; producto: string | null; estado: EstadoSilo; disponible_kg: number; saldo_kg: number; retenido_kg: number; posterior_kg: number; tope_kg: number | null; vence: string | null; actualizado_en: string | null;
  lotes: { lote: string; kg: number; recibido: string; calidad: string }[];
}
export interface TramoSoya {
  orden: number; fila: string | null; silo: string | null; producto: string | null; desde: string; hasta: string; parte_pct: number | null; kg: number; asignado_kg: number; falta_kg: number;
  lotes: { lote: string; antes_kg: number; kg: number; despues_kg: number }[];
}
export interface HistorialSilo {
  id: string; silo: string; silo_id: string; desde: string; hasta: string | null; motivo: string | null; nota: string | null; por: string | null; registrado_en: string; corrige: boolean;
  anulado_en: string | null; anulado_por: string | null; motivo_anulacion: string | null;
}
export interface ExcepcionSoya {
  id: string; silo: string; producto: string; kg_solicitado: number; motivo: string; estado: 'pedida' | 'autorizada' | 'rechazada'; kg_autorizado: number | null; vigente_hasta: string | null; pidio: string | null; decidio: string | null; nota: string | null;
  impacto: { existencia_kg?: number; queda_kg?: number; consumo_dia_kg?: number; dias_antes?: number | null; dias_despues?: number | null; lineas?: string | null };
}
export interface OrigenSoya {
  /** Hay un conteo físico abierto: los saldos no se muestran. */
  oculto?: boolean;
  aplica: boolean; activo?: boolean; abierto?: boolean; puede?: boolean; autoriza?: boolean; estado?: string; desde?: string; hasta?: string; huella?: string; ritmo_kg_h?: number | null;
  silo_actual?: string | null; silo_actual_id?: string | null; silo_linea?: string; sugerido_id?: string | null; silos?: SiloSoya[];
  reparto?: { total_kg: number; asignado_kg: number; falta_kg: number; sin_silo_kg: number; tramos: TramoSoya[]; dudas: string[] };
  aviso?: { silo: string; queda_kg: number; horas: number; necesita_kg: number; propuesta: { silo: string; kg: number }[]; sin_cubrir_kg: number } | null;
  historial?: HistorialSilo[]; excepciones?: ExcepcionSoya[]; incidencias?: { silo: string; kg: number; en: string }[];
  calculo?: {
    produccion_kg: number; ingredientes_kg: number; rendimiento_pct: number; materia_prima_kg: number; his_ext_kg: number; his_ext_pendiente_kg: number; soya_kg: number;
    mezcla: { rendimiento_pct: number; aprobado: boolean; mezcla_kg: number; en_proceso_inicial_kg: number | null; en_proceso_final_kg: number | null; soya_kg: number };
  };
}
export interface FilaAbastecimiento {
  evento_id: string; clase: 'materia_prima' | 'subproducto' | 'aditivo'; producto?: string; silo?: string; lote: string; kg: number; antes_kg?: number; despues_kg?: number; calculada: boolean; metodo?: string; hora: string; por?: string; proveedor?: string;
  bs_kg?: number; costo_estado?: 'validada' | 'propuesta' | 'sin_precio';
}
export interface Abastecimiento { ve_costo: boolean; filas: FilaAbastecimiento[] }

export const MOTIVOS_CAMBIO = { agotado: 'Silo agotado', materia_prima: 'Cambio de materia prima', calidad: 'Cambio de calidad', formulacion: 'Cambio de formulación autorizado', mantenimiento: 'Mantenimiento', decision: 'Decisión operativa', otro: 'Otro' } as const;
export const motivoTexto = (m: string | null) => (m === 'inicio' ? 'Al empezar' : m === 'correccion' ? 'Corrección' : m ? MOTIVOS_CAMBIO[m as keyof typeof MOTIVOS_CAMBIO] ?? m : 'Cambio');

const ESTADO: Record<EstadoSilo, { texto: string; clase: 'verde' | 'ambar' | 'gris' | 'rojo'; elegible: boolean }> = {
  habilitado: { texto: 'Disponible', clase: 'verde', elegible: true },
  excepcional: { texto: 'Autorizado para este turno', clase: 'ambar', elegible: true },
  agotado: { texto: 'Sin saldo en libros', clase: 'ambar', elegible: true },
  requiere_autorizacion: { texto: 'Pide autorización', clase: 'gris', elegible: false },
  por_autorizar: { texto: 'Esperando a Gerencia', clase: 'ambar', elegible: false },
  incompatible: { texto: 'No sirve para harina', clase: 'gris', elegible: false },
  no_habilitado: { texto: 'No habilitado', clase: 'gris', elegible: false },
  retenido: { texto: 'Sin liberar por Calidad', clase: 'rojo', elegible: false },
  mezclado: { texto: 'Más de un producto', clase: 'rojo', elegible: false },
  posterior: { texto: 'Recibida después', clase: 'gris', elegible: false },
  vacio: { texto: 'Vacío', clase: 'gris', elegible: false },
};
export const estadoSilo = (s: Pick<SiloSoya, 'estado'>) => ESTADO[s.estado] ?? ESTADO.no_habilitado;
export const calidadSilo = (s: SiloSoya) => (s.saldo_kg <= 0 ? 'Sin lotes' : s.retenido_kg > 0 ? `${kgTexto(Number(s.retenido_kg))} sin liberar` : 'Todo liberado');

/** Lo primero que se lee: qué silo alimenta y si falta algo. */
export function estadoOrigen(v: OrigenSoya): { tono: 'rojo' | 'oro' | 'verde'; texto: string } {
  const r = v.reparto;
  const falta = Number(r?.falta_kg ?? 0), sin = Number(r?.sin_silo_kg ?? 0);
  const vigentes = (v.historial ?? []).filter((h) => !h.anulado_en);
  if (!vigentes.length) return { tono: 'rojo', texto: v.abierto ? 'Confirme qué silo está alimentando la línea.' : 'Falta confirmar de qué silo salió la soya.' };
  if (sin > 0) return { tono: 'rojo', texto: `${kgTexto(sin)} de soya no tienen silo: hay un rato del turno sin confirmar.` };
  if (falta > 0) {
    const silos = [...new Set((r?.tramos ?? []).filter((t) => t.falta_kg > 0).map((t) => t.silo))].join(' y ');
    return { tono: 'oro', texto: `${silos} no tenía ${kgTexto(falta)} de los que se usaron. Queda como diferencia de inventario; no se descuenta de otro silo.` };
  }
  const usados = [...new Set((r?.tramos ?? []).filter((t) => t.silo).map((t) => t.silo))];
  return { tono: 'verde', texto: v.abierto ? `${v.silo_actual} alimenta la línea.` : `La soya salió de ${usados.join(' y ')}.` };
}
/** «SI-01 alcanza para 2,9 horas más…». Es una propuesta: nada cambia hasta que el operador confirma el cambio. */
export function textoAviso(a: NonNullable<OrigenSoya['aviso']>, abierto: boolean): { titulo: string; detalle: string } {
  const h = Number(a.horas).toLocaleString('es-BO', { maximumFractionDigits: 1 });
  const p = a.propuesta.map((x) => `${x.silo}, ${kgTexto(Number(x.kg))}`).join('; ');
  return {
    titulo: !abierto ? `${a.silo} no alcanzó para el turno.` : a.queda_kg > 0 ? `${a.silo} alcanza para ${h} horas más.` : `${a.silo} ya no tiene saldo en libros.`,
    detalle: `${abierto ? `Para terminar el turno hacen falta cerca de ${kgTexto(Number(a.necesita_kg))}` : `Faltan ${kgTexto(Number(a.necesita_kg))}`}.${p ? ` Reparto posible: ${p}.` : ''}${Number(a.sin_cubrir_kg) > 0 ? ` Quedarían ${kgTexto(Number(a.sin_cubrir_kg))} sin cubrir.` : ''} Solo cuenta si de verdad cambió de silo y lo confirma.`,
  };
}
/** Durante un conteo ciego: los mismos silos y tramos, sin saldos, faltantes ni avisos que dejen deducirlos. */
export const sinSaldos = (v: OrigenSoya): OrigenSoya => ({
  ...v, oculto: true, aviso: null, incidencias: [],
  silos: v.silos?.map((s) => ({ ...s, estado: s.estado === 'agotado' ? 'habilitado' as const : s.estado, disponible_kg: 0, saldo_kg: 0, retenido_kg: 0, posterior_kg: 0, lotes: [] })),
  reparto: v.reparto && { ...v.reparto, falta_kg: 0, dudas: [], tramos: v.reparto.tramos.map((t) => ({ ...t, falta_kg: 0, lotes: [] })) },
});
/** Kilos por clase. Lo pendiente se suma aparte: nunca pasa a cero ni a un silo. */
export function subtotales(filas: FilaAbastecimiento[], v: OrigenSoya | null, pendienteHisKg: number) {
  const s = (c: FilaAbastecimiento['clase']) => Math.round(filas.filter((f) => f.clase === c).reduce((t, f) => t + Number(f.kg), 0) * 10) / 10;
  const soya = s('materia_prima'), his = s('subproducto'), ingredientes = s('aditivo');
  const soyaTotal = Number(v?.reparto?.total_kg ?? soya);
  const sinSoya = Math.max(0, Math.round((soyaTotal - soya) * 10) / 10);
  const pendiente = Math.round((sinSoya + pendienteHisKg) * 10) / 10;
  return { soya, his, ingredientes, pendiente, descontada: Math.round((soya + his + ingredientes) * 10) / 10, requerida: Math.round((soya + his + ingredientes + pendiente) * 10) / 10 };
}
/** Lee el formulario del silo. Al operador no se le piden kilos. */
export function leerCambio(d: { silo: string; hora: string; motivo: string; nota: string }, cambio: boolean): { ok: true } | { ok: false; mensaje: string; campo: string } {
  if (!d.silo) return { ok: false, mensaje: 'Elija el silo que alimenta la línea.', campo: 'silo' };
  if (d.hora && !/^([01]?\d|2[0-3]):[0-5]\d$/.test(d.hora)) return { ok: false, mensaje: 'Escriba la hora como 09:15.', campo: 'hora' };
  if (!cambio) return { ok: true };
  if (!d.hora) return { ok: false, mensaje: 'Escriba a qué hora se cambió de silo.', campo: 'hora' };
  if (!(d.motivo in MOTIVOS_CAMBIO)) return { ok: false, mensaje: 'Elija el motivo del cambio.', campo: 'motivo' };
  if (d.motivo === 'otro' && d.nota.trim().length < 5) return { ok: false, mensaje: 'Escriba cuál fue el motivo.', campo: 'nota' };
  return { ok: true };
}
