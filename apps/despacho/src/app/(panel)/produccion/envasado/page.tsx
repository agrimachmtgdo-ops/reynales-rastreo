import AvisoLectura from '@/componentes/AvisoLectura';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import PantallaEnvasado from './PantallaEnvasado';

export const dynamic = 'force-dynamic';

/** Producción › Envasado (obs. 44): envasar harina de un silo sin turno abierto. Planta, producción o administrador. */
export default async function PaginaEnvasado({ searchParams }: { searchParams: Promise<{ linea?: string; silo?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.operaPlanta) redirect('/produccion');
  return <><AvisoLectura /><PantallaEnvasado silo={sp.silo} linea={sp.linea} volver={{ href: '/produccion/silos', texto: 'Conteo de silos' }} /></>;
}
