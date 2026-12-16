import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import {
  arranquesDesdeMinutos, compararParadas, numerarExtrusoras, paradasVisibles, relojDeFila,
  type EquipoIot, type FilaCentro, type FilaComparacion, type ParadaIot, type ParadaTurnoIot, type TotalTurno, type TurnoIot,
} from '@/lib/centroControl';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lo que el servidor calculó al leer la base: segundos en el estado actual y de marcha hoy, en ese instante. */
export type FilaEnVivo = FilaCentro & { enEstadoS: number | null; marchaHoyS: number | null; arranquesHoy: number | null };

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
 * Reloj en vivo de cada fila (relojDeFila: sin consultas extra) y arranques de hoy desde el resumen por minuto.
 */
async function conReloj(supabase: Cliente, filas: FilaCentro[], ahora: number): Promise<FilaEnVivo[]> {
  const desde = inicioDiaLaPaz(ahora);
  return Promise.all(filas.map(async (f) => {
    const reloj = relojDeFila(f);
    if (!f.captured_at) return { ...f, ...reloj, arranquesHoy: null };
    return { ...f, ...reloj, arranquesHoy: await arranques(supabase, f.equipo_id, desde) };
  }));
}

/** Arranques de hoy: minutos de hoy (en páginas de 1.000) y el último minuto de antes para saber cómo empezó el día. */
async function arranques(supabase: Cliente, equipoId: string, desde: string): Promise<number | null> {
  const { data: antes } = await supabase.from('iot_telemetry_minute').select('muestras, muestras_marcha')
    .eq('equipo_id', equipoId).lt('minuto', desde).order('minuto', { ascending: false }).limit(1).maybeSingle();
  const minutos: { muestras: number; muestras_marcha: number }[] = [];
  for (let pagina = 0; pagina < 3; pagina++) {
    const { data, error } = await supabase.from('iot_telemetry_minute').select('muestras, muestras_marcha')
      .eq('equipo_id', equipoId).gte('minuto', desde).order('minuto').range(pagina * 1000, pagina * 1000 + 999);
    if (error) return null;
    minutos.push(...((data ?? []) as { muestras: number; muestras_marcha: number }[]));
    if (!data || data.length < 1000) break;
  }
  const enMarchaAntes = !!antes && (antes.muestras_marcha as number) >= (antes.muestras as number) && (antes.muestras as number) > 0;
  return arranquesDesdeMinutos(minutos, enMarchaAntes);
}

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
  const lineas = [...new Set(equipos.map((e) => e.linea_id))];
  if (!lineas.length) {
    return { paradas: esp, filas: [], totales: [], turnos: [], equipos, leidoMs: ahora, error: error?.message ?? errDisp?.message ?? null };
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
    leidoMs: ahora,
    error: error?.message ?? errDisp?.message ?? errTurnos?.message ?? errEventos,
  };
});
