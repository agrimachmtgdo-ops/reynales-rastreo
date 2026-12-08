import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { todasLasFilas } from './paginar';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Etapas que significan que el camión ya salió de fábrica. */
export const SALIO = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'];
export const BLOQUE = 200;

const sumarDia = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
/** Límites de un período de fechas de Bolivia (UTC-4), como instantes. */
export const limitesPeriodo = (desde: string, hasta: string) => ({ ini: `${desde}T00:00:00-04:00`, fin: `${sumarDia(hasta)}T00:00:00-04:00` });

/**
 * Camiones del tramo 1 que salieron de fábrica en el período, con la hora de salida.
 * Salida = primer avance del camión fuera de «programado» (igual que en Operación). Un camión que
 * salió antes del período y cambió de etapa dentro de él no se cuenta.
 */
export async function salidasDeFabrica(supabase: Cliente, desde: string, hasta: string): Promise<{ salidas: Map<string, string>; error?: string }> {
  return salidasDeTramo(supabase, desde, hasta, 1);
}

/** Etapas que significan que un camión del tramo 2 ya salió del transbordo. */
export const SALIO_TRANSBORDO = ['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'];

/**
 * Camiones que salieron en el período: tramo 1 desde fábrica (SALIO) o tramo 2 en adelante desde el
 * transbordo (SALIO_TRANSBORDO). Misma regla de fecha que public.viajes_costos.
 */
export async function salidasDeTramo(supabase: Cliente, desde: string, hasta: string, tramo: 1 | 2): Promise<{ salidas: Map<string, string>; error?: string }> {
  const etapas = tramo === 1 ? SALIO : SALIO_TRANSBORDO;
  const { ini, fin } = limitesPeriodo(desde, hasta);
  // En páginas: la base corta cada consulta en 1.000 filas (R1, QA-R8).
  const { filas: data, error } = await todasLasFilas((d, h) => supabase.from('eventos').select('id, asignacion_id, asignacion:asignaciones!inner(tramo)')
    .eq('tipo', 'cambio_etapa').in('etapa_nueva', etapas)
    .filter('asignacion.tramo', tramo === 1 ? 'eq' : 'gte', tramo === 1 ? 1 : 2)
    .gte('ocurrido_en', ini).lt('ocurrido_en', fin).order('id').range(d, h));
  if (error) return { salidas: new Map(), error };
  const candidatos = [...new Set(data.map((e) => e.asignacion_id as string))];
  const primera = new Map<string, string>();
  for (let i = 0; i < candidatos.length; i += BLOQUE) {
    const { filas: ev, error: e } = await todasLasFilas((d, h) => supabase.from('eventos').select('id, asignacion_id, ocurrido_en')
      .eq('tipo', 'cambio_etapa').in('etapa_nueva', etapas).in('asignacion_id', candidatos.slice(i, i + BLOQUE)).order('id').range(d, h));
    if (e) return { salidas: new Map(), error: e };
    for (const x of ev) {
      const prev = primera.get(x.asignacion_id);
      if (!prev || x.ocurrido_en < prev) primera.set(x.asignacion_id, x.ocurrido_en);
    }
  }
  const iniMs = Date.parse(ini);
  const finMs = Date.parse(fin);
  return { salidas: new Map([...primera].filter(([, s]) => Date.parse(s) >= iniMs && Date.parse(s) < finMs)) };
}
