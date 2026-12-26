import { detalleError } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { LineaCierre } from './cierreDia';
import { hoyBolivia } from '@/lib/reportes';
import {
  CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO, plazoTurnoH, SELECT_TURNO, diferenciaTurno, toleranciaTurno, turnoEstimado, esEstadoLista, estadoLista, limitesTurno, mermaPct, hisExtPct, presentacionesTurno, resumenEventos,
  type EstadoLista, type LimitesTurno, type Presentacion, type ResumenTurno, type TurnoPlanta,
} from '@/lib/turnos';
import { paradasEnTurno, periodoTurno, usaDuracionUnica } from '@/lib/revisionTurno';

/**
 * Lista de turnos v3 (diseño «Turnos - v3 lista con filtros» y documento de reglas, Producción – Turnos).
 * La usan la página Producción → Turnos y su Excel, con los mismos filtros (parámetros de la dirección).
 */

export type Rango = 'hoy' | '7' | '30' | 'personalizado';
export interface FiltrosTurnos {
  estado: EstadoLista | 'todos' | 'atender' | 'cancelado'; fuera: boolean; rango: Rango; desde: string; hasta: string;
  linea: string; producto: string; plantilla: string; jefe: string; q: string; pagina: number;
}

const DIA = 86_400_000;
const restarDias = (f: string, n: number) => new Date(Date.parse(`${f}T00:00:00Z`) - n * DIA).toISOString().slice(0, 10);
const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
const esId = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);

/** Lee los filtros de la dirección. Por defecto: los últimos 7 días (con hoy). Los abiertos salen siempre. */
export function leerFiltros(sp: Record<string, string | undefined>): FiltrosTurnos {
  const hoy = hoyBolivia();
  // Enlaces viejos (Parte diario, Balance) traen ?fecha=: se muestran ese día.
  if (!sp.rango && esFecha(sp.fecha)) sp = { ...sp, rango: 'personalizado', desde: sp.fecha, hasta: sp.fecha };
  // Fechas escritas a mano («Más filtros»): rango personalizado.
  if (!sp.rango && (esFecha(sp.desde) || esFecha(sp.hasta))) sp = { ...sp, rango: 'personalizado' };
  const rango: Rango = sp.rango === 'hoy' || sp.rango === '30' || sp.rango === 'personalizado' ? sp.rango : '7';
  let desde = rango === 'hoy' ? hoy : rango === '30' ? restarDias(hoy, 29) : restarDias(hoy, 6);
  let hasta = hoy;
  if (rango === 'personalizado') {
    if (esFecha(sp.desde)) desde = sp.desde;
    if (esFecha(sp.hasta)) hasta = sp.hasta > hoy ? hoy : sp.hasta;
    if (desde > hasta) [desde, hasta] = [hasta, desde];
    // Como mucho un año de una vez.
    if (Date.parse(hasta) - Date.parse(desde) > 366 * DIA) desde = restarDias(hasta, 366);
  }
  const pagina = Math.max(1, Math.min(1000, Number.parseInt(sp.pagina ?? '1', 10) || 1));
  return {
    estado: esEstadoLista(sp.estado) || sp.estado === 'atender' || sp.estado === 'cancelado' ? sp.estado : 'todos', fuera: sp.fuera === '1', rango, desde, hasta,
    linea: esId(sp.lin) ? sp.lin : '', producto: esId(sp.producto) ? sp.producto : '', plantilla: esId(sp.turno) ? sp.turno : '',
    jefe: esId(sp.jefe) ? sp.jefe : '', q: (sp.q ?? '').trim().slice(0, 60), pagina,
  };
}

/** Dirección de la lista con estos filtros (sin los vacíos ni los de por defecto). */
export function urlTurnos(f: FiltrosTurnos, cambios: Partial<FiltrosTurnos> = {}, base = '/produccion/turnos'): string {
  const x = { ...f, pagina: 1, ...cambios };
  const p = new URLSearchParams();
  if (x.estado !== 'todos') p.set('estado', x.estado);
  if (x.fuera) p.set('fuera', '1');
  if (x.rango !== '7') p.set('rango', x.rango);
  if (x.rango === 'personalizado') { p.set('desde', x.desde); p.set('hasta', x.hasta); }
  if (x.linea) p.set('lin', x.linea);
  if (x.producto) p.set('producto', x.producto);
  if (x.plantilla) p.set('turno', x.plantilla);
  if (x.jefe) p.set('jefe', x.jefe);
  if (x.q) p.set('q', x.q);
  if (x.pagina > 1) p.set('pagina', String(x.pagina));
  const s = p.toString();
  return s ? `${base}?${s}` : base;
}

