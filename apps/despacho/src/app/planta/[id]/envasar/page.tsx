import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { turnoAdmiteEventos } from '@/lib/turnos';
import { leerFirmaVigente } from '@/lib/firmaJefe';
import Envasar, { type LoteTurno, type ProductoEnvasado, type SiloEnvasado } from '../../Envasar';
import { leerUltimosSacos } from '@/lib/ultimoSacoServidor';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

/** Envasado del turno: producto, presentación, cantidad y PIN del jefe (diseño «Registro de turnos - v2»). */
export default async function PaginaEnvasar({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }, vigente] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase), leerFirmaVigente()]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  const [{ data: op, error }, { data: jefes }, { data: mue }, ultimos] = await Promise.all([
    supabase.rpc('opciones_envasado', { p_turno: id }),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('eventos_turno').select('presentacion, valor').eq('turno_id', id).eq('tipo', 'muestra').is('anulado_en', null),
    leerUltimosSacos(supabase),
  ]);
  const muestras = ((mue ?? []) as { presentacion: string; valor: number }[]).map((m) => ({ presentacion: m.presentacion, promedio: Number(m.valor) }));
  const listaJefes = (jefes ?? []) as { id: string; nombre: string }[];
  // T2a: firma del jefe vigente en este navegador (30 minutos); solo se muestra el jefe y la hora.
  const firma = vigente && listaJefes.some((j) => j.id === vigente.jefe) ? { jefeId: vigente.jefe, vence: vigente.vence } : null;
  const o = (op ?? { productos: [], lotes: [] }) as { productos: ProductoEnvasado[]; lotes: LoteTurno[]; silos_producto?: SiloEnvasado[] };

  return (
    <>
    <AvisoLectura />
    <MarcoTurno datos={datos} activo="envasado" soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}
      </div>}
      <Envasar turnoId={id} linea={t.linea?.nombre ?? ''} productos={o.productos} lotes={o.lotes}
        jefes={listaJefes} jefeInicial={firma?.jefeId ?? t.jefe_cierre_id ?? t.jefe_apertura_id} muestras={muestras} firma={firma}
        silos={o.silos_producto ?? []} conUltimo={ultimos !== null} />
    </MarcoTurno>
    </>
  );
}
