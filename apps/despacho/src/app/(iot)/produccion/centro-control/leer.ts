import { detalleError } from '@/lib/errores';
import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import {
  arranquesDesdeMinutos, compararParadas, conLecturaValida, cortesDeSenal, desdeTrasCorte, numerarExtrusoras, paradasVisibles, relojDeFila, separarPruebas,
  HUECO_SENAL_S, TENSION_MIN_V, type CorteSenal, type EquipoIot, type EstadoMedidor, type MinutoIot, type FilaCentro, type FilaComparacion, type ParadaIot, type ParadaTurnoIot, type TotalTurno, type TurnoIot,
} from '@/lib/centroControl';
import { ventanaTurno, type LecturaAnalizador, type ProduccionTurno } from '@/lib/maquina';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Un solo cliente y una sola hora por pedido: así el caché de React reutiliza las lecturas entre el marco, la página y
 * cada lector (auditoría del 20-dic: antes se repetían ~25 consultas por recarga). */
const clienteDelPedido = cache(() => crearClienteServidor());
const ahoraDelPedido = cache(() => Date.now());

/** Lo que el servidor calculó al leer la base: segundos en el estado actual y de marcha hoy, en ese instante. */
export type FilaEnVivo = FilaCentro & {
  /** Horas del horómetro del ESP32 desde su primera muestra en el ERP, y las que ya traía de pruebas. */
  horasDesdeInstalacion: number | null;
  horasPrevias: number | null;
  enEstadoS: number | null;
  marchaHoyS: number | null;
  arranquesHoy: number | null;
  /** El reloj «Desde» volvió a contar tras un corte de señal (estado_desde = primer dato después del corte). */
  trasCorte: boolean;
  /** Analizador: si su lectura es creíble; si no, corriente, tensión, potencia y FP vienen vacíos (auditoría 21-dic). */
  medidor: EstadoMedidor;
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
  const supabase = await clienteDelPedido();
  const [{ data, error }, { data: equipos }] = await Promise.all([
    supabase.rpc('iot_centro_control'),
    supabase.from('equipos_planta').select('id, nombre, potencia_kw, capacidad_kg_h')
      .ilike('nombre', 'extrusora%').eq('activo', true).order('nombre'),
  ]);
  const leidoMs = ahoraDelPedido();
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
  return { extrusoras: numerarExtrusoras(lista), leidoMs, error: error ? detalleError(error) : null };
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
async function conReloj(supabase: Cliente, leidas: FilaCentro[], ahora: number): Promise<FilaEnVivo[]> {
  const desde = inicioDiaLaPaz(ahora);
  return Promise.all(leidas.map(conLecturaValida).map(async (f) => {
    if (!f.captured_at) {
      return { ...f, ...relojDeFila(f), arranquesHoy: null, trasCorte: false, horasDesdeInstalacion: null, horasPrevias: null };
    }
    const [hoy, cortes, inicialS, finLargo] = await Promise.all([
      minutosHoy(supabase, f.equipo_id, desde),
      cortesDe(supabase, f.equipo_id, desde, ahora),
      horometroInicial(supabase, f.equipo_id),
      corteAntesDeHoy(supabase, f, desde),
    ]);
    const nuevoDesde = desdeTrasCorte(f.estado_desde, finLargo ? [...cortes, { fin: finLargo }] : cortes);
    const fila = nuevoDesde ? { ...f, estado_desde: nuevoDesde } : f;
    const previas = inicialS != null ? inicialS / 3600 : null;
    return {
      ...fila,
      ...relojDeFila(fila),
      arranquesHoy: hoy ? arranquesDesdeMinutos(hoy.minutos, hoy.enMarchaAntes) : null,
      trasCorte: !!nuevoDesde,
      horasPrevias: previas,
      horasDesdeInstalacion: f.horas_total != null && previas != null ? Math.max(0, f.horas_total - previas) : null,
    };
  }));
}

/**
 * Horómetro (s) del primer minuto que llegó al ERP: lo que el ESP32 ya traía de pruebas antes de instalarse. Del
 * resumen por minuto, que se guarda siempre (las muestras crudas se borran a los 7 días).
 */
const horometroInicial = cache(async (supabase: Cliente, equipoId: string): Promise<number | null> => {
  const { data } = await supabase.from('iot_telemetry_minute').select('horometro_s_min').eq('equipo_id', equipoId)
    .not('horometro_s_min', 'is', null).order('minuto').limit(1).maybeSingle();
  return data?.horometro_s_min == null ? null : Number(data.horometro_s_min);
});

/**
 * Corte de señal entre el inicio del estado actual y hoy (el estado viene de un día anterior). Primero una consulta
 * barata: si el horómetro avanzó lo mismo que el reloj, no hubo corte. Si faltan 2 min o más, se buscan los huecos en
 * el resumen por minuto (hasta 5 días) y se devuelve el primer dato después del último corte.
 */
const corteAntesDeHoy = cache(async (supabase: Cliente, f: FilaCentro, desde: string): Promise<string | null> => {
  if (f.state !== 'RUNNING' || !f.estado_desde || !f.captured_at || f.horas_total == null || f.estado_desde >= desde) return null;
  const minutoInicio = new Date(Math.floor(Date.parse(f.estado_desde) / 60_000) * 60_000).toISOString();
  const { data: alInicio } = await supabase.from('iot_telemetry_minute').select('horometro_s_min').eq('equipo_id', f.equipo_id)
    .eq('minuto', minutoInicio).maybeSingle();
  if (alInicio?.horometro_s_min == null) return null;
  // Margen de 1 min por tomar el horómetro al minuto.
  const relojS = (Date.parse(f.captured_at) - Date.parse(f.estado_desde)) / 1000 - 60;
  const horometroS = f.horas_total * 3600 - Number(alInicio.horometro_s_min);
  if (relojS - horometroS < HUECO_SENAL_S) return null;
  // Del más nuevo hacia atrás (auditoría 21-dic): en una campaña de más de ~5 días el corte que importa es el último, y
  // leer desde el inicio del estado agotaba las 8 páginas antes de llegar a él.
  const minutos: MinutoIot[] = [];
  for (let pagina = 0; pagina < 8; pagina++) {
    const { data } = await supabase.from('iot_telemetry_minute').select('minuto, horometro_s_min, horometro_s_max')
      .eq('equipo_id', f.equipo_id).gte('minuto', f.estado_desde).lt('minuto', desde).order('minuto', { ascending: false })
      .range(pagina * 1000, pagina * 1000 + 999);
    minutos.push(...((data ?? []) as MinutoIot[]));
    if (!data || data.length < 1000) break;
  }
  minutos.reverse();
  const fin = cortesDeSenal(f.equipo_id, minutos, null, Date.parse(desde)).filter((c) => c.fin)
    .map((c) => c.fin as string).sort().pop();
  if (!fin) return null;
  const { data: primero } = await supabase.from('iot_telemetry_raw').select('captured_at').eq('equipo_id', f.equipo_id)
    .gte('captured_at', fin).lt('captured_at', new Date(Date.parse(fin) + 60_000).toISOString()).order('captured_at').limit(1).maybeSingle();
  return typeof primero?.captured_at === 'string' ? new Date(primero.captured_at).toISOString() : fin;
});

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
  const supabase = await clienteDelPedido();
  const ahora = ahoraDelPedido();
  const desde = inicioDiaLaPaz(ahora);
  const [{ data, error }, { data: dispositivos, error: errDisp }] = await Promise.all([
    supabase.from('iot_paradas').select('id, equipo_id, inicio, fin, con_falla')
      .or(`inicio.gte.${desde},fin.is.null,fin.gte.${desde}`)
      .order('inicio', { ascending: false }).limit(300),
    supabase.from('iot_devices').select('equipo_id, estado, equipo:equipos_planta(linea_id)').eq('activo', true),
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
    return { paradas: esp, filas: [], totales: [], turnos: [], equipos, cortes, leidoMs: ahora, error: (error ? detalleError(error) : null) ?? errDisp ? detalleError(errDisp) : null };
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
    errEventos = e ? detalleError(e) : null;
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
  // Un dispositivo en pruebas no se compara con el turno: sus paradas se muestran como lecturas de prueba.
  const enServicio = new Set((dispositivos ?? []).filter((d) => d.estado === 'operativo_validado').map((d) => d.equipo_id as string));
  const { filas, totales } = separarPruebas(compararParadas(esp.filter((p) => enServicio.has(p.equipo_id)), delTurno, equipos.filter((e) => enServicio.has(e.equipo_id)), turnos, ahora),
    esp.filter((p) => !enServicio.has(p.equipo_id)), equipos, ahora);
  return {
    paradas: esp,
    filas,
    totales,
    turnos,
    equipos,
    cortes,
    leidoMs: ahora,
    error: (error ? detalleError(error) : null) ?? (errDisp ? detalleError(errDisp) : null) ?? (errTurnos ? detalleError(errTurnos) : null) ?? errEventos,
  };
});

/** Lo que necesita la vista de la extrusora: los minutos de hoy (línea de tiempo) y la producción del turno de su línea. */
export interface VistaMaquinaDatos {
  minutos: { minuto: string; muestras: number; muestras_marcha: number }[];
  desdeMs: number;
  leidoMs: number;
  produccion: ProduccionTurno | null;
  /** Hay un turno abierto en la línea de la extrusora (para el aviso «en marcha sin turno abierto»). */
  turnoAbierto: boolean;
  linea: string | null;
  /** Frecuencia y corriente por fase de la última muestra (van en el mensaje del ESP32, no en columnas). */
  analizador: LecturaAnalizador | null;
}

/**
 * Solo lectura. Producción = sacos envasados y contados en el turno de la línea (eventos «envasado» no estimados) ÷
 * horas transcurridas del horario del turno (fecha + hora de inicio y fin, no la hora en que el jefe abrió o cerró).
 * Turno = el que tiene a «ahora» dentro de su horario, o el último que terminó hoy.
 */
export const leerVistaMaquina = cache(async (equipoId: string): Promise<VistaMaquinaDatos> => {
  const supabase = await clienteDelPedido();
  const ahora = ahoraDelPedido();
  const desde = inicioDiaLaPaz(ahora);
  const [hoy, { data: equipo }, analizador] = await Promise.all([
    minutosHoy(supabase, equipoId, desde),
    supabase.from('equipos_planta').select('linea_id, linea:lineas_planta(nombre)').eq('id', equipoId).maybeSingle(),
    leerAnalizador(supabase, equipoId),
  ]);
  const linea = unoDe(equipo?.linea as { nombre: string } | { nombre: string }[] | null)?.nombre ?? null;
  const base: VistaMaquinaDatos = { minutos: hoy?.minutos ?? [], desdeMs: Date.parse(desde), leidoMs: ahora, produccion: null, turnoAbierto: false, linea, analizador };
  const lineaId = (equipo?.linea_id as string | null) ?? null;
  if (!lineaId) return base;

  const { data: turnos } = await supabase.from('turnos_planta')
    .select('id, fecha, abierto_en, cerrado_en, hora_inicio, hora_fin, plantilla:turnos_plantilla!turnos_planta_turno_id_fkey(nombre, hora_inicio, hora_fin)')
    .eq('linea_id', lineaId).not('abierto_en', 'is', null).order('fecha', { ascending: false }).limit(8);
  type Fila = { id: string; nombre: string; inicioMs: number; finMs: number };
  const lista: Fila[] = (turnos ?? []).flatMap((t) => {
    const p = unoDe(t.plantilla as { nombre: string; hora_inicio: string; hora_fin: string } | { nombre: string; hora_inicio: string; hora_fin: string }[] | null);
    const hi = (t.hora_inicio as string | null) ?? p?.hora_inicio;
    const hf = (t.hora_fin as string | null) ?? p?.hora_fin;
    if (!t.fecha || !hi || !hf) return [];
    return [{ id: t.id as string, nombre: p?.nombre ?? 'actual', ...ventanaTurno(t.fecha as string, hi, hf) }];
  });
  const turnoAbierto = (turnos ?? []).some((t) => t.cerrado_en == null);
  const turno = lista.find((t) => t.inicioMs <= ahora && ahora < t.finMs)
    ?? lista.filter((t) => t.finMs <= ahora && t.finMs > Date.parse(desde)).sort((a, b) => b.finMs - a.finMs)[0];
  if (!turno) return { ...base, turnoAbierto };

  const { data: envasado } = await supabase.from('eventos_turno').select('kg, unidades').eq('turno_id', turno.id)
    .eq('tipo', 'envasado').eq('estimada', false).is('anulado_en', null).limit(1000);
  return {
    ...base,
    turnoAbierto,
    produccion: {
      turno: turno.nombre,
      linea: linea ?? 'de la extrusora',
      kgEnvasado: (envasado ?? []).reduce((t, e) => t + Number(e.kg ?? 0), 0),
      sacos: (envasado ?? []).reduce((t, e) => t + Number(e.unidades ?? 0), 0),
      horasTurno: Math.max(0, Math.min(ahora, turno.finMs) - turno.inicioMs) / 3_600_000,
      inicio: new Date(turno.inicioMs).toISOString(),
      fin: new Date(turno.finMs).toISOString(),
    },
  };
});

/**
 * Última muestra del ESP32 con lo que el analizador manda solo dentro del mensaje (firmware 1.6.0): frecuencia, corriente
 * de cada fase y su estado. Si la tensión de esa muestra es menor a TENSION_MIN_V, no se usa nada.
 */
async function leerAnalizador(supabase: Cliente, equipoId: string): Promise<LecturaAnalizador | null> {
  const { data } = await supabase.from('iot_telemetry_raw')
    .select('captured_at, motor_voltage_v, hz:payload->>motor_frequency_hz, ia:payload->>motor_ia_a, ib:payload->>motor_ib_a, ic:payload->>motor_ic_a, estado:payload->>meter_status')
    .eq('equipo_id', equipoId).order('captured_at', { ascending: false }).limit(1).maybeSingle();
  if (!data) return null;
  const num = (v: unknown) => (v == null || v === '' || !Number.isFinite(Number(v)) ? null : Number(v));
  const tension = num(data.motor_voltage_v);
  const valida = tension != null && tension >= TENSION_MIN_V;
  return {
    captured_at: typeof data.captured_at === 'string' ? data.captured_at : null,
    estado: typeof data.estado === 'string' ? data.estado : null,
    frecuencia_hz: valida ? num(data.hz) : null,
    fases_a: valida ? [num(data.ia), num(data.ib), num(data.ic)] : null,
  };
}
