/**
 * Módulo operativo de Calidad (Yacuiba): recepción, control en proceso, producto terminado e historial.
 * Funciones puras; las reglas que valen son las de la base (migración 20280831000100): aquí se repiten para avisar antes de enviar.
 */
import type { Parametro } from './calidad';
import { fechaHoraBo } from './fechas.ts';

export const VISTAS_CALIDAD = [
  { href: '/calidad/recepcion', texto: 'Recepción' },
  { href: '/calidad/proceso', texto: 'Control en proceso' },
  { href: '/calidad/terminado', texto: 'Producto terminado' },
  { href: '/calidad/historial', texto: 'Historial y certificados' },
] as const;

/** Minutos desde la toma a partir de los que el registro es tardío, si la base no trae otro valor. */
export const TOLERANCIA_TARDIA_MIN = 30;

// ── Fecha y hora reales de la muestra (hora de Bolivia) ─────────────────────────────────────────────────────────────

/** «2026-12-30» y «23:40» → instante con el desfase de Bolivia, o null si falta algo. */
export const instanteBo = (fecha: string, hora: string) => (/^\d{4}-\d{2}-\d{2}$/.test(fecha) && /^([01]\d|2[0-3]):[0-5]\d/.test(hora) ? `${fecha}T${hora.slice(0, 5)}:00-04:00` : null);

/** Fecha y hora de Bolivia de un instante, para los campos del formulario. */
export function camposBo(iso: string | number | Date): { fecha: string; hora: string } {
  const local = new Date(new Date(iso).getTime() - 4 * 3_600_000).toISOString();
  return { fecha: local.slice(0, 10), hora: local.slice(11, 16) };
}

/** Qué pasa con la hora escrita: falta, es futura, es tardía (pide justificación) o está bien. */
export function situacionHora(fecha: string, hora: string, ahora: number, toleranciaMin = TOLERANCIA_TARDIA_MIN): 'falta' | 'futura' | 'tardia' | 'ok' {
  const i = instanteBo(fecha, hora);
  if (!i) return 'falta';
  const dif = (ahora - Date.parse(i)) / 60_000;
  if (dif < -1) return 'futura';
  return dif > toleranciaMin ? 'tardia' : 'ok';
}

// ── Control en proceso ──────────────────────────────────────────────────────────────────────────────────────────────

export interface EquipoProceso {
  id: string; nombre: string; arranque: string | null; parado: boolean; ultima: string | null; resultado: string | null;
  /** Desde cuándo corre el plazo de la próxima prueba (arranque, reanudación o última muestra válida). */
  cuenta_desde: string | null;
  /** Controles que faltaron en el turno según la marcha declarada, sin contar paradas. */
  omitidos?: number;
  /** Producción declaró que no trabajó en el turno: no debe controles. */
  sin_trabajo?: boolean;
  /** Desviación de rojo fenol sin cerrar: la próxima muestra es su contramuestra. */
  desviacion?: { id: string; lote: { id: string; codigo: string } | null } | null;
}
export interface TurnoProceso {
  id: string; fecha: string; turno: string; linea: string; linea_nombre: string; estado: string; jefe: string | null;
  desde: string; hasta: string; intervalo: number;
  /** Quien mira puede anotar rojo fenol en este turno, por su perfil o por el permiso exclusivo. */
  registra_rojo?: boolean;
  lotes: { id: string; codigo: string; estado: string; producto_id: string }[];
  equipos: EquipoProceso[];
}
export interface EstadoProceso { autorizado: boolean; tolerancia: number | null; turnos: TurnoProceso[] }

export type SituacionEquipo = { tipo: 'parado' | 'sin_horario' | 'atrasado' | 'al_dia' | 'cerrado'; texto: string; minutos: number | null };

const duracion = (min: number) => (min < 60 ? `${min} min` : `${Math.floor(min / 60)} h${min % 60 ? ` ${min % 60} min` : ''}`);

/** Situación de UNA extrusora: el reloj es suyo; otra extrusora no lo adelanta ni lo detiene. */
export function situacionEquipo(e: EquipoProceso, t: Pick<TurnoProceso, 'estado' | 'intervalo'>, ahora: number): SituacionEquipo {
  if (t.estado !== 'abierto') return { tipo: 'cerrado', texto: e.ultima ? 'Turno cerrado' : 'Turno cerrado sin pruebas', minutos: null };
  if (e.sin_trabajo) return { tipo: 'parado', texto: 'No trabajó en el turno', minutos: null };
  if (e.parado) return { tipo: 'parado', texto: 'Parada declarada', minutos: null };
  if (!e.cuenta_desde) return { tipo: 'sin_horario', texto: 'Falta declarar el arranque', minutos: null };
  const min = Math.max(0, Math.floor((ahora - Date.parse(e.cuenta_desde)) / 60_000));
  if (min > t.intervalo) return { tipo: 'atrasado', texto: `Atrasada ${duracion(min - t.intervalo)}`, minutos: min };
  return { tipo: 'al_dia', texto: `Próxima en ${duracion(t.intervalo - min)}`, minutos: min };
}

