import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { falloAlmacen } from '@/lib/almacenesServidor';
import type { Jornada, PanelInventario } from '@/lib/inventarioV22';
import MarcoV22 from '../v22/Marco';
import Inventario from './Inventario';

export const dynamic = 'force-dynamic';

/** Almacenes › Inventario físico: conteo sin saldos, conciliación, ajustes con aprobación independiente y actas. */
export default async function PaginaInventarioFisico({ searchParams }: { searchParams: Promise<{ ver?: string }> }) {
  const aviso = await avisoSinAcceso('/almacen/inventario');
  if (aviso) return aviso;
  const { ver } = await searchParams, s = await crearClienteServidor();
  const [inv, prods] = await Promise.all([s.rpc('alm_inventario'), s.from('productos').select('id, nombre').eq('activo', true).order('nombre')]), d = inv.data as PanelInventario | null;
  const act = d?.actual ? await s.rpc('alm_jornada_ver', { p_id: d.actual }) : null, mal = inv.error ?? act?.error;
  return (<><AvisoLectura /><MarcoV22>
    <Inventario inicial={ver ?? ''} d={d} j={(act?.data ?? null) as Jornada | null} productos={(prods.data ?? []) as { id: string; nombre: string }[]} error={mal ? falloAlmacen('pudo leer el inventario físico', mal) : null} />
  </MarcoV22></>);
}
