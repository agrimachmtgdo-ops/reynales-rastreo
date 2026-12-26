/**
 * Operación de turno (etapa 02): lo que devuelve la base (op_turno_ver, op_turno_mezcla, op_turno_controles) y los cálculos
 * de la pantalla. Aquí nada mueve existencias: las horas salen de la marcha anotada y nunca del tiempo que lleva abierto el turno.
 */
import { horaLaPaz } from './turnoPlanta.ts';

export type AccionMarcha = 'inicio' | 'continua' | 'parada' | 'reanudacion' | 'fin' | 'entrega';
export type ParadaTipo = 'planificada' | 'no_planificada' | 'externa';
export interface Marcha {
  uid: string; equipo_id: string; equipo: string; accion: AccionMarcha; ocurrido_en: string; motivo: string | null; motivo_id: string | null; parada_tipo: ParadaTipo | null; nota: string | null;
  corrige_uid: string | null; antes_en: string | null; antes_accion: AccionMarcha | null; justificacion: string | null; registrado_en: string; por: string | null;
  anulado_en: string | null; anulado_por: string | null; motivo_anulacion: string | null;
}
export interface EquipoOp { id: string; nombre: string; capacidad_kg_h: number | null; medidor_energia: boolean; recibida_en: string | null }
export type MetodoProceso = 'sin_medir' | 'medido' | 'estimado' | 'vacio';
export type Momento = 'apertura' | 'cierre';
export interface Declarado { uid: string; metodo: MetodoProceso; kg: number | null; fundamento: string | null; ocurrido_en: string; registrado_en: string; por: string | null }
export interface Heredado { kg: number | null; metodo: MetodoProceso | null; fundamento: string | null; ocurrido_en: string | null; turno_id: string; turno: string; jefe: string | null }
export interface EtapaOp { id: string; nombre: string; heredado: Heredado | null; declarado: Partial<Record<Momento, Declarado>> }
export interface ControlOp {
  id: string; nombre: string; equipo: string | null; unidad: string; instrumento: string; procedimiento: string; frecuencia_min: number | null; minimo: number | null; maximo: number | null; energia: boolean; vigente_desde: string;
}
export interface LecturaOp {
  uid: string; control_id: string; nombre: string; equipo: string | null; unidad: string; instrumento: string; valor: number; minimo: number | null; maximo: number | null; fuera: boolean; nota: string | null;
  ocurrido_en: string; registrado_en: string; por: string | null; anulado_en: string | null; motivo_anulacion: string | null;
}
export type PuntoApertura = 'limpieza' | 'seguridad' | 'epp' | 'equipos' | 'insumos';
export interface ListaApertura { uid: string; puntos: Record<PuntoApertura, { estado: 'conforme' | 'observado'; nota: string | null }>; observaciones: string | null; ocurrido_en: string; registrado_en: string; por: string | null }
export type Asunto = 'pesaje' | 'diferencia' | 'mantenimiento' | 'incidencia' | 'calidad' | 'novedad' | 'relevo';
export interface EvidenciaOp { uid: string; referencia_uid: string | null; asunto: Asunto; nota: string | null; tomado_en: string; por: string | null; confirmada: boolean }
export type PuntoEntrega = 'equipos' | 'materiales' | 'silos' | 'transito' | 'calidad' | 'mantenimiento';
export interface Continuidad {
  turno_id: string; motivo: string; desde: string; registrado_en: string; por: string | null; ratificado_en: string | null; ratifico: string | null; ratificado_conforme: boolean | null; ratificado_nota: string | null; puede_ratificar: boolean;
}
export interface Relevo {
  id: string; turno_id: string; estado_linea: Record<PuntoEntrega, string>; tareas: { texto: string; responsable: string }[]; entrego_id: string; entrego: string; hora_entrega: string; entregado_en: string;
  recibio: string | null; recibido_en: string | null; conforme: boolean | null; observacion: string | null; continuidad: Continuidad | null;
}
export interface TurnoOp {
  activo: true; ahora: string; inicio: string; fin: string; puede: boolean; equipos: EquipoOp[]; marcha: Marcha[]; etapas: EtapaOp[]; controles: ControlOp[]; lecturas: LecturaOp[];
  lista: ListaApertura | null; evidencias: EvidenciaOp[]; relevo: Relevo | null; relevo_anterior: Relevo | null;
}
export interface RegistroMezcla {
  uid: string; hora: string; registrado_en: string; ingrediente: string; clase: string | null; ubicacion: string | null; lotes: string[]; kg: number; metodo: string | null; unidades: number | null; peso_unidad_kg: number | null;
  fundamento: string | null; responsable: string | null; registro: string | null; nota: string | null; formula: string | null;
}
export interface Mezcla {
  activo: true; registros: RegistroMezcla[]; incorporado_kg: number; soya_calculada_kg: number | null; his_ext_pendiente_kg: number | null; mezcla_kg: number | null; suficiente: boolean;
  formula: { version_id: string; codigo: string; nombre: string; version: number; vigente_desde: string; tolerancia_pts: number; elegida: boolean } | null;
  proporciones: { ingrediente: string; kg: number; registros: number; pct: number | null; formula_pct: number | null; desviacion_pts: number | null; fuera: boolean }[];
}
export type Nivel = 'A' | 'B' | 'C';
export interface ControlTurno {
  clave: string; nivel: Nivel; ok: boolean; titulo: string; texto: string; donde: string; justificable?: boolean; justificacion?: { motivo: string; por: string | null; en: string } | null;
}
export interface ControlesOp {
  activo: true; impide_cierre: boolean; impide_aprobacion: boolean; puede_justificar: boolean; puede_descartar: boolean; items: ControlTurno[];
  colas: { dispositivo: string; pendientes: number; informado_en: string; por: string | null; descartado_motivo: string | null }[];
}
export interface MovimientosOp {
  visible: boolean; motivo?: 'permiso' | 'conteo'; anulados_sin_devolver?: number;
  conciliacion?: { tipo: string; clase: string | null; calculado: boolean; registros: number; registrado_kg: number; movido_kg: number; diferencia_kg: number }[];
  lotes?: { lote: string; silo: string | null; producto: string; estado: string; antes_kg: number; aplicado_kg: number; saldo_kg: number }[];
}
export interface LineaAhora {
  linea_id: string; linea: string; estimada: boolean; turno_id: string | null; turno: string | null; jefe: string | null; inicio: string | null; fin: string | null; abierto_en: string | null; ultimo_registro: string | null;
  maquinas: { nombre: string; estado: EstadoMaquina; desde: string | null; motivo: string | null }[]; parada_linea: { desde: string; motivo: string | null } | null;
  sin_ratificar: number; por_ratificar: { relevo_id: string; turno_id: string; jefe: string; motivo: string; desde: string; registrado_en: string; por: string | null; puede: boolean }[];
  recepcion_pendiente: { turno_id: string; entrego: string; hora_entrega: string; entregado_en: string } | null;
}