const ORDEN_EQUIPO: Record<SituacionEquipo['tipo'], number> = { atrasado: 0, sin_horario: 1, al_dia: 2, parado: 3, cerrado: 4 };

export interface PuntoProceso { clave: string; turno: TurnoProceso; equipo: EquipoProceso | null; situacion: SituacionEquipo }

/** Puntos de control: cada extrusora de cada turno, y la selección en los turnos de soya para leche. Primero lo atrasado. */
export function puntosProceso(turnos: TurnoProceso[], ahora: number): PuntoProceso[] {
  const puntos = turnos.flatMap((turno): PuntoProceso[] => (turno.linea === 'leche'
    ? [{ clave: `${turno.id}:seleccion`, turno, equipo: null, situacion: turno.estado === 'abierto' ? { tipo: 'al_dia', texto: 'Control de selección', minutos: null } : { tipo: 'cerrado', texto: 'Turno cerrado', minutos: null } }]
    : turno.equipos.map((equipo) => ({ clave: `${turno.id}:${equipo.id}`, turno, equipo, situacion: situacionEquipo(equipo, turno, ahora) }))));
  return puntos.sort((a, b) => ORDEN_EQUIPO[a.situacion.tipo] - ORDEN_EQUIPO[b.situacion.tipo]
    || (b.situacion.minutos ?? 0) - (a.situacion.minutos ?? 0) || b.turno.fecha.localeCompare(a.turno.fecha) || (a.equipo?.nombre ?? '').localeCompare(b.equipo?.nombre ?? ''));
}

export const NOMBRE_RESOLUCION: Record<string, string> = { corregida: 'Corregida, con contramuestra conforme', retenida: 'Producto retenido', descartada: 'Descartada con fundamento' };

// ── Producto terminado ──────────────────────────────────────────────────────────────────────────────────────────────

export type DictamenParametro = 'sin_dato' | 'sin_limite' | 'informativo' | 'conforme' | 'evaluacion' | 'rechazo';
export const TEXTO_DICTAMEN_PARAMETRO: Record<DictamenParametro, { texto: string; clase: string }> = {
  conforme: { texto: 'Conforme', clase: 'ok' }, evaluacion: { texto: 'Fuera de límite', clase: 'alerta' }, rechazo: { texto: 'Rechazo', clase: 'pendiente' },
  sin_limite: { texto: 'Revisión pendiente: sin límite aprobado', clase: 'alerta' }, sin_dato: { texto: 'Sin dato', clase: 'gris' }, informativo: { texto: 'Informativo', clase: 'gris' },
};
export interface FilaEvaluacion {
  parametro_id: string; nombre: string; momento: 'planta' | 'laboratorio'; etapa: string | null; unidad: string | null; minimo: number | null; maximo: number | null; aceptado: boolean | null;
  referencia: string | null; obligatorio: boolean; retiene: boolean; valor: number | boolean | null; dictamen: DictamenParametro; analisis_id: string | null; tomada_en: string | null;
}
/** Control de rojo fenol que faltó: un tramo de marcha más largo que el intervalo, o una extrusora sin marcha declarada. */
export interface Faltante {
  id: string | null; fecha: string; equipo: string; tipo: 'omitido' | 'sin_horario'; desde: string; hasta: string; minutos: number | null; intervalo: number; omitidos: number | null;
  paradas_sin_hora: number; cubierto_en: string | null; revisado_en: string | null; nota: string | null;
}
/** Un faltante en una línea: cuánto trabajó la extrusora sin control, descontando paradas. */
export function textoFaltante(f: Pick<Faltante, 'tipo' | 'minutos' | 'intervalo' | 'omitidos' | 'paradas_sin_hora' | 'cubierto_en'>): string {
  const base = f.tipo === 'sin_horario' ? 'Sin arranque declarado: no se puede comprobar cada cuánto se controló'
    : `${duracion(f.minutos ?? 0)} de marcha sin control (se pide cada ${duracion(f.intervalo)}): ${f.omitidos === 1 ? '1 omitido' : `${f.omitidos} omitidos`}`;
  return [base, f.paradas_sin_hora > 0 ? `hay ${duracion(f.paradas_sin_hora)} de paradas sin hora, que no se descontaron` : null, f.cubierto_en ? 'después se anotó una muestra' : null].filter(Boolean).join('; ') + '.';
}
export interface FichaLoteCalidad {
  version: string; externo: boolean; impedido: string | null; activo: boolean; autorizado: boolean; hay_autorizados: boolean; abiertas: number;
  faltantes?: Faltante[];
  evaluacion: FilaEvaluacion[];
  origenes: { id: string; codigo: string; estado: string }[];
  turnos: { id: string; fecha: string; turno: string; linea: string; silos: string[] }[];
}

