import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { turnoAdmiteEventos } from '@/lib/turnos';
import Transferir, { type SiloDestino } from '../../Transferir';
import type { LoteTurno } from '../../Envasar';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

/** Transferir subproducto a un silo (diseño «Registro de turnos - v2»). */
export default async function PaginaTransferir({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  const { data: op, error } = await supabase.rpc('opciones_envasado', { p_turno: id });
  const o = (op ?? { subproductos: [], silos: [], lotes: [] }) as { subproductos: { id: string; nombre: string }[]; silos: SiloDestino[]; lotes: LoteTurno[] };

  return (
    <>
    <AvisoLectura />
    <MarcoTurno datos={datos} activo="transferir" soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}
      </div>}
      <Transferir turnoId={id} linea={t.linea?.nombre ?? ''} subproductos={o.subproductos} silos={o.silos} lotes={o.lotes} />
    </MarcoTurno>
    </>
  );
}
