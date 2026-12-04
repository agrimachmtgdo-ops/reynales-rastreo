import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarPlanPlanta } from '@/lib/planServidor';
import {
  BOTONES_EVENTO, ESTADO_TURNO, SELECT_EVENTO, SELECT_TURNO, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, kgTexto,
  limiteRegistros, resumenEventos, tituloTurno, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import ListaEventos from '../ListaEventos';
import { PendientesTurno } from '../PendientesTurno';

export const dynamic = 'force-dynamic';

/**
 * Turno abierto en la tableta (diseño «Turno en tableta - v1»): meta, botones por evento y lo registrado.
 * T0 (diseño «Turnos T0 - tableta con turno vencido»): desde 15 minutos después de la hora de fin, aviso
 * amarillo; desde las 2 horas el turno está vencido: cabecera roja, registro bloqueado, solo se cierra.
 */
export default async function PaginaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data }, { data: ev }, { count: nTurnos }] = await Promise.all([
    supabase.from('turnos_planta').select(`${SELECT_TURNO}, linea_producto:lineas_planta(producto_id, codigo)`).eq('id', id).maybeSingle(),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
    supabase.from('turnos_plantilla').select('id', { count: 'exact', head: true }).eq('activo', true),
  ]);
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta & { linea_producto: { producto_id: string | null; codigo: string } | null };
  const eventos = (ev ?? []) as unknown as EventoTurno[];
  const abierto = t.estado === 'abierto';
  const venc = vencimientoTurno(t);
  const vencido = venc.estado === 'vencido';
  const admite = turnoAdmiteEventos(t);
  const fin = venc.fin != null ? finTexto(venc.fin, t.fecha) : '';
  const horaFin = venc.fin != null ? horaBolivia(new Date(venc.fin).toISOString()) : '';
  const limite = venc.fin != null ? horaBolivia(new Date(venc.fin + 2 * 3_600_000).toISOString()) : '';
  const turnosDia = Math.max(1, nTurnos ?? 3);
  const r = resumenEventos(eventos);

  // Meta del día: la producción sugerida hoy en Producción → Plan para el producto de la línea.
  let meta: string | null = null;
  let metaKg = 0;
  const productoId = t.linea_producto?.producto_id;
  if (productoId) {
    const plan = await cargarPlanPlanta(supabase);
    const p = plan.planes.find((x) => x.producto.producto_id === productoId);
    const hoy = p?.dias.find((d) => d.fecha === t.fecha);
    // Meta del turno: la del día repartida entre los turnos activos.
    metaKg = hoy?.parada ? 0 : (hoy?.producirKg ?? 0) / turnosDia;
    if (p) meta = hoy?.parada ? 'Día de parada' : `${(metaKg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t de ${p.producto.nombre}`;
  }

  return (
    <>
      <header className={`pl-turno-cabeza${vencido ? ' vencido' : ''}`}>
        <div>
          <small>{vencido ? `Turno vencido · terminó a las ${fin} · ${haceTexto(venc.pasadoMin)}`
            : abierto ? `Turno abierto · desde ${horaConDia(t.abierto_en, t.fecha)}` : `Turno ${ESTADO_TURNO[t.estado].texto.toLowerCase()}`}</small>
          <h1>{tituloTurno(t)}</h1>
          <span>{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · Abrió {horaConDia(t.abierto_en, t.fecha)} · Jefe de turno: {t.jefe_apertura?.nombre}</span>
        </div>
        {abierto && <Link href={`/planta/${t.id}/cerrar`} className={`pl-boton-borde${vencido ? ' blanco' : ''}`}>{vencido ? 'Cerrar turno y entregar' : 'Cerrar turno'}</Link>}
      </header>

      {vencido && (
        <div role="alert" className="pl-vencido">
          <div>
            <strong>Este turno terminó a las {horaFin}. Ya no se pueden registrar consumos ni envasados.</strong>
            <p>Lo que se haga ahora no debe quedar en este turno. Cierre el turno con el PIN del jefe y abra el siguiente.</p>
          </div>
          <Link href={`/planta/${t.id}/cerrar`} className="boton peligro pl-boton-grande">Cerrar turno</Link>
        </div>
      )}
      {abierto && venc.estado === 'por_cerrar' && (
        <div role="status" className="pl-por-cerrar">
          Su turno terminó a las {horaFin}: entregue y cierre. Todavía puede registrar lo que falte hasta las {limite}.
        </div>
      )}

      {sp.ok && <div role="status" className="mensaje-ok">Registrado: {sp.ok}.</div>}
      {t.motivo_reapertura && abierto && (
        <div className="mensaje-error">Reabierto por administración: {t.motivo_reapertura}. Corrija lo necesario y vuelva a cerrar el turno.</div>
      )}
      {!abierto && (
        <div role="status" className={admite ? 'mensaje-error' : 'mensaje-ok'}>
          Este turno ya se cerró{t.jefe_cierre ? ` (firmó ${t.jefe_cierre.nombre} a las ${horaBolivia(t.cerrado_en)})` : ''}.
          {admite ? ` Puede completar o anular registros hasta las ${horaBolivia(new Date(Math.min(Date.parse(t.cerrado_en!) + 2 * 3_600_000, limiteRegistros(t) ?? Infinity)).toISOString())}.` : ''} <Link href="/planta">Volver a las líneas</Link>
        </div>
      )}

      <div className="pl-dos">
        <div className="pl-columna">
          <div className="pl-cifras pl-cifras-4">
            <div><small>Meta del turno (plan ÷ {turnosDia})</small><strong>{meta ?? '—'}</strong>
              {!productoId && <span>La línea no tiene producto asignado (Catálogos → Planta → Líneas).</span>}</div>
            <div><small>Envasado este turno</small>
              <strong className="pl-verde">{unidadesTexto(r) ? `${unidadesTexto(r)} · ` : ''}{(r.envasadoKg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</strong>
              {metaKg > 0 && <span className="pl-avance" aria-label={`${Math.round((r.envasadoKg / metaKg) * 100)} % de la meta`}><i style={{ width: `${Math.min(100, (r.envasadoKg / metaKg) * 100)}%` }} /></span>}
              {r.transferidoKg > 0 && <span>Subproducto a silo {kgTexto(r.transferidoKg)}</span>}</div>
            <div><small>Soya consumida</small><strong>{kgTexto(r.soyaKg + r.subproductoKg)}</strong>{r.subproductoKg > 0 && <span>Incluye {kgTexto(r.subproductoKg)} de subproducto</span>}</div>
            <div><small>Aditivos</small><strong>{kgTexto(r.aditivosKg)}</strong><span>Mermas {kgTexto(r.mermaKg + r.mermaEstimadaKg)} · paradas {r.paradaMin} min</span></div>
          </div>
          {vencido && (<>
            <h2 className="pl-pregunta pl-bloqueado-titulo">Registro bloqueado: cierre el turno vencido</h2>
            <div className="pl-botones-grandes pl-bloqueado" aria-hidden="true">
              {BOTONES_EVENTO.filter((b) => 'grande' in b).map((b) => (
                <span key={b.id} className={`pl-evento-boton pl-evento-boton-${b.id}`}><strong>{b.titulo}</strong><span>{b.ayuda}</span></span>
              ))}
              <span className="pl-evento-boton pl-evento-boton-envasado"><strong>Envasado</strong><span>Sacos por producto</span></span>
            </div>
            <div className="pl-botones-chicos pl-bloqueado" aria-hidden="true">
              {BOTONES_EVENTO.filter((b) => !('grande' in b)).map((b) => (
                <span key={b.id} className="pl-evento-boton chico"><strong>{b.titulo}</strong><span>{b.ayuda}</span></span>
              ))}
            </div>
          </>)}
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
          <ListaEventos eventos={eventos} turnoId={t.id} anula={admite} fecha={t.fecha} />
        </aside>
      </div>
    </>
  );
}