/** Primero lo observado (retenido o con desviación abierta) y después lo más antiguo. */
export function ordenarLotes<T extends { estado: string; fecha_produccion: string; creado_en: string; abiertas?: number }>(lotes: T[]): T[] {
  const peso = (l: T) => (l.estado === 'retenido' || (l.abiertas ?? 0) > 0 ? 0 : 1);
  return [...lotes].sort((a, b) => peso(a) - peso(b) || a.fecha_produccion.localeCompare(b.fecha_produccion) || a.creado_en.localeCompare(b.creado_en));
}

/** Suma de porcentajes que no puede pasar de 100 (calibres y defectos que reparten la misma muestra). */
export const pasaDeCien = (suma: number) => Math.round(suma * 1000) / 1000 > 100;

// ── Historial ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** Mantiene de una lista con versiones solo las que nadie corrigió. */
export function vigentes<T extends { id: string; corrige_id?: string | null }>(lista: T[]): T[] {
  const corregidas = new Set(lista.map((x) => x.corrige_id).filter(Boolean));
  return lista.filter((x) => !corregidas.has(x.id));
}

const textoDe = (v: unknown): string => {
  if (v === null || v === undefined || v === '') return 'sin dato';
  if (typeof v === 'boolean') return v ? 'Sí' : 'No';
  if (Array.isArray(v)) return v.length ? v.map(textoDe).join(', ') : 'sin dato';
  if (typeof v === 'number') return v.toLocaleString('es-BO', { maximumFractionDigits: 4 });
  return /^\d{4}-\d{2}-\d{2}T/.test(String(v)) ? fechaHoraBo(String(v)) : String(v);
};

/** Qué cambió entre dos versiones: «Humedad: 12,4 → 12,1». Distingue cero medido de «sin dato». */
export function diferencias(antes: Record<string, unknown>, despues: Record<string, unknown>, nombre: (clave: string) => string = (k) => k): { campo: string; antes: string; despues: string }[] {
  return [...new Set([...Object.keys(antes), ...Object.keys(despues)])]
    .map((k) => ({ campo: nombre(k), antes: textoDe(antes[k]), despues: textoDe(despues[k]) }))
    .filter((x) => x.antes !== x.despues);
}

export interface FilaHistorial {
  clave: string; en: string; que: string; referencia: string; producto: string; resultado: string; tono: 'ok' | 'alerta' | 'pendiente' | 'gris';
  responsable: string; estado: 'Vigente' | 'Corregida' | 'Avance' | 'Histórica'; loteId: string | null; href: string | null;
}

export interface FiltroHistorial { q: string; tipo: string; estado: string; responsable: string }

/** Filtra por lote, producto, tipo de registro, estado y responsable, sin distinguir mayúsculas ni tildes. */
export function filtrarHistorial(filas: FilaHistorial[], f: FiltroHistorial): FilaHistorial[] {
  const n = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const q = n(f.q.trim());
  return filas.filter((x) => (!q || n(`${x.referencia} ${x.producto} ${x.que}`).includes(q)) && (!f.tipo || x.que.startsWith(f.tipo)) && (!f.estado || x.estado === f.estado) && (!f.responsable || x.responsable === f.responsable))
    .sort((a, b) => b.en.localeCompare(a.en));
}

/** Valores escritos en el formulario → lo que recibe la base; los vacíos no viajan (vacío no es cero). */
export function valoresEscritos(parametros: Pick<Parametro, 'id' | 'tipo'>[], escritos: Record<string, string>): Record<string, string> {
  return Object.fromEntries(parametros.filter((p) => (escritos[p.id] ?? '').trim() !== '')
    .map((p) => [p.id, p.tipo === 'si_no' ? String(escritos[p.id] === 'si') : escritos[p.id]!.trim()]));
}

/** Valores guardados → texto de los campos, con coma decimal. */
export const valoresParaCampos = (valores: Record<string, unknown>): Record<string, string> =>
  Object.fromEntries(Object.entries(valores).map(([k, v]) => [k, typeof v === 'boolean' ? (v ? 'si' : 'no') : String(v).replace('.', ',')]));

/** ¿La base todavía no tiene el módulo? (función o tabla inexistente): el panel usa las pantallas de siempre. */
export const faltaModulo = (error: { code?: string | null } | null | undefined) => !!error && ['PGRST202', 'PGRST205', '42883', '42P01', '42703', 'PGRST204', 'PGRST200'].includes(error.code ?? '');

/** La base llama «Valores dentro de límite» a no tener ninguno fuera, aunque falten datos o límites: en pantalla se dice así. */
export const textoRequisito = (requisito: string) => requisito === 'Valores dentro de límite' ? 'Ningún valor fuera de límite' : requisito;
