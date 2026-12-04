import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_TURNO, ESTADO_TURNO, fechaLarga, horaBolivia, kwh, tituloTurno, type TurnoPlanta } from '@/lib/turnos';

export const dynamic = 'force-dynamic';

/** Turno abierto en la tableta (diseño «Turno en tableta - v1»). Los eventos se registran desde la Fase 2b. */
export default async function PaginaTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [{ data }, { data: lect }] = await Promise.all([
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle(),
    supabase.from('lecturas_energia_turno').select('lectura, momento, equipo:equipos_planta(nombre)').eq('turno_id', id),
  ]);
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const lecturas = (lect ?? []) as unknown as { lectura: number; momento: string; equipo: { nombre: string } | null }[];
  const abierto = t.estado === 'abierto';

  return (
    <>
      <header className="pl-turno-cabeza">
        <div>
          <small>{abierto ? `Turno abierto · desde ${horaBolivia(t.abierto_en)}` : `Turno ${ESTADO_TURNO[t.estado].texto.toLowerCase()}`}</small>
          <h1>{tituloTurno(t)}</h1>
          <span>{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · Jefe de turno: {t.jefe_apertura?.nombre}</span>
        </div>
        {abierto && <Link href={`/planta/${t.id}/cerrar`} className="pl-boton-borde">Cerrar turno</Link>}
      </header>

      {t.motivo_reapertura && abierto && (
        <div className="mensaje-error">Reabierto por administración: {t.motivo_reapertura}. Corrija lo necesario y vuelva a cerrar el turno.</div>
      )}
      {!abierto && (
        <div role="status" className="mensaje-ok">Este turno ya se cerró{t.jefe_cierre ? ` (firmó ${t.jefe_cierre.nombre} a las ${horaBolivia(t.cerrado_en)})` : ''}. <Link href="/planta">Volver a las líneas</Link></div>
      )}

      <div className="pl-dos">
        <section className="pl-pendiente">
          <h2>¿Qué pasó en el turno?</h2>
          <p>El registro de consumo de soya, carga de aditivos, envasado, mermas, paradas y humedad llega en la siguiente entrega.
            Por ahora la tableta abre y cierra el turno con la firma del jefe y las lecturas de energía.</p>
        </section>
        <aside className="pl-panel">
          <div className="pl-panel-cabeza"><small>Lo registrado</small><strong>Lecturas de energía</strong></div>
          {lecturas.length === 0 ? <p className="ayuda">La línea no tiene equipos con medidor de energía.</p> : (
            <ul className="pl-registro">
              {lecturas.sort((a, b) => a.momento.localeCompare(b.momento)).map((l, i) => (
                <li key={i}><strong>{l.equipo?.nombre}</strong><span>{l.momento === 'apertura' ? 'Inicio' : 'Final'} · {kwh(l.lectura)}</span></li>
              ))}
            </ul>
          )}
        </aside>
      </div>
    </>
  );
}
