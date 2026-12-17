import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { etapasCamion, PLAZOS_ETAPAS, type FilaEtapas, type Plazos, type ResumenEtapas } from './etapasCamion';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Barra de etapas de los camiones pedidos (public.etapas_camion, para todo el personal y sin montos).
 * Si la migración aún no está aplicada, devuelve un mapa vacío y la ficha se ve como antes.
 */
export async function cargarEtapasCamion(supabase: Cliente, ids: string[]): Promise<Map<string, ResumenEtapas>> {
  if (ids.length === 0) return new Map();
  const [{ data, error }, { data: conf }] = await Promise.all([
    supabase.rpc('etapas_camion', { p_ids: ids.slice(0, 200) }),
    supabase.from('configuracion').select('clave, valor').in('clave', ['camion_sin_llegada_h', 'carga_sin_cerrar_h']),
  ]);
  if (error || !data) return new Map();
  const valor = (clave: string, defecto: number) => {
    const v = Number((conf ?? []).find((c: { clave: string; valor: unknown }) => c.clave === clave)?.valor);
    return Number.isFinite(v) && v > 0 ? v : defecto;
  };
  const plazos: Plazos = {
    ...PLAZOS_ETAPAS,
    sinLlegadaH: valor('camion_sin_llegada_h', PLAZOS_ETAPAS.sinLlegadaH),
    sinCerrarH: valor('carga_sin_cerrar_h', PLAZOS_ETAPAS.sinCerrarH),
  };
  const ahora = Date.now();
  return new Map((data as FilaEtapas[]).map((f) => [f.asignacion_id, etapasCamion(f, ahora, plazos)]));
}
