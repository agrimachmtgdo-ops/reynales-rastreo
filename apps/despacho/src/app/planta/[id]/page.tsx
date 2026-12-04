import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarPlanPlanta } from '@/lib/planServidor';
import {
  BOTONES_EVENTO, ESTADO_TURNO, SELECT_EVENTO, SELECT_TURNO, fechaLarga, horaBolivia, kgTexto, resumenEventos, tituloTurno,
  type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import ListaEventos from '../ListaEventos';
import { PendientesTurno } from '../PendientesTurno';

export const dynamic = 'force-dynamic';

/** Turno abierto en la tableta (diseño «Turno en tableta - v1»): meta, botones por evento y lo registrado. */
export default async function PaginaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data }, { data: ev }] = await Promise.all([
    supabase.from('turnos_planta').select(`${SELECT_TURNO}, linea_producto:lineas_planta(producto_id, codigo)`).eq('id', id).maybeSingle(),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
  ]);
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta & { linea_producto: { producto_id: string | null; codigo: string } | null };
  const eventos = (ev ?? []) as unknown as EventoTurno[];
  const abierto = t.estado === 'abierto';
  const admite = abierto || (t.estado === 'cerrado' && !!t.cerrado_en && Date.parse(t.cerrado_en) > Date.now() - 2 * 3_600_000);
  const r = resumenEventos(eventos);

  // Meta del día: la producción sugerida hoy en Producción → Plan para el producto de la línea.
  let meta: string | null = null;
  let metaKg = 0;
  const productoId = t.linea_producto?.producto_id;
  if (productoId) {
    const plan = await cargarPlanPlanta(supabase);
    const p = plan.planes.find((x) => x.producto.producto_id === productoId);
    const hoy = p?.dias.find((d) => d.fecha === t.fecha);
    metaKg = hoy?.parada ? 0 : hoy?.producirKg ?? 0;
    if (p) meta = hoy?.parada ? 'Día de parada' : `${((hoy?.producirKg ?? 0) / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t de ${p.producto.nombre}`;
  }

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

      {sp.ok && <div role="status" className="mensaje-ok">Registrado: {sp.ok}.</div>}
      {t.motivo_reapertura && abierto && (
        <div className="mensaje-error">Reabierto por administración: {t.motivo_reapertura}. Corrija lo necesario y vuelva a cerrar el turno.</div>
      )}
      {!abierto && (
        <div role="status" className={admite ? 'mensaje-error' : 'mensaje-ok'}>
          Este turno ya se cerró{t.jefe_cierre ? ` (firmó ${t.jefe_cierre.nombre} a las ${horaBolivia(t.cerrado_en)})` : ''}.
          {admite ? ' Tiene hasta 2 horas desde el cierre para completar o anular registros.' : ''} <Link href="/planta">Volver a las líneas</Link>
        </div>
      )}

      <div className="pl-dos">
        <div className="pl-columna">
          <div className="pl-cifras pl-cifras-4">
            <div><small>Meta del día (plan)</small><strong>{meta ?? '—'}</strong>
              {!productoId && <span>La línea no tiene producto asignado (Catálogos → Planta → Líneas).</span>}</div>
            <div><small>Envasado este turno</small>
              <strong className="pl-verde">{r.envasadoUnidades > 0 ? `${r.envasadoUnidades.toLocaleString('es-BO')} sacos · ` : ''}{(r.envasadoKg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</strong>
              {metaKg > 0 && <span className="pl-avance" aria-label={`${Math.round((r.envasadoKg / metaKg) * 100)} % de la meta`}><i style={{ width: `${Math.min(100, (r.envasadoKg / metaKg) * 100)}%` }} /></span>}
              {r.transferidoKg > 0 && <span>Subproducto a silo {kgTexto(r.transferidoKg)}</span>}</div>
            <div><small>Soya consumida</small><strong>{kgTexto(r.soyaKg + r.subproductoKg)}</strong>{r.subproductoKg > 0 && <span>Incluye {kgTexto(r.subproductoKg)} de subproducto</span>}</div>
            <div><small>Aditivos</small><strong>{kgTexto(r.aditivosKg)}</strong><span>Mermas {kgTexto(r.mermaKg + r.mermaEstimadaKg)} · paradas {r.paradaMin} min</span></div>
          </div>
          {admite ? (<>
            <h2 className="pl-pregunta">¿Qué pasó? Toque y anote un número</h2>
            <div className="pl-botones-grandes">
              {BOTONES_EVENTO.filter((b) => 'grande' in b).map((b) => (
                <Link key={b.id} href={`/planta/${t.id}/registrar?tipo=${b.id}`} className={`pl-evento-boton pl-evento-boton-${b.id}`}>
                  <strong>{b.titulo}</strong><span>{b.ayuda}</span>
                </Link>
              ))}
              <Link href={`/planta/${t.id}/envasar`} className="pl-evento-boton pl-evento-boton-envasado">
                <strong>Envasado</strong><span>Sacos por producto</span>
              </Link>
            </div>
            <div className="pl-botones-chicos">
              {BOTONES_EVENTO.filter((b) => !('grande' in b)).map((b) => (
                <Link key={b.id} href={`/planta/${t.id}/registrar?tipo=${b.id}`} className="pl-evento-boton chico">
                  <strong>{b.titulo}</strong><span>{b.ayuda}</span>
                </Link>
              ))}
              {t.linea_producto?.codigo === 'leche' && (
                <Link href={`/planta/${t.id}/transferir`} className="pl-evento-boton chico">
                  <strong>Transferir</strong><span>Subproducto a un silo</span>
                </Link>
              )}
            </div>
          </>) : null}
        </div>
        <aside className="pl-panel">
          <div className="pl-panel-cabeza pl-panel-cabeza-clara"><strong>Lo registrado</strong><small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small></div>
          <PendientesTurno turnoId={t.id} />
          <ListaEventos eventos={eventos} turnoId={t.id} anula={admite} />
        </aside>
      </div>
    </>
  );
}
