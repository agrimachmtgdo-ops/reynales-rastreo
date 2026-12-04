import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { BOTONES_EVENTO, SELECT_TURNO, esBotonEvento, tituloTurno, type TurnoPlanta } from '@/lib/turnos';
import RegistrarEvento, { type SiloConsumo } from '../../RegistrarEvento';

export const dynamic = 'force-dynamic';

type Opcion = { id: string; nombre: string };

/** Registrar un evento del turno (diseño «Registrar consumo - v1 tableta»). */
export default async function PaginaRegistrar({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ tipo?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  if (!esBotonEvento(sp.tipo)) redirect(`/planta/${id}`);
  const tipo = sp.tipo;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const admite = t.estado === 'abierto' || (t.estado === 'cerrado' && !!t.cerrado_en && Date.parse(t.cerrado_en) > Date.now() - 2 * 3_600_000);
  if (!admite) redirect(`/planta/${id}`);

  const consumo = tipo === 'soya' || tipo === 'aditivo';
  let silos: SiloConsumo[] = [];
  let motivos: Opcion[] = [];
  if (consumo) {
    const { data: s } = await supabase.rpc('silos_para_consumo');
    silos = ((s ?? []) as SiloConsumo[]).filter((x) => x.lotes.some((l) => (tipo === 'aditivo' ? l.clase === 'aditivo' : l.clase !== 'aditivo')));
  }
  if (tipo === 'merma' || tipo === 'parada') {
    const { data: m } = await supabase.from('motivos_planta').select('id, nombre').eq('tipo', tipo).eq('activo', true).order('orden').order('nombre');
    motivos = (m ?? []) as Opcion[];
  }
  const qEquipos = supabase.from('equipos_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true);
  const [{ data: etapas }, { data: equipos }] = await Promise.all([
    supabase.from('etapas_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
    (tipo === 'energia' ? qEquipos.eq('medidor_energia', true) : qEquipos).order('nombre'),
  ]);
  const boton = BOTONES_EVENTO.find((b) => b.id === tipo)!;

  return (
    <>
      <header className="pl-turno-cabeza">
        <Link href={`/planta/${id}`} className="pl-boton-borde">‹ Volver</Link>
        <div>
          <small>{tituloTurno(t)} · {t.jefe_apertura?.nombre}</small>
          <h1>{boton.titulo}</h1>
        </div>
      </header>
      <RegistrarEvento turnoId={id} tipo={tipo} linea={t.linea?.nombre ?? ''} lineaId={t.linea_id} silos={silos} motivos={motivos}
        etapas={(etapas ?? []) as Opcion[]} equipos={(equipos ?? []) as Opcion[]} />
    </>
  );
}
