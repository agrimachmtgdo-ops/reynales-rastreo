import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_TURNO, tituloTurno, type TurnoPlanta } from '@/lib/turnos';
import Envasar, { type LoteTurno, type ProductoEnvasado } from '../../Envasar';

export const dynamic = 'force-dynamic';

/** Envasado del turno (diseño «Envasado - v1 tableta»). */
export default async function PaginaEnvasar({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const admite = t.estado === 'abierto' || (t.estado === 'cerrado' && !!t.cerrado_en && Date.parse(t.cerrado_en) > Date.now() - 2 * 3_600_000);
  if (!admite) redirect(`/planta/${id}`);
  const [{ data: op, error }, { data: jefes }] = await Promise.all([
    supabase.rpc('opciones_envasado', { p_turno: id }),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  const o = (op ?? { productos: [], lotes: [] }) as { productos: ProductoEnvasado[]; lotes: LoteTurno[] };

  return (
    <>
      <header className="pl-turno-cabeza">
        <Link href={`/planta/${id}`} className="pl-boton-borde">‹ Volver</Link>
        <div>
          <small>{tituloTurno(t)} · {t.jefe_apertura?.nombre}</small>
          <h1>Envasado</h1>
        </div>
      </header>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de envasado (20270314000100_envasado_turno.sql).' : error.message}
      </div>}
      <Envasar turnoId={id} linea={t.linea?.nombre ?? ''} productos={o.productos} lotes={o.lotes}
        jefes={(jefes ?? []) as { id: string; nombre: string }[]} jefeInicial={t.jefe_cierre_id ?? t.jefe_apertura_id} />
    </>
  );
}