export const ACCION: Record<AccionMarcha, string> = { inicio: 'Inicio', continua: 'Continúa del turno anterior', parada: 'Parada', reanudacion: 'Reanudación', fin: 'Fin', entrega: 'Entregada en marcha' };
export const PARADA_TIPO: Record<ParadaTipo, string> = { planificada: 'Planificada', no_planificada: 'No planificada', externa: 'Externa' };
export const METODO_PROCESO: Record<MetodoProceso, string> = { sin_medir: 'Sin medir', medido: 'Medido', estimado: 'Estimado con fundamento', vacio: 'Vacío confirmado' };
export const METODO_CONSUMO: Record<string, string> = { pesado: 'Pesado', sacos: 'Por sacos', big_bags: 'Por big bags', estimado: 'Estimado', sin_respaldo: 'Sin respaldo', baldes: 'Por baldes' };
export const PUNTOS_APERTURA: Record<PuntoApertura, string> = { limpieza: 'Limpieza del área', seguridad: 'Guardas y paradas de emergencia', epp: 'Equipo de protección personal', equipos: 'Estado de los equipos', insumos: 'Insumos y materia prima' };
export const PUNTOS_ENTREGA: Record<PuntoEntrega, string> = { equipos: 'Equipos', materiales: 'Materiales e ingredientes', silos: 'Silos', transito: 'Producto en tránsito', calidad: 'Calidad', mantenimiento: 'Mantenimiento' };
export const ASUNTOS: Record<Asunto, string> = { pesaje: 'Pesaje', diferencia: 'Diferencia', mantenimiento: 'Mantenimiento', incidencia: 'Incidencia', calidad: 'Calidad', novedad: 'Novedad', relevo: 'Entrega de turno' };
export const NIVELES: Record<Nivel, { titulo: string; ayuda: string }> = {
  B: { titulo: 'Impide el cierre definitivo', ayuda: 'Corríjalo antes de cerrar. Mientras tanto puede seguir registrando y documentar la entrega.' },
  C: { titulo: 'Impide la aprobación', ayuda: 'El turno se puede cerrar, pero Producción no lo aprueba hasta resolverlo.' },
  A: { titulo: 'Advertencia', ayuda: 'Queda a la vista. No impide cerrar ni aprobar.' },
};

