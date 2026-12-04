import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_TURNO, tituloTurno, type TurnoPlanta } from '@/lib/turnos';
import Transferir, { type SiloDestino } from '../../Transferir';
import type { LoteTurno } from '../../Envasar';

export const dynamic = 'force-dynamic';

/** Transferir subproducto a un silo (diseño «Transferir subproducto - v1 tableta»). */
export default async function PaginaTransferir({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const admite = t.estado === 'abierto' || (t.estado === 'cerrado' && !!t.cerrado_en && Date.parse(t.cerrado_en) > Date.now() - 2 * 3_600_000);
  if (!admite) redirect(`/planta/${id}`);
  const { data: op, error } = await supabase.rpc('opciones_envasado', { p_turno: id });
  const o = (op ?? { subproductos: [], silos: [], lotes: [] }) as { subproductos: { id: string; nombre: string }[]; silos: SiloDestino[]; lotes: LoteTurno[] };

  return (
    <>
      <header className="pl-turno-cabeza">
        <Link href={`/planta/${id}`} className="pl-boton-borde">‹ Volver</Link>
        <div>
          <small>{tituloTurno(t)} · {t.jefe_apertura?.nombre}</small>
          <h1>Transferir subproducto</h1>
        </div>
      </header>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de envasado (20270314000100_envasado_turno.sql).' : error.message}
      </div>}
      <Transferir turnoId={id} linea={t.linea?.nombre ?? ''} subproductos={o.subproductos} silos={o.silos} lotes={o.lotes} />
    </>
  );
}
