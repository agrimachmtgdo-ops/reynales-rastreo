import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { fechaLarga } from '@/lib/turnos';
import LineasAhora from './LineasAhora';

export const dynamic = 'force-dynamic';

/**
 * Turnos de la cuenta «planta»: solo las líneas y abrir turno. El resto de los usuarios lo ve
 * en Producción → Turnos, junto con la tabla para revisar y aprobar.
 */
export default async function PaginaPlanta({ searchParams }: { searchParams: Promise<{ linea?: string; cerrado?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.soloPlanta) {
    const q = new URLSearchParams(Object.entries(sp).filter(([, v]) => typeof v === 'string') as [string, string][]).toString();
    redirect(`/produccion/turnos${q ? `?${q}` : ''}${sp.linea ? '#abrir' : ''}`);
  }
  return (
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Turnos</h1>
        <p className="rp-bajada">{fechaLarga(hoyBolivia()).replace(/^./, (c) => c.toUpperCase())} · Cada línea tiene un solo turno abierto a la vez. Abra el de su línea y registre desde la computadora o el celular.</p>
      </div>
      <LineasAhora linea={sp.linea} cerrado={sp.cerrado} base="/planta" />
    </section>
  );
}