const activas = (marcha: Marcha[], equipoId: string) =>
  marcha.filter((m) => m.equipo_id === equipoId && !m.anulado_en).sort((a, b) => Date.parse(a.ocurrido_en) - Date.parse(b.ocurrido_en));
const ANDA = new Set<AccionMarcha>(['inicio', 'continua', 'reanudacion']);

export interface Tramo { desde: number; hasta: number; abierto: boolean; marcha: boolean }
/** Tramos en marcha y parados de una máquina. El último queda abierto hasta `hasta` (ahora, o el cierre del turno). */
export function tramosDe(marcha: Marcha[], equipoId: string, hasta: number): Tramo[] {
  const m = activas(marcha, equipoId), t: Tramo[] = [];
  m.forEach((x, i) => {
    if (x.accion === 'fin' || x.accion === 'entrega') return;
    const sig = m[i + 1], desde = Date.parse(x.ocurrido_en);
    t.push({ desde, hasta: sig ? Date.parse(sig.ocurrido_en) : Math.max(desde, hasta), abierto: !sig, marcha: ANDA.has(x.accion) });
  });
  return t;
}
const minutos = (t: Tramo[]) => t.reduce((s, x) => s + (x.hasta - x.desde) / 60_000, 0);
/** Minutos de marcha y de parada anotados. null: la máquina no tiene ningún registro (no es cero). */
export function minutosDe(marcha: Marcha[], equipoId: string, hasta: number): { marcha: number; parada: number } | null {
  const t = tramosDe(marcha, equipoId, hasta);
  return t.length ? { marcha: Math.round(minutos(t.filter((x) => x.marcha))), parada: Math.round(minutos(t.filter((x) => !x.marcha))) } : null;
}

export type EstadoMaquina = 'marcha' | 'parada' | 'terminada' | 'desconocido';
export const ESTADO_MAQUINA: Record<EstadoMaquina, { texto: string; clase: string }> = {
  marcha: { texto: 'En marcha', clase: 'verde' }, parada: { texto: 'Parada', clase: 'rojo' }, terminada: { texto: 'Terminó', clase: 'gris' }, desconocido: { texto: 'Sin registro', clase: 'gris' },
};
export function estadoMaquina(marcha: Marcha[], equipoId: string): { estado: EstadoMaquina; ultimo: Marcha | null } {
  const u = activas(marcha, equipoId).at(-1) ?? null;
  return { ultimo: u, estado: !u ? 'desconocido' : ANDA.has(u.accion) ? 'marcha' : u.accion === 'parada' ? 'parada' : 'terminada' };
}
/** Lo único que se puede anotar ahora en una máquina: la base rechaza lo demás. */
export function accionesPosibles(estado: EstadoMaquina, recibida: boolean, ultimo: AccionMarcha | null): AccionMarcha[] {
  if (estado === 'desconocido') return recibida ? ['continua', 'inicio'] : ['inicio', 'continua'];
  if (estado === 'marcha') return ['parada', 'fin'];
  if (estado === 'parada') return ['reanudacion', 'fin'];
  return ultimo === 'entrega' ? [] : ['inicio'];
}

