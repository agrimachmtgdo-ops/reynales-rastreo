import { redirect } from 'next/navigation';
import { cierraPorDia } from '@/lib/cierreDia';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { esBotonEvento, turnoAdmiteEventos } from '@/lib/turnos';
import RegistrarEvento, { type SiloConsumo } from '../../RegistrarEvento';
import type { ParadaTurno } from '@/lib/oee';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

type Opcion = { id: string; nombre: string; destino?: string | null };

/** Registrar un evento del turno (diseño «Registro de turnos - v2»: debajo de los tipos en la computadora, pantalla propia en el celular). */
export default async function PaginaRegistrar({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ tipo?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  if (!esBotonEvento(sp.tipo)) redirect(`/planta/${id}`);
  const tipo = sp.tipo;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  // Turnos · E1: en una línea con cierre del día, la soya, los aditivos y las mermas van al Cierre del día.
  if ((tipo === 'soya' || tipo === 'aditivo' || tipo === 'merma') && cierraPorDia(t.linea_producto, t.fecha)) redirect(`/planta/${id}`);

  const consumo = tipo === 'soya' || tipo === 'aditivo';
  let silos: SiloConsumo[] = [];
  let motivos: Opcion[] = [];
  if (consumo) {
    const { data: s } = await supabase.rpc('silos_para_consumo');
    silos = ((s ?? []) as SiloConsumo[]).filter((x) => x.lotes.some((l) => (tipo === 'aditivo' ? l.clase === 'aditivo' : l.clase !== 'aditivo')));
  }
  if (tipo === 'merma' || tipo === 'parada') {
    const { data: m } = await supabase.from('motivos_planta').select(tipo === 'merma' ? 'id, nombre, destino, silo_id, silo:silos(codigo)' : 'id, nombre, categoria, parada_tipo').eq('tipo', tipo).eq('activo', true).order('orden').order('nombre');
    motivos = (m ?? []) as unknown as Opcion[];
  }
  // M2: silos que guardan descarte (el jefe elige uno o «No entra a silo»).
  let silosDescarte: { id: string; codigo: string; nombre: string | null }[] = [];
  if (tipo === 'merma') {
    const { data: sd } = await supabase.from('silos').select('id, codigo, nombre, producto:productos!inner(codigo)').eq('activo', true).eq('producto.codigo', 'SP-DES').order('codigo');
    silosDescarte = ((sd ?? []) as unknown as { id: string; codigo: string; nombre: string | null }[]).map(({ id: i, codigo, nombre }) => ({ id: i, codigo, nombre }));
  }
  let paradas: ParadaTurno[] = [];
  if (tipo === 'parada') {
    const { data: p } = await supabase.rpc('paradas_turno', { p_turno: id });
    paradas = (p ?? []) as ParadaTurno[];
  }
  const qEquipos = supabase.from('equipos_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true);
  const [{ data: etapas }, { data: equipos }] = await Promise.all([
    supabase.from('etapas_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
    (tipo === 'energia' ? qEquipos.eq('medidor_energia', true) : qEquipos).order('nombre'),
  ]);

  return (
    <MarcoTurno datos={datos} activo={tipo} soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      <RegistrarEvento key={tipo} turnoId={id} tipo={tipo} linea={t.linea?.nombre ?? ''} lineaId={t.linea_id} silos={silos} motivos={motivos}
        etapas={(etapas ?? []) as Opcion[]} equipos={(equipos ?? []) as Opcion[]} paradas={paradas} silosDescarte={silosDescarte} />
    </MarcoTurno>
  );
}
