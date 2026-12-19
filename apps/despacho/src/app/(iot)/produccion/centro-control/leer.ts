import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import {
  arranquesDesdeMinutos, compararParadas, cortesDeSenal, desdeTrasCorte, numerarExtrusoras, paradasVisibles, relojDeFila,
  type CorteSenal, type EquipoIot, type FilaCentro, type FilaComparacion, type ParadaIot, type ParadaTurnoIot, type TotalTurno, type TurnoIot,
} from '@/lib/centroControl';
import type { RendimientoTurno } from '@/lib/maquina';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lo que el servidor calculó al leer la base: segundos en el estado actual y de marcha hoy, en ese instante. */
export type FilaEnVivo = FilaCentro & {
  enEstadoS: number | null;
  marchaHoyS: number | null;
  arranquesHoy: number | null;
  /** El reloj «Desde» volvió a contar tras un corte de señal (estado_desde = primer dato después del corte). */
  trasCorte: boolean;
};

/** Una extrusora de la planta, con su ESP32 si ya está dado de alta (fila) o sin él (fila = null). */
export interface Extrusora {
  n: number;
  equipo_id: string;
  nombre: string;
  potencia_kw: number | null;
  capacidad_kg_h: number | null;
  fila: FilaEnVivo | null;
}

/**
 * Lectura única por pedido (la comparten el marco y la página): las extrusoras de equipos_planta, cada una con lo que
 * devuelve iot_centro_control para su ESP32, el reloj en vivo y los arranques de hoy. Solo lectura.
 */
export const leerCentro = cache(async (): Promise<{ extrusoras: Extrusora[]; leidoMs: number; error: string | null }> => {
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: equipos }] = await Promise.all([
    supabase.rpc('iot_centro_control'),
    supabase.from('equipos_planta').select('id, nombre, potencia_kw, capacidad_kg_h')
      .ilike('nombre', 'extrusora%').eq('activo', true).order('nombre'),
  ]);
  const leidoMs = Date.now();
  const filas = await conReloj(supabase, (data ?? []) as FilaCentro[], leidoMs);
  const porEquipo = new Map(filas.map((f) => [f.equipo_id, f]));
  const lista: Omit<Extrusora, 'n'>[] = (equipos ?? []).map((e) => ({
    equipo_id: e.id as string,
    nombre: e.nombre as string,
    potencia_kw: (e.potencia_kw as number | null) ?? null,
    capacidad_kg_h: (e.capacidad_kg_h as number | null) ?? null,
    fila: porEquipo.get(e.id as string) ?? null,
  }));
  // Un ESP32 dado de alta en un equipo que no se llama «Extrusora…» también se muestra, al final.
  for (const f of filas) {
    if (!lista.some((e) => e.equipo_id === f.equipo_id)) {
      lista.push({ equipo_id: f.equipo_id, nombre: f.nombre, potencia_kw: f.potencia_kw, capacidad_kg_h: f.capacidad_kg_h, fila: f });
    }
  }
  return { extrusoras: numerarExtrusoras(lista), leidoMs, error: error?.message ?? null };
});

/** Inicio del día de hoy en La Paz (UTC−4, sin horario de verano) como ISO UTC. */
function inicioDiaLaPaz(ahoraMs: number): string {
  const laPaz = new Date(ahoraMs - 4 * 3_600_000);
  return new Date(Date.UTC(laPaz.getUTCFullYear(), laPaz.getUTCMonth(), laPaz.getUTCDate()) + 4 * 3_600_000).toISOString();
}

/**
 * Reloj en vivo de cada fila (relojDeFila), arranques de hoy y, tras un corte de señal, el reloj «Desde» desde el primer
 * dato después del corte: en el hueco no se sabe si la extrusora paró.
 */
async function conReloj(supabase: Cliente, filas: FilaCentro[], ahora: number): Promise<FilaEnVivo[]> {
  const desde = inicioDiaLaPaz(ahora);
  return Promise.all(filas.map(async (f) => {
    if (!f.captured_at) return { ...f, ...relojDeFila(f), arranquesHoy: null, trasCorte: false };
    const [hoy, cortes] = await Promise.all([minutosHoy(supabase, f.equipo_id, desde), cortesDe(supabase, f.equipo_id, desde, ahora)]);
    const nuevoDesde = desdeTrasCorte(f.estado_desde, cortes);
    const fila = nuevoDesde ? { ...f, estado_desde: nuevoDesde } : f;
    return {
      ...fila,
      ...relojDeFila(fila),
      arranquesHoy: hoy ? arranquesDesdeMinutos(hoy.minutos, hoy.enMarchaAntes) : null,
      trasCorte: !!nuevoDesde,
    };
  }));
}

