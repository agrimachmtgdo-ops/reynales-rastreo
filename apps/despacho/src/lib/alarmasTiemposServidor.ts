import { detalleError } from './errores.ts';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { filtrarArea, periodoAnterior, type AvisosResumen, type FilaTiempo, type FiltrosTiempos } from './alarmasTiempos';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : detalleError(m));

/** Filas del período (con el filtro de área), las del período anterior y la tarjeta de avisos. */
export async function cargarTiempos(supabase: Cliente, f: FiltrosTiempos): Promise<{
  filas: FilaTiempo[]; anteriores: FilaTiempo[]; avisos: AvisosResumen | null; error: string | null;
}> {
  const ant = periodoAnterior(f);
  const [actual, previo, avisos] = await Promise.all([
    supabase.rpc('alarmas_tiempos_detalle', { p_desde: f.desde, p_hasta: f.hasta }),
    supabase.rpc('alarmas_tiempos_detalle', { p_desde: ant.desde, p_hasta: ant.hasta }),
    supabase.rpc('alarmas_avisos_resumen', { p_desde: f.desde, p_hasta: f.hasta }),
  ]);
  const error = actual.error ?? previo.error ?? avisos.error;
  if (error) return { filas: [], anteriores: [], avisos: null, error: amable(error.message) };
  return {
    filas: filtrarArea((actual.data ?? []) as FilaTiempo[], f.area),
    anteriores: filtrarArea((previo.data ?? []) as FilaTiempo[], f.area),
    avisos: avisos.data as AvisosResumen,
    error: null,
  };
}
