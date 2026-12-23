import AvisoLectura from '@/componentes/AvisoLectura';
import { redirect } from 'next/navigation';
import { cierraPorDia } from '@/lib/cierreDia';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { esBotonEvento, turnoAdmiteEventos } from '@/lib/turnos';
import RegistrarEvento, { type SiloConsumo } from '../../RegistrarEvento';
import type { ParadaTurno } from '@/lib/oee';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';
import { motivoDeLinea, type EtapaHumedad } from '@/lib/turnoPlanta';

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

  // Extrusión continua: los ingredientes se registran en el tablero de la línea, no aquí.
  if (datos.linea && (tipo === 'soya' || tipo === 'aditivo')) redirect(`/planta/${id}`);

  const consumo = tipo === 'soya' || tipo === 'aditivo';
  let silos: SiloConsumo[] = [];
  let motivos: Opcion[] = [];
  if (consumo) {
    const [{ data: s }, { data: cfg }] = await Promise.all([
      supabase.rpc('silos_para_consumo'),
      supabase.from('lineas_planta').select('silo_materia_prima_id, silos_aditivos').eq('id', t.linea_id).maybeSingle(),
    ]);
    // Auditoría de turnos · Fase B: la soya sale del silo de la línea y los aditivos de sus silos (si están configurados);
    // un silo de subproducto (rechazo para reprocesar) sigue disponible. La base hace el mismo control.
    const linea = cfg as { silo_materia_prima_id?: string | null; silos_aditivos?: string[] | null } | null;
    const deLaLinea = (x: SiloConsumo) => {
      if (tipo === 'aditivo') return !linea?.silos_aditivos?.length || linea.silos_aditivos.includes(x.id);
      const soloSubproducto = !x.lotes.some((l) => l.clase === 'materia_prima');
      return soloSubproducto || !linea?.silo_materia_prima_id || x.id === linea.silo_materia_prima_id;
    };
    silos = ((s ?? []) as SiloConsumo[])
      .filter((x) => x.lotes.some((l) => (tipo === 'aditivo' ? l.clase === 'aditivo' : l.clase !== 'aditivo')))
      .filter(deLaLinea);
  }
  const usos: Record<string, number> = {};
  if (tipo === 'merma' || tipo === 'parada') {
    // Obs. 10 y 12: solo los motivos de la línea (motivos_planta.lineas vacío = todas); la merma trae su etapa.
    const campos = tipo === 'merma' ? 'id, nombre, destino, silo_id, silo:silos(codigo)' : 'id, nombre, categoria, parada_tipo';
    const q = await supabase.from('motivos_planta').select(`${campos}, etapa_id, lineas`).eq('tipo', tipo).eq('activo', true).order('orden').order('nombre');
    const m = q.error ? (await supabase.from('motivos_planta').select(campos).eq('tipo', tipo).eq('activo', true).order('orden').order('nombre')).data : q.data;
    motivos = ((m ?? []) as unknown as (Opcion & { lineas?: string[] | null })[]).filter((x) => motivoDeLinea(x, t.linea_id));
  }
  if (tipo === 'parada') {
    // Obs. 8: los motivos más usados en la línea (últimos 90 días) van como botones.
    const { data: u } = await supabase.from('eventos_turno').select('motivo_id, turno:turnos_planta!inner(linea_id)')
      .eq('tipo', 'parada').eq('turno.linea_id', t.linea_id).is('anulado_en', null)
      .gte('registrado_en', new Date(Date.now() - 90 * 86_400_000).toISOString()).limit(2000);
    for (const x of (u ?? []) as { motivo_id: string | null }[]) if (x.motivo_id) usos[x.motivo_id] = (usos[x.motivo_id] ?? 0) + 1;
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
  const [{ data: eta }, { data: equipos }, { data: etapaObligatoria }] = await Promise.all([
    supabase.from('etapas_planta').select('id, nombre, humedad_entrada, humedad_salida, humedad_min, humedad_max').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
    (tipo === 'energia' ? qEquipos.eq('medidor_energia', true) : qEquipos).order('nombre'),
    tipo === 'merma' ? supabase.rpc('control_activo', { p_clave: 'merma_etapa_obligatoria' }) : Promise.resolve({ data: false }),
  ]);
  // Sin las columnas de rango (migración 20280216000100), las etapas igual llegan.
  const etapas = eta ?? (await supabase.from('etapas_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).order('orden')).data ?? [];
  const desde = datos.duracion?.desde ?? t.abierto_en;
  const harina = t.linea_producto?.registro_produccion === 'estimado';

  return (
    <>
    <AvisoLectura />
    <MarcoTurno datos={datos} activo={tipo} soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      <RegistrarEvento key={tipo} turnoId={id} tipo={tipo} linea={t.linea?.nombre ?? ''} lineaId={t.linea_id} silos={silos} motivos={motivos}
        etapas={etapas as EtapaHumedad[]} equipos={(equipos ?? []) as Opcion[]} paradas={paradas} silosDescarte={silosDescarte}
        usos={usos} desde={desde} harina={harina} etapaObligatoria={etapaObligatoria === true} />
    </MarcoTurno>
    </>
  );
}