interface MinutoLeido { minuto: string; muestras: number; muestras_marcha: number; horometro_s_min: number | null; horometro_s_max: number | null }
const COLUMNAS_MINUTO = 'minuto, muestras, muestras_marcha, horometro_s_min, horometro_s_max';

/** Minutos de hoy (en páginas de 1.000) y el último minuto de antes de hoy. Una lectura por pedido y equipo. */
const minutosHoy = cache(async (supabase: Cliente, equipoId: string, desde: string):
  Promise<{ minutos: MinutoLeido[]; anterior: MinutoLeido | null; enMarchaAntes: boolean } | null> => {
  const { data: antes } = await supabase.from('iot_telemetry_minute').select(COLUMNAS_MINUTO)
    .eq('equipo_id', equipoId).lt('minuto', desde).order('minuto', { ascending: false }).limit(1).maybeSingle();
  const minutos: MinutoLeido[] = [];
  for (let pagina = 0; pagina < 3; pagina++) {
    const { data, error } = await supabase.from('iot_telemetry_minute').select(COLUMNAS_MINUTO)
      .eq('equipo_id', equipoId).gte('minuto', desde).order('minuto').range(pagina * 1000, pagina * 1000 + 999);
    if (error) return null;
    minutos.push(...((data ?? []) as MinutoLeido[]));
    if (!data || data.length < 1000) break;
  }
  const anterior = (antes as MinutoLeido | null) ?? null;
  const enMarchaAntes = !!anterior && anterior.muestras_marcha >= anterior.muestras && anterior.muestras > 0;
  return { minutos, anterior, enMarchaAntes };
});

/**
 * Cortes de señal de hoy de un equipo (2 min o más sin datos). Las horas se afinan con el último dato antes del corte y
 * el primero después (hasta 10 cortes); sin eso quedan al minuto.
 */
const cortesDe = cache(async (supabase: Cliente, equipoId: string, desde: string, ahora: number): Promise<CorteSenal[]> => {
  const hoy = await minutosHoy(supabase, equipoId, desde);
  if (!hoy) return [];
  const cortes = cortesDeSenal(equipoId, hoy.minutos, hoy.anterior, ahora);
  return Promise.all(cortes.map(async (c, i) => {
    if (i >= 10) return c;
    const [{ data: ultimo }, { data: primero }] = await Promise.all([
      supabase.from('iot_telemetry_raw').select('captured_at').eq('equipo_id', equipoId)
        .gte('captured_at', new Date(Date.parse(c.inicio) - 60_000).toISOString()).lt('captured_at', c.inicio)
        .order('captured_at', { ascending: false }).limit(1).maybeSingle(),
      c.fin
        ? supabase.from('iot_telemetry_raw').select('captured_at').eq('equipo_id', equipoId)
          .gte('captured_at', c.fin).lt('captured_at', new Date(Date.parse(c.fin) + 60_000).toISOString())
          .order('captured_at').limit(1).maybeSingle()
        : Promise.resolve({ data: null }),
    ]);
    const iso = (v: unknown) => (typeof v === 'string' ? new Date(v).toISOString() : null);
    return { ...c, inicio: iso(ultimo?.captured_at) ?? c.inicio, fin: c.fin ? (iso(primero?.captured_at) ?? c.fin) : null };
  }));
});

/** Uno o una lista: PostgREST devuelve la fila relacionada como objeto o como arreglo según el esquema. */
function unoDe<T>(v: T | T[] | null | undefined): T | null {
  return Array.isArray(v) ? (v[0] ?? null) : (v ?? null);
}

/** Comparación de las paradas de hoy: lo que marcó el ESP32 contra lo que el jefe anotó en el módulo Turno. */
export interface ParadasHoy {
  /** Paradas del ESP32 de 1 minuto o más (para el resumen y la parada en curso de cada tarjeta). */
  paradas: ParadaIot[];
  filas: FilaComparacion[];
  totales: TotalTurno[];
  turnos: TurnoIot[];
  /** Extrusoras con ESP32 y su línea. */
  equipos: EquipoIot[];
  /** Tramos de 2 min o más sin datos del ESP32: no son paradas y no entran en los totales. */
  cortes: CorteSenal[];
  leidoMs: number;
  error: string | null;
}

/**
 * Paradas de hoy (día de La Paz): las que marcó el ESP32 (1 minuto o más) y las que el jefe anotó en los turnos de esas
 * líneas, comparadas por línea y horas. Incluye la que empezó ayer y sigue abierta o terminó hoy. Aquí no se registra
 * nada: el registro de la parada y su motivo es del jefe de turno, en el módulo Turno.
 */
