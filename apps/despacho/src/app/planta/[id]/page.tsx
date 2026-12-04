import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { kgTexto, turnoAdmiteEventos } from '@/lib/turnos';
import MarcoTurno, { cargarTurno } from '../MarcoTurno';
import CamposEnProceso from '../CamposEnProceso';
import { guardarEnProcesoApertura } from '../acciones';

export const dynamic = 'force-dynamic';

type Fila = { etapa_id: string; kg: number };

/**
 * Turno de la línea (diseño «Registro de turnos - v2 escritorio / celular (turno de la línea)»): cifras,
 * tipos de registro y lo registrado. T0: aviso amarillo desde 15 min después de la hora de fin; vencido a las 2 h.
 * T1b: producto en proceso al abrir (por etapa); si no se anota, vale lo que dejó el turno anterior al cerrar.
 */
export default async function PaginaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const t = datos.t;

  let extra: React.ReactNode = null;
  if (turnoAdmiteEventos(t)) {
    const [{ data: eta }, { data: ape }, { data: prev }] = await Promise.all([
      supabase.from('etapas_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
      supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', id).eq('momento', 'apertura'),
      supabase.from('turnos_planta').select('id').eq('linea_id', t.linea_id).lt('abierto_en', t.abierto_en)
        .order('abierto_en', { ascending: false }).limit(1).maybeSingle(),
    ]);
    const etapas = (eta ?? []) as { id: string; nombre: string }[];
    let filas = (ape ?? []) as Fila[];
    let origen: 'anotado' | 'anterior' | 'nada' = filas.length ? 'anotado' : 'nada';
    if (!filas.length && prev) {
      const { data: c } = await supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', (prev as { id: string }).id).eq('momento', 'cierre');
      filas = (c ?? []) as Fila[];
      if (filas.length) origen = 'anterior';
    }
    const total = filas.reduce((s, x) => s + Number(x.kg), 0);
    if (etapas.length) {
      extra = (
        <details className="pl-apertura">
          <summary>Producto en proceso al abrir
            <small>{origen === 'anotado' ? `${kgTexto(total)} anotados`
              : origen === 'anterior' ? `${kgTexto(total)} que dejó el turno anterior`
              : 'Sin anotar'}</small>
          </summary>
          <FormularioAccion accion={guardarEnProcesoApertura.bind(null, id)} boton="Guardar en proceso" claseBoton="boton secundario">
            <CamposEnProceso etapas={etapas} valores={new Map(filas.map((x) => [x.etapa_id, Number(x.kg)]))} titulo="¿Cuánto producto había en la línea al empezar?"
              ayuda="Viene del cierre del turno anterior. Corríjalo solo si al empezar había otra cantidad; un cálculo a ojo basta." />
          </FormularioAccion>
        </details>
      );
    }
  }
  return <MarcoTurno datos={datos} activo="inicio" ok={sp.ok} soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance} extra={extra} />;
}