/** Ratos en que todas las máquinas estuvieron paradas a la vez (desde `minimo` minutos). No duplica la parada de la línea. */
export function lineaDetenida(marcha: Marcha[], equipos: { id: string }[], hasta: number, minimo = 10): { desde: number; hasta: number; abierto: boolean }[] {
  if (!equipos.length) return [];
  let r: { desde: number; hasta: number; abierto: boolean }[] | null = null;
  for (const e of equipos) {
    const p = tramosDe(marcha, e.id, hasta).filter((x) => !x.marcha).map(({ desde, hasta: h, abierto }) => ({ desde, hasta: h, abierto }));
    r = r === null ? p : r.flatMap((a) => p.flatMap((b) => {
      const desde = Math.max(a.desde, b.desde), h = Math.min(a.hasta, b.hasta);
      return h > desde ? [{ desde, hasta: h, abierto: a.abierto && b.abierto }] : [];
    }));
  }
  return (r ?? []).filter((x) => x.hasta - x.desde >= minimo * 60_000);
}
/** Ratos de línea detenida que no tienen una parada de línea registrada: el jefe la registra una sola vez, en su lugar de siempre. */
export function detenidaSinRegistro(detenida: { desde: number; hasta: number; abierto: boolean }[], paradas: { inicio: string; fin: string | null }[], ahora: number) {
  return detenida.filter((d) => !paradas.some((p) => Date.parse(p.inicio) < d.hasta && (p.fin ? Date.parse(p.fin) : ahora) > d.desde));
}

/**
 * Producción estimada solo con horas declaradas: Σ horas de marcha × capacidad × factor. Si a una máquina le falta su marcha
 * o su capacidad no se calcula nada, para no presentar una parte como si fuera el total.
 */
