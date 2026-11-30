import { hoyBolivia, leerFiltros } from '@/lib/reportes';
import { esEstadoViaje, type EstadoViaje } from '@/lib/viajes';

/** Filtros del detalle de viajes: por defecto, hoy (un solo día) y todos los estados. */
export function leerFiltrosViajes(p: Record<string, string | string[] | undefined>) {
  const hoy = hoyBolivia();
  const desde = typeof p.desde === 'string' && p.desde ? p.desde : hoy;
  const hasta = typeof p.hasta === 'string' && p.hasta ? p.hasta : desde;
  const f = leerFiltros({ ...p, desde, hasta });
  const estado: EstadoViaje = esEstadoViaje(p.estado) ? p.estado : 'todos';
  return { desde: f.desde, hasta: f.hasta, transportista: f.transportista, estado };
}

export function parametrosViajes(f: ReturnType<typeof leerFiltrosViajes>): string {
  const q = new URLSearchParams({ desde: f.desde, hasta: f.hasta });
  if (f.transportista) q.set('transportista', f.transportista);
  if (f.estado !== 'todos') q.set('estado', f.estado);
  return q.toString();
}