export interface FilaTurno {
  t: TurnoPlanta & { motivo_aprobacion?: string | null; aprobado_fuera_tolerancia?: boolean | null };
  estado: EstadoLista; r: ResumenTurno;
  presentaciones: string[]; lotes: string[]; productos: string[]; productoIds: string[];
  /** Diferencia del turno; null mientras está abierto («Al cerrar»). */
  diferenciaPct: number | null; sinDatos: boolean; fuera: boolean;
  /** Turnos · E2 (M4): tolerancia de la línea del turno. */
  tolPct: number;
  mermaPct: number | null; mermaAlta: boolean; paradaAlta: boolean;
  /** M3: HIS-EXT en % de lo que entró. */
  hisExtPct: number | null;
}

export interface ListaTurnos {
  filas: FilaTurno[]; pagina: FilaTurno[]; total: number; porEstado: Record<EstadoLista, number>; fueraTotal: number;
  limites: LimitesTurno; error: string | null;
  opciones: { lineas: LineaCierre[]; productos: { id: string; nombre: string }[]; plantillas: { id: string; nombre: string; linea_id?: string | null }[]; jefes: { id: string; nombre: string }[] };
}

export const POR_PAGINA = 25;

type EventoLista = {
  turno_id: string; tipo: string; kg: number | null; unidades: number | null; presentacion: Presentacion | null; clase: string | null;
  minutos: number | null; estimada: boolean; destino: string | null; anulado_en: string | null; parada_inicio: string | null;
  parada_fin: string | null; producto_id: string | null; detalle: { codigo?: string; producto?: string }[] | null;
};

/** Carga los turnos del filtro, con sus cifras, los conteos por estado y los límites de configuración. */
export async function cargarTurnos(f: FiltrosTurnos): Promise<ListaTurnos> {
  const supabase = await crearClienteServidor();
  let consulta = supabase.from('turnos_planta').select(SELECT_TURNO)
    .or(`and(fecha.gte.${f.desde},fecha.lte.${f.hasta}),estado.eq.abierto`)
    .order('fecha', { ascending: false }).order('abierto_en', { ascending: false }).limit(2000);
  if (f.linea) consulta = consulta.eq('linea_id', f.linea);
  if (f.plantilla) consulta = consulta.eq('turno_id', f.plantilla);
  const [tur, conf, lin, pro, pla, jef] = await Promise.all([
    consulta,
    supabase.from('configuracion').select('clave, valor').in('clave', [...CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO]),
    supabase.from('lineas_planta').select('id, nombre, registro_consumo, cierre_dia_desde, registro_produccion').order('orden'),
    supabase.from('productos').select('id, nombre').eq('tipo_material', 'terminado').eq('activo', true).order('nombre'),
    supabase.from('turnos_plantilla').select('id, nombre, linea_id').order('orden'),
    supabase.from('jefes_turno').select('id, nombre').order('nombre'),
  ]);
  const limites = limitesTurno(conf.data as { clave: string; valor: unknown }[] | null);
  const opciones = {
    lineas: (lin.data ?? []) as LineaCierre[], productos: (pro.data ?? []) as { id: string; nombre: string }[],
    plantillas: (pla.data ?? []) as { id: string; nombre: string; linea_id?: string | null }[], jefes: (jef.data ?? []) as { id: string; nombre: string }[],
  };
  const vacio: Record<EstadoLista, number> = { abierto: 0, por_aprobar: 0, en_correccion: 0, aprobado: 0, vencido: 0 };
  if (tur.error) return { filas: [], pagina: [], total: 0, porEstado: vacio, fueraTotal: 0, limites, opciones, error: detalleError(tur.error) };
  const turnos = (tur.data ?? []) as unknown as FilaTurno['t'][];
  // Plazo de registros (24 h por defecto): lo usa el menú «Corregir» de producción.
  const plazoConf = (conf.data as { clave: string; valor: unknown }[] | null)?.find((c) => c.clave === CLAVE_PLAZO_REGISTRO)?.valor;
  const plazoH = plazoTurnoH({ plazo_h: typeof plazoConf === 'number' ? plazoConf : null });
  for (const t of turnos) t.plazo_h = plazoH;

  // Eventos de los turnos, de a 100 turnos y de a 1.000 filas (límite de la API).
  const eventos: EventoLista[] = [];
  const ids = turnos.map((t) => t.id);
  for (let i = 0; i < ids.length; i += 100) {
    const grupo = ids.slice(i, i + 100);
    for (let desde = 0; ; desde += 1000) {
      const { data, error } = await supabase.from('eventos_turno')
        .select('turno_id, tipo, kg, unidades, presentacion, clase, minutos, estimada, destino, anulado_en, parada_inicio, parada_fin, producto_id, detalle')
        .in('turno_id', grupo).order('id').range(desde, desde + 999);
      if (error) return { filas: [], pagina: [], total: 0, porEstado: vacio, fueraTotal: 0, limites, opciones, error: detalleError(error) };
      eventos.push(...((data ?? []) as unknown as EventoLista[]));
      if (!data || data.length < 1000) break;
    }
  }
  const porTurno = new Map<string, EventoLista[]>();
  for (const e of eventos) porTurno.set(e.turno_id, [...(porTurno.get(e.turno_id) ?? []), e]);

  const ahora = Date.now();
  let filas: FilaTurno[] = turnos.map((t) => {
    const ev = porTurno.get(t.id) ?? [];
    const r = resumenEventos(ev as never);
    const estado = estadoLista(t, ahora);
    const abierto = estado === 'abierto' || estado === 'vencido';
    // Encargo B (obs. 33): en un turno cerrado, las paradas cuentan solo dentro del turno (apertura a cierre).
    if (!abierto && t.cerrado_en && usaDuracionUnica(t as TurnoPlanta & { duracion_unica?: boolean | null })) r.paradaMin = paradasEnTurno(ev, periodoTurno(t as TurnoPlanta & { marcha_desde?: string | null })).minutos;
    const tolPct = toleranciaTurno(t, limites);
    const d = diferenciaTurno(r, tolPct, turnoEstimado(t));
    const envasados = ev.filter((e) => e.tipo === 'envasado');
    const p = presentacionesTurno(envasados);
    const mp = mermaPct(r);
    const hp = hisExtPct(r);
    return {
      t, estado, r, presentaciones: p.lineas, lotes: p.lotes, productos: p.productos,
      productoIds: [...new Set(envasados.filter((e) => !e.anulado_en && e.producto_id).map((e) => e.producto_id!))],
      diferenciaPct: abierto ? null : d.diferenciaPct, sinDatos: !abierto && d.diferenciaPct == null, fuera: !abierto && d.fuera,
      tolPct, mermaPct: mp, hisExtPct: hp, mermaAlta: mp != null && mp > limites.mermaAlertaPct, paradaAlta: r.paradaMin >= limites.paradaAmbarMin,
    };
  });

  if (f.jefe) filas = filas.filter((x) => x.t.jefe_apertura_id === f.jefe || x.t.jefe_cierre_id === f.jefe);
  if (f.producto) filas = filas.filter((x) => x.productoIds.includes(f.producto));
  if (f.q) {
    const q = f.q.toLowerCase();
    filas = filas.filter((x) => [x.t.linea?.nombre, x.t.turno?.nombre, x.t.jefe_apertura?.nombre, x.t.jefe_cierre?.nombre, ...x.lotes, ...x.productos]
      .some((v) => v?.toLowerCase().includes(q)));
  }
  // Pestañas: cada estado con los demás filtros (y «Fuera de tolerancia» si está marcado); suman «Todos».
  const base = f.fuera ? filas.filter((x) => x.fuera) : filas;
  const porEstado = { ...vacio };
  for (const x of base) porEstado[x.estado] += 1;
  // Turnos v4: «Por atender» = todo lo que no está aprobado (abierto, vencido, por aprobar, en corrección).
  const delEstado = f.estado === 'todos' ? filas : f.estado === 'atender' ? filas.filter((x) => x.estado !== 'aprobado') : f.estado === 'cancelado' ? [] : filas.filter((x) => x.estado === f.estado);
  const fueraTotal = delEstado.filter((x) => x.fuera).length;
  const final = f.fuera ? delEstado.filter((x) => x.fuera) : delEstado;
  const inicio = (f.pagina - 1) * POR_PAGINA;
  return { filas: final, pagina: final.slice(inicio, inicio + POR_PAGINA), total: final.length, porEstado, fueraTotal, limites, opciones, error: null };
}

