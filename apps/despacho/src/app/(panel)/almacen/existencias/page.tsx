import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { falloAlmacen } from '@/lib/almacenesServidor';
import type { Panorama } from '@/lib/almacenesV22';
import MarcoV22 from '../v22/Marco';
import Existencias from './Existencias';

export const dynamic = 'force-dynamic';

/** Almacenes › Existencias: cuánto hay de cada producto, a granel y envasado, y cuánto de eso se puede despachar. */
export default async function PaginaExistenciasAlmacen() {
  const aviso = (await avisoSinAcceso('/almacen/existencias')) ?? (await avisoConteoAbierto('Existencias'));
  if (aviso) return aviso;
  const { data, error } = await (await crearClienteServidor()).rpc('alm_panorama');
  return <><AvisoLectura /><MarcoV22><Existencias p={data as Panorama | null} error={error ? falloAlmacen('pudieron leer las existencias', error) : null} /></MarcoV22></>;
}
