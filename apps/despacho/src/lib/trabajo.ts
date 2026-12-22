/**
 * «Mi trabajo de hoy» (F1, diseño Subframe «F1 · 04 y 05»): una sola lista de pendientes, venga de las alarmas, de las
 * firmas del ERP, de los vencimientos o de las tareas comerciales. Cuentas puras, sin base: la lectura está en
 * trabajoServidor.ts. No resuelve nada: cada fila abre la pantalla donde ya se resuelve.
 */
import type { Alarma } from './alarmas.ts';

export type Prioridad = 'alta' | 'media' | 'baja';
export const PRIORIDADES: Record<Prioridad, string> = { alta: 'Alta', media: 'Media', baja: 'Baja' };

export interface Pendiente {
  clave: string; titulo: string; detalle: string | null; modulo: string; responsable: string;
  /** La función todavía no tiene titular: Gerencia debe designarlo. No se le asigna a otra persona. */
  porDesignar: boolean;
  /** Día límite (AAAA-MM-DD, La Paz); null si nadie fijó un plazo. */
  plazo: string | null;
  /** Ya pasó su plazo, aunque no tenga un día límite (p. ej. una alarma escalada). */
  vencido: boolean;
  prioridad: Prioridad; accion: string; enlace: string; mio: boolean;
}

export const MODULOS_TRABAJO = [
  'Comercial y Ventas', 'Compras y Acopio', 'Planta y Producción', 'Calidad y Almacenes', 'Logística y Rastreo', 'Finanzas', 'Administración',
] as const;

/**
 * Funciones sin titular al 22-dic-2026 (acta de Gerencia): se muestran «por designar» y sus pendientes no pasan a otro cargo.
 * Se actualiza cuando Gerencia designe a la persona.
 */
export const POR_DESIGNAR = ['Calidad', 'Compras', 'Tesorería'];
export const responsable = (funcion: string) => ({
  responsable: POR_DESIGNAR.includes(funcion) ? `${funcion}, por designar` : funcion, porDesignar: POR_DESIGNAR.includes(funcion),
});

const MODULO_AREA: Record<string, string> = {
  misiones: 'Logística y Rastreo', comercial: 'Comercial y Ventas', precios: 'Comercial y Ventas', almacen: 'Calidad y Almacenes',
  produccion: 'Planta y Producción', administracion: 'Finanzas',
};
const FUNCION_AREA: Record<string, string> = {
  misiones: 'Despacho', comercial: 'Comercial', precios: 'Comercial', almacen: 'Almacén', produccion: 'Producción', administracion: 'Administración financiera',
};
/** Alarmas cuya función no es la de su área. */
const FUNCION_TIPO: Record<string, [modulo: string, funcion: string]> = {
  lote_sin_liberar: ['Calidad y Almacenes', 'Calidad'],
  recepcion_fuera_norma: ['Calidad y Almacenes', 'Calidad'],
  estiba_semana_sin_cerrar: ['Logística y Rastreo', 'Administración financiera'],
  estiba_sin_cuadrilla: ['Logística y Rastreo', 'Almacén'],
  estiba_por_aprobar: ['Logística y Rastreo', 'Gerencia'],
  estiba_sin_tarifa: ['Logística y Rastreo', 'Administración financiera'],
  estiba_diferencias: ['Logística y Rastreo', 'Administración financiera'],
};

const LP = 4 * 3_600_000;
export const diaLaPaz = (iso: string | number | Date) => new Date(new Date(iso).getTime() - LP).toISOString().slice(0, 10);
export const sumarDias = (dia: string, n: number) => new Date(Date.parse(`${dia}T12:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);

/** Una alarma viva como pendiente. Escalada = su equipo no la atendió dentro del plazo de «Alarmas». */
export function deAlarma(a: Alarma, yo: string | null): Pendiente {
  const [modulo, funcion] = FUNCION_TIPO[a.tipo] ?? [MODULO_AREA[a.area] ?? 'Administración', FUNCION_AREA[a.area] ?? 'Administración'];
  const quien = a.tomada_por ? { responsable: a.tomada_nombre ?? 'En atención', porDesignar: false } : responsable(a.nivel === 'decidir' && funcion === FUNCION_AREA[a.area] ? 'Gerencia' : funcion);
  const vencido = a.nivel === 'escalada' || !!a.escalada_en;
  return {
    clave: `alarma-${a.id}`, titulo: a.titulo, detalle: a.detalle, modulo, ...quien, plazo: null, vencido,
    prioridad: a.nivel === 'urgente' || vencido ? 'alta' : a.nivel === 'decidir' ? 'media' : 'baja',
    accion: a.enlace ? 'Resolver' : 'Ver alarma', enlace: a.enlace ?? '/pendientes?v=abiertas', mio: !!yo && a.tomada_por === yo,
  };
}

export interface Conteo { vencidos: number; hoy: number; semana: number; sinResponsable: number }
const enSemana = (p: Pendiente, hoy: string) => !p.vencido && !!p.plazo && p.plazo > hoy && p.plazo <= sumarDias(hoy, 7);
const venceHoy = (p: Pendiente, hoy: string) => !p.vencido && p.plazo === hoy;

/** Las cuatro cifras de arriba. Un pendiente cuenta en una sola de las tres primeras; sin plazo no cuenta en ninguna. */
export function contar(lista: Pendiente[], hoy: string): Conteo {
  return {
    vencidos: lista.filter((p) => p.vencido).length, hoy: lista.filter((p) => venceHoy(p, hoy)).length,
    semana: lista.filter((p) => enSemana(p, hoy)).length, sinResponsable: lista.filter((p) => p.porDesignar).length,
  };
}

export interface FiltroTrabajo { f?: string; m?: string; p?: string; q?: string }
const limpiar = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
export function filtrarTrabajo(lista: Pendiente[], x: FiltroTrabajo, hoy: string): Pendiente[] {
  const q = x.q ? limpiar(x.q.trim()) : '';
  return lista.filter((p) => (x.f === 'mio' ? p.mio : x.f === 'sin' ? p.porDesignar : x.f === 'vencidos' ? p.vencido : x.f === 'hoy' ? venceHoy(p, hoy) : x.f === 'semana' ? enSemana(p, hoy) : true)
    && (!x.m || p.modulo === x.m) && (!x.p || p.prioridad === x.p)
    && (!q || limpiar(`${p.titulo} ${p.detalle ?? ''} ${p.responsable}`).includes(q)));
}

const PESO: Record<Prioridad, number> = { alta: 0, media: 1, baja: 2 };
/** Primero lo vencido, luego por prioridad y por el plazo más cercano. */
export function ordenarTrabajo(lista: Pendiente[]): Pendiente[] {
  return [...lista].sort((a, b) => Number(b.vencido) - Number(a.vencido) || PESO[a.prioridad] - PESO[b.prioridad]
    || (a.plazo ?? '9999').localeCompare(b.plazo ?? '9999') || a.titulo.localeCompare(b.titulo, 'es'));
}
