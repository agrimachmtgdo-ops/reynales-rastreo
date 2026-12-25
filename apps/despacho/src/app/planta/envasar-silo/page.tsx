import AvisoLectura from '@/componentes/AvisoLectura';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import PantallaEnvasado from '@/app/(panel)/produccion/envasado/PantallaEnvasado';

export const dynamic = 'force-dynamic';

/**
 * Ruta anterior del envasado desde silo (obs. 44): la pantalla vive ahora en Producción › Envasado.
 * La cuenta «planta» (tableta) no entra al panel de producción y la sigue viendo aquí; los demás van a la nueva.
 */
export default async function PaginaEnvasarSilo({ searchParams }: { searchParams: Promise<{ linea?: string; silo?: string; abierto?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.soloPlanta) {
    const q = new URLSearchParams();
    if (sp.silo) q.set('silo', sp.silo);
    if (sp.linea) q.set('linea', sp.linea);
    if (sp.abierto) q.set('abierto', sp.abierto);
    redirect(`/produccion/envasado${q.size ? `?${q}` : ''}`);
  }
  return <><AvisoLectura /><PantallaEnvasado silo={sp.silo} linea={sp.linea} abierto={sp.abierto} ruta="/planta/envasar-silo" volver={{ href: '/planta', texto: 'Turnos' }} /></>;
}
