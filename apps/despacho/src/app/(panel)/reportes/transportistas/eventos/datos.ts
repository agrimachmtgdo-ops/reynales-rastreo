import { detalleError } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { normalizarEventos, rangoMes, TIPOS_EVENTO, type DatosEventos, type EstadoEvento, type TipoEvento } from '@/lib/liquidacion';

const uuid = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);

export interface FiltrosEventos { mes: string; desde: string; hasta: string; parcial: boolean; transportista?: string; tipo?: TipoEvento; estado?: EstadoEvento }

/** Filtros de «Eventos y liquidación»: mes (el actual por defecto), transportista, tipo y estado. */
export function leerFiltrosEventos(p: Record<string, string | string[] | undefined>): FiltrosEventos {
  const hoy = hoyBolivia();
  const actual = hoy.slice(0, 7);
  const mes = typeof p.mes === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(p.mes) && p.mes <= actual ? p.mes : actual;
  const { desde, hasta } = rangoMes(mes);
  const tipo = TIPOS_EVENTO.includes(p.tipo as TipoEvento) ? (p.tipo as TipoEvento) : undefined;
  const estado = (['por_revisar', 'confirmado', 'justificado'] as EstadoEvento[]).includes(p.estado as EstadoEvento) ? (p.estado as EstadoEvento) : undefined;
  return { mes, desde, hasta: hasta > hoy ? hoy : hasta, parcial: hasta > hoy, transportista: uuid(p.transportista) ? p.transportista : undefined, tipo, estado };
}

export function parametrosEventos(f: Partial<FiltrosEventos>): string {
  const q = new URLSearchParams();
  if (f.mes) q.set('mes', f.mes);
  if (f.transportista) q.set('transportista', f.transportista);
  if (f.tipo) q.set('tipo', f.tipo);
  if (f.estado) q.set('estado', f.estado);
  return q.toString();
}

export async function cargarEventos(desde: string, hasta: string): Promise<{ datos: DatosEventos | null; error: string | null }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('eventos_transportistas', { p_desde: desde, p_hasta: hasta });
  if (error) return { datos: null, error: error.message.includes('Could not find the function') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error) };
  return { datos: normalizarEventos(data), error: null };
}