export function estimarProduccion(equipos: EquipoOp[], marcha: Marcha[], factor: number | null, hasta: number): { kg: number | null; falta: string | null } {
  if (!equipos.length || !factor || !(factor > 0)) return { kg: null, falta: 'Falta la capacidad de la línea' };
  const sin = equipos.filter((e) => !minutosDe(marcha, e.id, hasta)), sinCap = equipos.filter((e) => !(Number(e.capacidad_kg_h) > 0));
  if (sin.length) return { kg: null, falta: `Falta anotar la marcha de ${sin.map((e) => e.nombre).join(' y ')}` };
  if (sinCap.length) return { kg: null, falta: `Falta la capacidad de ${sinCap.map((e) => e.nombre).join(' y ')}` };
  return { kg: Math.round(equipos.reduce((s, e) => s + (minutosDe(marcha, e.id, hasta)!.marcha / 60) * Number(e.capacidad_kg_h) * factor, 0)), falta: null };
}
/** Horas para el cierre, con dos decimales; solo si la marcha de la máquina quedó cerrada o sigue en marcha hasta ahora. */
export function relojParaCierre(marcha: Marcha[], equipoId: string, hasta: number): { horas: number; arranque: string; parada: string } | null {
  const minuto = (x: number) => Math.floor(x / 60_000) * 60_000;
  const t = tramosDe(marcha, equipoId, minuto(hasta)).filter((x) => x.marcha);
  if (!t.length) return null;
  const desde = minuto(t[0]!.desde), fin = Math.max(desde, minuto(t.at(-1)!.hasta));
  // Hacia abajo: las horas nunca pasan de lo que hay entre el arranque y la parada.
  const horas = Math.floor(t.reduce((s, x) => s + Math.max(0, minuto(x.hasta) - minuto(x.desde)), 0) / 36_000) / 100;
  return { horas, arranque: horaLaPaz(new Date(desde).toISOString()), parada: horaLaPaz(new Date(fin).toISOString()) };
}
export const duracion = (min: number) => { const m = Math.max(0, Math.round(min)); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}`; };

/** Texto de lo que dejó el turno anterior, con su procedencia. */
export function textoHeredado(h: Heredado | null): string {
  if (!h) return 'El turno anterior no dejó una cantidad anotada';
  const cuanto = h.metodo === 'vacio' ? 'Vacío confirmado' : h.kg == null ? 'Sin medir' : `${Number(h.kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg${h.metodo ? `, ${METODO_PROCESO[h.metodo].toLowerCase()}` : ''}`;
  return `${cuanto} · ${h.turno}${h.jefe ? `, ${h.jefe}` : ''}`;
}

/** Lo que todavía falta, primero lo que impide el cierre. Una justificación aceptada resuelve el control. */
export const resuelto = (c: ControlTurno) => c.ok || !!c.justificacion;
export function agruparControles(items: ControlTurno[]): { nivel: Nivel; items: ControlTurno[]; faltan: number }[] {
  return (['B', 'C', 'A'] as const).map((nivel) => {
    const x = items.filter((c) => c.nivel === nivel).sort((a, b) => Number(resuelto(a)) - Number(resuelto(b)));
    return { nivel, items: x, faltan: x.filter((c) => !resuelto(c)).length };
  });
}
/** A dónde lleva cada control: una pestaña con su sección, u otra pantalla. */
export function destinoDe(c: Pick<ControlTurno, 'clave' | 'donde'>, turno: { id: string; linea_id: string; fecha: string }, veFicha: boolean): { pestana: Pestana; seccion: string } | { href: string } | null {
  switch (c.donde) {
    case 'cerrar': return { href: `/planta/${turno.id}/cerrar` };
    case 'relevo': return { pestana: 'entregar', seccion: 'ot-relevo' };
    case 'pendientes': return { pestana: 'operacion', seccion: 'ot-pendientes' };
    case 'soya': case 'consumo': return { pestana: 'operacion', seccion: 'ot-mezcla' };
    case 'proceso': return { pestana: 'operacion', seccion: 'ot-proceso' };
    case 'apertura': return { pestana: 'operacion', seccion: 'ot-apertura' };
    case 'maquinas': return { pestana: 'operacion', seccion: 'ot-maquinas' };
    case 'controles': return { pestana: 'operacion', seccion: 'ot-controles' };
    case 'evidencia': return { pestana: 'entregar', seccion: 'ot-fotos' };
    case 'dia': return { href: `/produccion/turnos/cierre?linea=${turno.linea_id}&fecha=${turno.fecha}` };
    case 'revision': return c.clave === 'his_ext_pendiente' ? { pestana: 'operacion', seccion: 'ot-mezcla' } : veFicha ? { href: `/produccion/turnos/${turno.id}` } : null;
    default: return null;
  }
}
export type Pestana = 'operacion' | 'bitacora' | 'entregar';

/** Controles de proceso previstos por Gerencia. Sin límites ni frecuencias: los aprueban Producción y Calidad. */
export const PLANTILLAS_CONTROL: { nombre: string; unidad: string; energia?: boolean }[] = [
  { nombre: 'Temperatura de extrusión', unidad: '°C' }, { nombre: 'Corriente del motor', unidad: 'A' }, { nombre: 'Humedad de proceso', unidad: '%' }, { nombre: 'Energía del medidor', unidad: 'kWh', energia: true },
  { nombre: 'Productividad', unidad: 'kg/h' }, { nombre: 'Temperatura de enfriamiento', unidad: '°C' }, { nombre: 'Peso de saco', unidad: 'kg' },
];
export function rangoTexto(c: { minimo: number | null; maximo: number | null; unidad: string }): string {
  const n = (x: number) => Number(x).toLocaleString('es-BO', { maximumFractionDigits: 2 });
  if (c.minimo != null && c.maximo != null) return `${n(c.minimo)} a ${n(c.maximo)} ${c.unidad}`;
  if (c.minimo != null) return `desde ${n(c.minimo)} ${c.unidad}`;
  if (c.maximo != null) return `hasta ${n(c.maximo)} ${c.unidad}`;
  return 'sin límite aprobado';
}
/** Siguiente lectura según la frecuencia aprobada. Sin frecuencia no se inventa un vencimiento. */
export function proximaLectura(c: ControlOp, lecturas: LecturaOp[], desde: string, ahora: number): { en: number; vencida: boolean } | null {
  if (!c.frecuencia_min) return null;
  const u = lecturas.filter((l) => l.control_id === c.id && !l.anulado_en).map((l) => Date.parse(l.ocurrido_en)).sort((a, b) => b - a)[0];
  const en = Math.max(u ?? 0, u ? 0 : Math.max(Date.parse(desde), Date.parse(c.vigente_desde))) + c.frecuencia_min * 60_000;
  return { en, vencida: en < ahora };
}

/** Consumo de un ingrediente: lo que se escribe, antes de guardarlo. Mismas reglas que la base. */
export function leerIngrediente(d: { kg: number | null; metodo: string; unidades: number | null; peso: number | null; fundamento: string; silo: string }): { ok: true; kg: number; metodo: Record<string, unknown> } | { ok: false; mensaje: string; campo: string } {
  if (!d.silo) return { ok: false, mensaje: 'Elija el ingrediente y de dónde sale.', campo: 'silo' };
  if (!(d.metodo in METODO_CONSUMO) || d.metodo === 'baldes') return { ok: false, mensaje: 'Elija cómo se conoce la cantidad.', campo: 'metodo' };
  const f = d.fundamento.trim();
  if (d.metodo === 'sacos' || d.metodo === 'big_bags') {
    if (!(Number(d.unidades) > 0) || !(Number(d.peso) > 0)) return { ok: false, mensaje: `Escriba cuántos ${d.metodo === 'sacos' ? 'sacos' : 'big bags'} fueron y cuánto pesa cada uno.`, campo: 'unidades' };
    return { ok: true, kg: Math.round(Number(d.unidades) * Number(d.peso) * 10) / 10, metodo: { metodo: d.metodo, unidades: d.unidades, peso_unidad_kg: d.peso, fundamento: f.length >= 3 ? f : null } };
  }
  if (!(Number(d.kg) > 0)) return { ok: false, mensaje: 'Escriba los kilos.', campo: 'kg' };
  if ((d.metodo === 'estimado' || d.metodo === 'sin_respaldo') && f.length < 10) return { ok: false, mensaje: d.metodo === 'estimado' ? 'Escriba en qué se basa la estimación (al menos 10 letras).' : 'Escriba qué se buscó y por qué no hay respaldo (al menos 10 letras).', campo: 'fundamento' };
  return { ok: true, kg: Math.round(Number(d.kg) * 10) / 10, metodo: { metodo: d.metodo, fundamento: f.length >= 3 ? f : null } };
}

/** Muestra de sacos: dispersión y diferencia con el peso nominal. La tolerancia la aprueba Calidad; aquí no se juzga. */
export function resumenMuestra(pesos: number[], nominal: number | null): { n: number; promedio: number; desviacion: number | null; minimo: number; maximo: number; diferencia: number | null } | null {
  const p = pesos.filter((x) => Number.isFinite(x) && x > 0);
  if (!p.length) return null;
  const promedio = p.reduce((s, x) => s + x, 0) / p.length;
  return {
    n: p.length, promedio, minimo: Math.min(...p), maximo: Math.max(...p), diferencia: nominal && nominal > 0 ? promedio - nominal : null,
    desviacion: p.length > 1 ? Math.sqrt(p.reduce((s, x) => s + (x - promedio) ** 2, 0) / (p.length - 1)) : null,
  };
}

/** Silos de los que puede salir un consumo. La soya, solo de los silos autorizados de la línea; un silo de descartes para la venta no alimenta nada. */
export function silosDeConsumo<S extends { id: string; lotes: { clase: string }[] }>(silos: S[], tipo: 'soya' | 'aditivo',
  linea: { silo_materia_prima_id?: string | null; silos_materia_prima?: string[] | null; silos_aditivos?: string[] | null } | null, descarte: ReadonlySet<string>): S[] {
  const autorizados = new Set([linea?.silo_materia_prima_id, ...(linea?.silos_materia_prima ?? [])].filter((x): x is string => !!x));
  return silos.filter((s) => {
    if (descarte.has(s.id)) return false;
    if (!s.lotes.some((l) => (tipo === 'aditivo' ? l.clase === 'aditivo' : l.clase !== 'aditivo'))) return false;
    if (tipo === 'aditivo') return !linea?.silos_aditivos?.length || linea.silos_aditivos.includes(s.id);
    return !s.lotes.some((l) => l.clase === 'materia_prima') || !autorizados.size || autorizados.has(s.id);
  });
}
