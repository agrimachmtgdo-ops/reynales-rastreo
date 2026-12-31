import { avisoConteoAbierto } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { leerFiltrosResumen } from '@/lib/resumenProductoLotes';
import { cargarResumenProducto } from '@/lib/resumenProductoLotesServidor';
import PestanasLotes from '../PestanasLotes';
import VistaResumenProducto from './VistaResumen';

export const dynamic = 'force-dynamic';

/** Lotes → Resumen por producto: saldo inicial, ingresos, ajustes, salidas y saldo final de cada producto y calibre. */
export default async function PaginaResumenProducto({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const enConteo = await avisoConteoAbierto('Resumen por producto');
  if (enConteo) return enConteo;
  const hoy = hoyBolivia();
  const f = leerFiltrosResumen(await searchParams, hoy);
  const supabase = await crearClienteServidor();
  const { resultado, comparado, error } = await cargarResumenProducto(supabase, f, hoy);
  return <><AvisoLectura /><VistaResumenProducto f={f} r={resultado} comparado={comparado} error={error} hoy={hoy} pestanas={<PestanasLotes activa="resumen" />} /></>;
}
