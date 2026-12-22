import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { fechaLarga } from '@/lib/turnos';
import LineasAhora from './LineasAhora';
import AvisoSiloLleno from './AvisoSiloLleno';

export const dynamic = 'force-dynamic';

/**
 * Turnos de la cuenta «planta»: solo las líneas y abrir turno. El resto de los usuarios lo ve
 * en Producción → Turnos, junto con la tabla para revisar y aprobar.
 */
export default async function PaginaPlanta({ searchParams }: { searchParams: Promise<{ linea?: string; cerrado?: string; cascada?: string; llenos?: string; silo_linea?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.soloPlanta) {
    const q = new URLSearchParams(Object.entries(sp).filter(([, v]) => typeof v === 'string') as [string, string][]).toString();
    redirect(`/produccion/turnos${q ? `?${q}` : ''}${sp.linea ? '#abrir' : ''}`);
  }
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Turnos</h1>
        <p className="rp-bajada">{fechaLarga(hoyBolivia()).replace(/^./, (c) => c.toUpperCase())} · Cada línea tiene un solo turno abierto a la vez. Abra el de su línea y registre desde la computadora o el celular. Harina guardada en silo: <Link href="/planta/envasar-silo">Envasar desde silo</Link>.</p>
      </div>
      {sp.cerrado && sp.silo_linea && (sp.cascada || sp.llenos) && /^[0-9a-f-]{36}$/i.test(sp.silo_linea) && (
        <AvisoSiloLleno lineaId={sp.silo_linea} cascada={(sp.cascada ?? '').split(',').filter((c) => /^[\w .-]{1,40}$/.test(c)).slice(0, 8)} llenos={sp.llenos === '1'} />
      )}
      <LineasAhora linea={sp.linea} cerrado={sp.cerrado} base="/planta" />
    </section>
    </>
  );
}
