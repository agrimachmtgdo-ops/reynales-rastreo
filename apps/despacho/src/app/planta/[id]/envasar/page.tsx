import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { turnoAdmiteEventos } from '@/lib/turnos';
import Envasar, { type LoteTurno, type ProductoEnvasado } from '../../Envasar';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

/** Envasado del turno: producto, presentación, cantidad y PIN del jefe (diseño «Registro de turnos - v2»). */
export default async function PaginaEnvasar({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  const [{ data: op, error }, { data: jefes }, { data: mue }] = await Promise.all([
    supabase.rpc('opciones_envasado', { p_turno: id }),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('eventos_turno').select('presentacion, valor').eq('turno_id', id).eq('tipo', 'muestra').is('anulado_en', null),
  ]);
  const muestras = ((mue ?? []) as { presentacion: string; valor: number }[]).map((m) => ({ presentacion: m.presentacion, promedio: Number(m.valor) }));
  const o = (op ?? { productos: [], lotes: [] }) as { productos: ProductoEnvasado[]; lotes: LoteTurno[] };

  return (
    <MarcoTurno datos={datos} activo="envasado" soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de envasado (20270314000100_envasado_turno.sql).' : error.message}
      </div>}
      <Envasar turnoId={id} linea={t.linea?.nombre ?? ''} productos={o.productos} lotes={o.lotes}
        jefes={(jefes ?? []) as { id: string; nombre: string }[]} jefeInicial={t.jefe_cierre_id ?? t.jefe_apertura_id} muestras={muestras} />
    </MarcoTurno>
  );
}
