import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { circuitosCarga } from '@/lib/circuitosCarga';
import { falloAlmacen } from '@/lib/almacenesServidor';
import { leerYoVl } from '@/lib/ventaLocal';
import { renglones, type Panorama } from '@/lib/almacenesV22';
import MarcoV22 from './Marco';
import Preparacion, { type Vista } from './Preparacion';
import type { Cargas, Cuadrilla, DocumentoCarga } from './tiposCarga';

export interface PlantaVl { unidad_id: string; planta: string; activa: boolean }
/** El diseño V2.2 es de Yacuiba; otra planta conserva su pantalla de carga. */
export const plantaYacuiba = (p: PlantaVl[]) => p.find((x) => /^yacuiba\b/i.test(x.planta.trim()));

/** Almacenes › Preparación y carga: exportaciones, ventas locales, historial y Portería en una sola pantalla. */
export default async function PaginaCarga({ vista, abrir }: { vista: Vista; abrir?: string }) {
  const s = await crearClienteServidor();
  const [{ data: permisos }, yoR, plR] = await Promise.all([consultarPermisos(s), s.rpc('vl_yo'), s.rpc('vl_plantas_lista')]);
  const yo = leerYoVl(yoR.data), unidad = plantaYacuiba((plR.data ?? []) as PlantaVl[])?.unidad_id ?? null;
  const canales = circuitosCarga(permisos, yo.carga || yo.ve || yo.porteria, vista === 'local' ? 'local' : 'exportacion').map((c) => c.id), local = canales.includes('local') && !!unidad, exporta = canales.includes('exportacion') || !local;
  const nada = Promise.resolve({ data: [], error: null });
  const [ex, lo, ca, pan, op] = await Promise.all([exporta ? s.rpc('alm_carga_lista', { p_canal: 'exportacion' }) : nada, local ? s.rpc('alm_carga_lista', { p_canal: 'local', p_unidad: unidad }) : nada,
    s.rpc('alm_cargas', { p_solo_patio: false, p_unidad: unidad }), s.rpc('alm_panorama'), permisos.registraCarga ? s.rpc('estiba_opciones') : nada]);
  const mal = ex.error ?? lo.error ?? ca.error, p = pan.data as Panorama | null;
  // Con un conteo abierto quien cuenta no recibe saldos: la barra y el «queda en almacén» se omiten.
  const existencias = p ? renglones(p).dentro.map((x) => ({ grupo: x.grupo, lote_id: x.lote_id, presentacion: x.presentacion, kg: x.kg, libres: x.libres, libreKg: x.libreKg })) : null;
  const lotesBase = p ? Object.fromEntries(p.lotes.map((l) => [l.producto_id, l.base_id])) : {};
  return (<><AvisoLectura /><MarcoV22>
    <Preparacion inicial={vista} abrir={abrir ?? ''} error={mal ? falloAlmacen('pudieron leer las cargas', mal) : null} exportacion={exporta ? ((ex.data ?? []) as DocumentoCarga[]) : null} local={local ? ((lo.data ?? []) as DocumentoCarga[]) : null}
      historial={ca.data as Cargas | null} existencias={existencias} base={lotesBase} cuadrillas={((op.data as { cuadrillas?: Cuadrilla[] } | null)?.cuadrillas ?? []).filter((c) => c.tipo === 'externa')} carga={permisos.registraCarga} porteriaLocal={yo.porteria} />
  </MarcoV22></>);
}
