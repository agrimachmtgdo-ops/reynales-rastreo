import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { arranquesDesdeMinutos, paradasVisibles, type FilaCentro, type ParadaIot } from '@/lib/centroControl';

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
  return { extrusoras: lista.map((e, i) => ({ ...e, n: i + 1 })), leidoMs, error: error?.message ?? null };
});

/** Inicio del día de hoy en La Paz (UTC−4, sin horario de verano) como ISO UTC. */
function inicioDiaLaPaz(ahoraMs: number): string {
  const laPaz = new Date(ahoraMs - 4 * 3_600_000);
  return new Date(Date.UTC(laPaz.getUTCFullYear(), laPaz.getUTCMonth(), laPaz.getUTCDate()) + 4 * 3_600_000).toISOString();
}

/**
 * Segundos exactos para el reloj en vivo, en el instante de la lectura: en el estado actual (desde estado_desde) y de
 * marcha hoy (horómetro de la última lectura menos el primero de hoy, más lo que lleva operando desde esa lectura).
 * Si falta el horómetro, se queda con horas_hoy de la base. Arranques de hoy desde el resumen por minuto.
 */
async function conReloj(supabase: Cliente, filas: FilaCentro[], ahora: number): Promise<FilaEnVivo[]> {
  const desde = inicioDiaLaPaz(ahora);
  return Promise.all(filas.map(async (f) => {
    const enEstadoS = f.estado_desde ? Math.max(0, (ahora - Date.parse(f.estado_desde)) / 1000) : null;
    if (!f.captured_at) return { ...f, enEstadoS, marchaHoyS: null, arranquesHoy: null };
    const [{ data: ultimo }, { data: primero }, arranquesHoy] = await Promise.all([
      supabase.from('iot_latest_state').select('run_seconds_total').eq('equipo_id', f.equipo_id).maybeSingle(),
      supabase.from('iot_telemetry_raw').select('run_seconds_total').eq('equipo_id', f.equipo_id)
        .gte('captured_at', desde).not('run_seconds_total', 'is', null).order('captured_at').limit(1).maybeSingle(),
      arranques(supabase, f.equipo_id, desde),
    ]);
    const total = ultimo?.run_seconds_total as number | null | undefined;
    const inicio = primero?.run_seconds_total as number | null | undefined;
    let marchaHoyS: number | null = null;
    if (total != null && inicio != null && total >= inicio) {
      const despues = f.state === 'RUNNING' ? Math.max(0, (ahora - Date.parse(f.captured_at)) / 1000) : 0;
      marchaHoyS = total - inicio + despues;
    }
    return { ...f, enEstadoS, marchaHoyS, arranquesHoy };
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

/**
 * Paradas de hoy (día de La Paz) que marcó el ESP32, de 1 minuto o más, con su motivo, y la lista de motivos de parada
 * del ERP para que el jefe de turno elija. Incluye la que empezó ayer y sigue abierta o terminó hoy.
 */
export const leerParadasHoy = cache(async (): Promise<{
  paradas: ParadaIot[]; motivos: { id: string; nombre: string }[]; leidoMs: number; error: string | null;
}> => {
  const supabase = await crearClienteServidor();
  const ahora = Date.now();
  const desde = inicioDiaLaPaz(ahora);
  const [{ data, error }, { data: motivos }] = await Promise.all([
    supabase.from('iot_paradas')
      .select('id, equipo_id, inicio, fin, con_falla, motivo_id, nota, evento_turno_id, turno_aviso, motivos_planta(nombre), eventos_turno(anulado_en)')
      .or(`inicio.gte.${desde},fin.is.null,fin.gte.${desde}`)
      .order('inicio', { ascending: false }).limit(300),
    supabase.from('motivos_planta').select('id, nombre').eq('tipo', 'parada').eq('activo', true).order('orden').order('nombre'),
  ]);
  const lista: ParadaIot[] = (data ?? []).map((r) => {
    const fila = r as Record<string, unknown>;
    const motivo = unoDe(fila.motivos_planta as { nombre: string } | { nombre: string }[] | null);
    const evento = unoDe(fila.eventos_turno as { anulado_en: string | null } | { anulado_en: string | null }[] | null);
    return {
      id: fila.id as string,
      equipo_id: fila.equipo_id as string,
      inicio: fila.inicio as string,
      fin: (fila.fin as string | null) ?? null,
      con_falla: !!fila.con_falla,
      motivo_id: (fila.motivo_id as string | null) ?? null,
      motivo: motivo?.nombre ?? null,
      nota: (fila.nota as string | null) ?? null,
      evento_turno_id: (fila.evento_turno_id as string | null) ?? null,
      evento_anulado: !!evento?.anulado_en,
      turno_aviso: (fila.turno_aviso as string | null) ?? null,
    };
  });
  return {
    paradas: paradasVisibles(lista, ahora),
    motivos: (motivos ?? []).map((m) => ({ id: m.id as string, nombre: m.nombre as string })),
    leidoMs: ahora,
    error: error?.message ?? null,
  };
});

/** ¿Puede poner el motivo de una parada? (jefe de turno o tableta de planta, producción, administrador). */
export const leerOperaPlanta = cache(async (): Promise<boolean> => {
  const { data } = await consultarPermisos(await crearClienteServidor());
  return data.operaPlanta;
});