export const leerParadasHoy = cache(async (): Promise<ParadasHoy> => {
  const supabase = await crearClienteServidor();
  const ahora = Date.now();
  const desde = inicioDiaLaPaz(ahora);
  const [{ data, error }, { data: dispositivos, error: errDisp }] = await Promise.all([
    supabase.from('iot_paradas').select('id, equipo_id, inicio, fin, con_falla')
      .or(`inicio.gte.${desde},fin.is.null,fin.gte.${desde}`)
      .order('inicio', { ascending: false }).limit(300),
    supabase.from('iot_devices').select('equipo_id, equipo:equipos_planta(linea_id)').eq('activo', true),
  ]);
  const esp: ParadaIot[] = paradasVisibles((data ?? []).map((r) => ({
    id: r.id as string,
    equipo_id: r.equipo_id as string,
    inicio: r.inicio as string,
    fin: (r.fin as string | null) ?? null,
    con_falla: !!r.con_falla,
  })), ahora);

  // Extrusoras con ESP32, su línea y desde cuándo mandan datos.
  const equipos: EquipoIot[] = await Promise.all((dispositivos ?? []).flatMap((d) => {
    const linea = unoDe(d.equipo as { linea_id: string | null } | { linea_id: string | null }[] | null)?.linea_id;
    if (!linea) return [];
    return [(async () => {
      const { data: primero } = await supabase.from('iot_telemetry_minute').select('minuto')
        .eq('equipo_id', d.equipo_id as string).order('minuto').limit(1).maybeSingle();
      return { equipo_id: d.equipo_id as string, linea_id: linea, desde_datos: (primero?.minuto as string | undefined) ?? null };
    })()];
  }));
  const cortes = (await Promise.all(equipos.map((e) => cortesDe(supabase, e.equipo_id, desde, ahora)))).flat();
  const lineas = [...new Set(equipos.map((e) => e.linea_id))];
  if (!lineas.length) {
    return { paradas: esp, filas: [], totales: [], turnos: [], equipos, cortes, leidoMs: ahora, error: error?.message ?? errDisp?.message ?? null };
  }

  // Turnos de esas líneas que se cruzan con hoy, y las paradas que el jefe anotó en ellos (sin anular).
  const { data: tp, error: errTurnos } = await supabase.from('turnos_planta')
    .select('id, linea_id, abierto_en, cerrado_en, turno:turnos_plantilla!turnos_planta_turno_id_fkey(nombre)')
    .in('linea_id', lineas).not('abierto_en', 'is', null)
    .or(`cerrado_en.is.null,cerrado_en.gte.${desde}`).lte('abierto_en', new Date(ahora).toISOString())
    .order('abierto_en', { ascending: false }).limit(50);
  const turnos: TurnoIot[] = (tp ?? []).map((t) => ({
    id: t.id as string,
    linea_id: t.linea_id as string,
    nombre: unoDe(t.turno as { nombre: string } | { nombre: string }[] | null)?.nombre ?? 'Turno',
    abierto_en: t.abierto_en as string,
    cerrado_en: (t.cerrado_en as string | null) ?? null,
  }));
  let delTurno: ParadaTurnoIot[] = [];
  let errEventos: string | null = null;
  if (turnos.length) {
    const lineaDe = new Map(turnos.map((t) => [t.id, t.linea_id]));
    const { data: ev, error: e } = await supabase.from('eventos_turno')
      .select('id, turno_id, equipo_id, parada_inicio, parada_fin, minutos, motivo:motivos_planta(nombre)')
      .eq('tipo', 'parada').is('anulado_en', null).in('turno_id', turnos.map((t) => t.id)).limit(500);
    errEventos = e?.message ?? null;
    delTurno = (ev ?? []).map((r) => ({
      id: r.id as string,
      turno_id: r.turno_id as string,
      linea_id: lineaDe.get(r.turno_id as string) ?? '',
      equipo_id: (r.equipo_id as string | null) ?? null,
      inicio: (r.parada_inicio as string | null) ?? null,
      fin: (r.parada_fin as string | null) ?? null,
      minutos: r.minutos == null ? null : Number(r.minutos),
      motivo: unoDe(r.motivo as { nombre: string } | { nombre: string }[] | null)?.nombre ?? null,
    }))
      // Solo las de hoy: las de un turno que empezó ayer y terminaron antes de medianoche no entran.
      .filter((p) => !p.inicio || (p.fin ? Date.parse(p.fin) : ahora) >= Date.parse(desde));
  }
  const { filas, totales } = compararParadas(esp, delTurno, equipos, turnos, ahora);
  return {
    paradas: esp,
    filas,
    totales,
    turnos,
    equipos,
    cortes,
    leidoMs: ahora,
    error: error?.message ?? errDisp?.message ?? errTurnos?.message ?? errEventos,
  };
});