/** Totales del filtro (pie de la lista y Excel). */
export function totalesTurnos(filas: FilaTurno[]) {
  const s = filas.reduce((a, x) => ({
    envasadoKg: a.envasadoKg + x.r.envasadoKg, sacos: a.sacos + x.r.sacos, bigBags: a.bigBags + x.r.bigBags,
    mermaKg: a.mermaKg + x.r.descarteKg, hisExtKg: a.hisExtKg + x.r.hisExtKg, paradaMin: a.paradaMin + x.r.paradaMin,
    entraKg: a.entraKg + x.r.soyaKg + x.r.subproductoKg + x.r.aditivosKg,
  }), { envasadoKg: 0, sacos: 0, bigBags: 0, mermaKg: 0, hisExtKg: 0, paradaMin: 0, entraKg: 0 });
  // M3: merma (pérdida) = solo Descarte; ambos en % de lo que entró.
  const pct = (kg: number) => (s.entraKg > 0 ? Math.round((kg / s.entraKg) * 1000) / 10 : null);
  return { ...s, mermaPct: pct(s.mermaKg), hisExtPct: pct(s.hisExtKg) };
}

/** Turnos v4: materia prima que usó el turno (soya + subproducto + aditivos; en soya por día, lo repartido del cierre). */
export const materiaPrimaKg = (r: Pick<ResumenTurno, 'soyaKg' | 'subproductoKg' | 'aditivosKg'>) => r.soyaKg + r.subproductoKg + r.aditivosKg;

/** «248,6 t» (un decimal). */
export const toneladas = (kg: number) => `${(Math.round(kg / 100) / 10).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
/** «3 h 20 min», «40 min». */
export const minutosTexto = (m: number) => (m >= 60 ? `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}` : `${m} min`);
