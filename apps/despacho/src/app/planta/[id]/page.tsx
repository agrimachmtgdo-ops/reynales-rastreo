import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import MarcoTurno, { cargarTurno } from '../MarcoTurno';

export const dynamic = 'force-dynamic';

/**
 * Turno de la línea (diseño «Registro de turnos - v2 escritorio / celular (turno de la línea)»): cifras,
 * tipos de registro y lo registrado. T0: aviso amarillo desde 15 min después de la hora de fin; vencido a las 2 h.
 */
export default async function PaginaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  return <MarcoTurno datos={datos} activo="inicio" ok={sp.ok} soloPlanta={permisos.soloPlanta} />;
}