/** Lo que necesita la vista de la extrusora: los minutos de hoy (línea de tiempo) y el rendimiento del turno de su línea. */
export interface VistaMaquinaDatos {
  minutos: { minuto: string; muestras: number; muestras_marcha: number }[];
  desdeMs: number;
  leidoMs: number;
  rendimiento: RendimientoTurno | null;
}

/**
 * Solo lectura. Rendimiento = kg «llenado» del turno abierto (o el último de hoy) de la línea de la extrusora, que anota
 * el jefe en el módulo Turno, ÷ horas de marcha que midieron los ESP32 de esa línea en el mismo turno.
 */
export const leerVistaMaquina = cache(async (equipoId: string): Promise<VistaMaquinaDatos> => {
  const supabase = await crearClienteServidor();
  const ahora = Date.now();
  const desde = inicioDiaLaPaz(ahora);
  const [hoy, { data: equipo }] = await Promise.all([
    minutosHoy(supabase, equipoId, desde),
    supabase.from('equipos_planta').select('linea_id, linea:lineas_planta(nombre)').eq('id', equipoId).maybeSingle(),
  ]);
  const base = { minutos: hoy?.minutos ?? [], desdeMs: Date.parse(desde), leidoMs: ahora, rendimiento: null };
  const lineaId = (equipo?.linea_id as string | null) ?? null;
  if (!lineaId) return base;

  const [{ data: turno }, { data: hermanas }] = await Promise.all([
    supabase.from('turnos_planta').select('id, abierto_en, cerrado_en, turno:turnos_plantilla!turnos_planta_turno_id_fkey(nombre)')
      .eq('linea_id', lineaId).not('abierto_en', 'is', null).lte('abierto_en', new Date(ahora).toISOString())
      .or(`cerrado_en.is.null,cerrado_en.gte.${desde}`).order('abierto_en', { ascending: false }).limit(1).maybeSingle(),
    supabase.from('equipos_planta').select('id, nombre').eq('linea_id', lineaId).ilike('nombre', 'extrusora%').eq('activo', true),
  ]);
  if (!turno) return base;
  const abierto = turno.abierto_en as string;
  const hasta = (turno.cerrado_en as string | null) ?? new Date(ahora).toISOString();
  const ids = (hermanas ?? []).map((h) => h.id as string);
  const [{ data: eventos }, { data: dispositivos }] = await Promise.all([
    supabase.from('eventos_turno').select('kg').eq('turno_id', turno.id as string).eq('tipo', 'llenado').is('anulado_en', null).limit(1000),
    supabase.from('iot_devices').select('equipo_id').in('equipo_id', ids.length ? ids : [equipoId]).eq('activo', true),
  ]);
  const conEsp = [...new Set((dispositivos ?? []).map((d) => d.equipo_id as string))];
  let segundos = 0;
  for (const id of conEsp) {
    for (let pagina = 0; pagina < 2; pagina++) {
      const { data } = await supabase.from('iot_telemetry_minute').select('marcha_s').eq('equipo_id', id)
        .gte('minuto', abierto).lt('minuto', hasta).order('minuto').range(pagina * 1000, pagina * 1000 + 999);
      segundos += (data ?? []).reduce((t, m) => t + Number(m.marcha_s ?? 0), 0);
      if (!data || data.length < 1000) break;
    }
  }
  const nombreDe = new Map((hermanas ?? []).map((h) => [h.id as string, (h.nombre as string).replace(/\s*-\s*/, ' ')]));
  return {
    ...base,
    rendimiento: {
      turno: unoDe(turno.turno as { nombre: string } | { nombre: string }[] | null)?.nombre ?? 'actual',
      linea: unoDe(equipo?.linea as { nombre: string } | { nombre: string }[] | null)?.nombre ?? 'de la extrusora',
      kgLlenado: (eventos ?? []).reduce((t, e) => t + Number(e.kg ?? 0), 0),
      horasMarcha: segundos / 3600,
      extrusoras: conEsp.map((id) => nombreDe.get(id) ?? 'Extrusora'),
      lineaCompleta: conEsp.length < Math.max(ids.length, 1),
      abierto,
    },
  };
});
