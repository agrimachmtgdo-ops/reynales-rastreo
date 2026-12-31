import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { falloAlmacen } from '@/lib/almacenesServidor';
import { hoyBolivia } from '@/lib/reportes';
import { leerPeticionK, type DatosKardex } from '@/lib/kardexV22';
import MarcoV22 from '../../almacen/v22/Marco';
import Kardex from './Kardex';

export const dynamic = 'force-dynamic';

/** Almacenes › Kardex: ingreso, egreso y saldo acumulado de un producto. «Kardex general» conserva la consulta por todos los lotes. */
export default async function PaginaKardex({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const p = await searchParams;
  // Los enlaces guardados de la consulta anterior siguen llegando a ella.
  if (['clase', 'ajustes', 'referencia', 'usuario', 'ubicacion', 'desde_hora', 'hasta_hora'].some((x) => p[x]) || (p.lote && !p.producto)) redirect(`/lotes/movimientos/general?${new URLSearchParams(Object.entries(p).filter((x): x is [string, string] => typeof x[1] === 'string'))}`);
  const enConteo = await avisoConteoAbierto('Kardex');
  if (enConteo) return enConteo;
  const hoy = hoyBolivia(), q = leerPeticionK(p, hoy), s = await crearClienteServidor(), pide = (id: string | null) => s.rpc('alm_kardex', { p_producto: id, p_desde: q.desde, p_hasta: q.hasta });
  const [lista, uno] = await Promise.all([pide(null), q.producto ? pide(q.producto) : null]), productos = ((lista.data as { productos?: { id: string; nombre: string }[] } | null)?.productos ?? []);
  if (!q.producto) q.producto = productos[0]?.id ?? '';
  const r = uno ?? (q.producto ? await pide(q.producto) : null), mal = lista.error ?? r?.error;
  return (<><AvisoLectura /><MarcoV22><Kardex key={`${q.producto}${q.desde}${q.hasta}${q.de}`} q0={q} hoy={hoy} productos={productos} d={(r?.data ?? null) as DatosKardex | null} error={mal ? falloAlmacen('pudo leer el Kardex', mal) : null} /></MarcoV22></>);
}
