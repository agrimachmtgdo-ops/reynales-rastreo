import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import {
  SELECT_EVENTO, SELECT_TURNO, ESTADO_TURNO, enCorreccion, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, kgTexto, kwh, limiteRegistros,
  resumenEventos, tituloTurno, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import ListaEventos from '@/app/planta/ListaEventos';
import { aprobarTurno, reabrirTurno, terminarCorreccion } from '@/app/planta/acciones';
import type { Balance } from '@/lib/balance';
import TarjetaBalance from '../TarjetaBalance';
import TarjetaOee from '../TarjetaOee';
import type { Oee } from '@/lib/oee';

export const dynamic = 'force-dynamic';

/** Ficha de un turno: balance, firmas, energía, novedades, aprobación y reapertura. */
export default async function PaginaFichaTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, { data: lect }, { data: ev }, { data: bal }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle(),
    supabase.from('lecturas_energia_turno').select('equipo_id, lectura, momento, equipo:equipos_planta(nombre)').eq('turno_id', id),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
    supabase.rpc('balance_turno', { p_turno: id }),
  ]);
  // Si no es administrador, producción o gerencia, la base no devuelve el balance (T1a): no se muestra.
  const balance = bal as Balance | null;
  const oee = (bal as { oee?: Oee | null } | null)?.oee ?? null;
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const venc = vencimientoTurno(t);
  const vencido = venc.estado === 'vencido';
  const correccion = enCorreccion(t);
  const est = vencido ? { texto: 'Sin cerrar', clase: 'rojo' }
    : correccion ? { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' } : ESTADO_TURNO[t.estado];
  const eventos = (ev ?? []) as unknown as EventoTurno[];
  const r = resumenEventos(eventos);
  const admite = turnoAdmiteEventos(t);
  // Hasta cuándo la tableta puede corregir un turno cerrado (para confirmar la aprobación).
  const limite = limiteRegistros(t);
  const corrigeHasta = t.estado === 'cerrado' && t.cerrado_en && limite != null
    ? Math.min(Date.parse(t.cerrado_en) + 2 * 3_600_000, limite) : null;
  const lecturas = (lect ?? []) as unknown as { equipo_id: string; lectura: number; momento: string; equipo: { nombre: string } | null }[];
  const porEquipo = [...new Set(lecturas.map((l) => l.equipo_id))].map((eq) => {
    const a = lecturas.find((l) => l.equipo_id === eq && l.momento === 'apertura');
    const c = lecturas.find((l) => l.equipo_id === eq && l.momento === 'cierre');
    return { nombre: (a ?? c)?.equipo?.nombre ?? '', inicio: a ? Number(a.lectura) : null, fin: c ? Number(c.lectura) : null };
  });

  return (
    <section className="rp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href={`/produccion/turnos?fecha=${t.fecha}`}>Turnos</Link> › <span>{tituloTurno(t)}</span></p>
          <h1>{tituloTurno(t)} <span className={`rp-pildora ${est.clase}`}>{est.texto}</span></h1>
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · {t.turno?.hora_inicio.slice(0, 5)} a {venc.fin != null ? finTexto(venc.fin, t.fecha) : t.turno?.hora_fin.slice(0, 5)}</p>
        </div>
        {correccion && (
          <FormularioAccion accion={terminarCorreccion.bind(null, t.id)} boton="Terminar corrección" claseBoton="boton secundario">{null}</FormularioAccion>
        )}
        {t.estado === 'cerrado' && !correccion && permisos.apruebaTurnos && (
          <details className="agregar panel-nuevo tr-aprobar">
            <summary><span className="si-cerrado">Aprobar turno</span><span className="si-abierto"><strong>¿Aprobar el turno?</strong>
              <span>{corrigeHasta != null && corrigeHasta > Date.now()
                ? `La línea puede corregir este turno hasta las ${horaBolivia(new Date(corrigeHasta).toISOString())}. Si aprueba ahora, ya no podrá corregirse.`
                : 'La línea ya no puede corregir este turno. Después de aprobar, solo el administrador o gerencia pueden reabrirlo, con motivo.'}</span></span></summary>
            <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton="Sí, aprobar" cancelar>{null}</FormularioAccion>
          </details>
        )}
      </div>

      {vencido && venc.fin != null && (
        <div role="alert" className="tr-sin-cerrar">
          <span className="tr-sin-cerrar-icono" aria-hidden="true">!</span>
          <div>
            <strong>Sin cerrar: terminó a las {finTexto(venc.fin, t.fecha)} ({haceTexto(venc.pasadoMin)})</strong>
            <p>El turno ya no acepta registros y la línea no puede abrir el siguiente. El jefe debe cerrarlo con su PIN.</p>
          </div>
          <Link href={`/planta/${t.id}/cerrar`} className="boton peligro">Cerrar turno</Link>
        </div>
      )}

      {correccion && (
        <div role="status" className="tn-correccion">
          <div>
            <strong>Reabierto para corregir{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>
            <p>El turno sigue cerrado y la línea trabaja con normalidad. Hasta las {horaBolivia(t.correccion_hasta)} se pueden agregar o anular registros; después vuelve a «Por aprobar».</p>
          </div>
        </div>
      )}

      <div className="rp-cifras">
        <div><small>Entró</small><strong>{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}</strong><span>Soya {kgTexto(r.soyaKg + r.subproductoKg)} · aditivos {kgTexto(r.aditivosKg)}</span></div>
        <div><small>Envasado</small><strong>{kgTexto(r.envasadoKg)}</strong><span>{[unidadesTexto(r), r.transferidoKg ? `subproducto a silo ${kgTexto(r.transferidoKg)}` : ''].filter(Boolean).join(' · ') || 'Sin envasado'}</span></div>
        <div><small>Mermas</small><strong>{kgTexto(r.mermaKg + r.mermaEstimadaKg)}</strong><span>{kgTexto(r.mermaKg)} pesadas · {kgTexto(r.mermaEstimadaKg)} estimadas</span></div>
        <div><small>Paradas</small><strong className={r.paradaMin ? 'oro' : undefined}>{r.paradaMin} min</strong><span>{r.paradas} parada{r.paradas === 1 ? '' : 's'}</span></div>
      </div>

      {balance && <TarjetaBalance b={balance} referencia="Referencia: el balance oficial es el del día." enCurso={t.estado === 'abierto'} eventos={r.eventos} />}
      {oee && <TarjetaOee o={oee} desde={t.abierto_en} hasta={t.cerrado_en} />}

      <div className="rp-dos">
        <div className="rp-principal">
          <div className="tarjeta">
            <h2>Firmas</h2>
            <dl className="ficha-datos">
              <div><dt>Abrió</dt><dd>{t.jefe_apertura?.nombre} · {horaConDia(t.abierto_en, t.fecha)}</dd></div>
              <div><dt>Cerró y entregó</dt><dd>{t.jefe_cierre ? `${t.jefe_cierre.nombre} · ${horaConDia(t.cerrado_en, t.fecha)}` : 'Sigue abierto'}</dd></div>
              {t.estado !== 'abierto' && <div><dt>Recibió</dt><dd>{t.jefe_recibio ? `${t.jefe_recibio.nombre}${t.recibido_en ? ` · ${horaConDia(t.recibido_en, t.fecha)}` : ''}` : 'Todavía nadie'}</dd></div>}
              <div><dt>Aprobó</dt><dd>{t.aprobado_en ? `${t.aprobador?.nombre ?? 'Producción'} · ${horaConDia(t.aprobado_en, t.fecha)}` : '—'}</dd></div>
              {t.motivo_reapertura && <div><dt>Reabierto</dt><dd>{t.motivo_reapertura}{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}</dd></div>}
            </dl>
          </div>
          <div className="tarjeta">
            <h2>Novedades</h2>
            <p>{t.novedades ?? 'Sin novedades.'}</p>
          </div>
          <div className="tarjeta">
            <h2>Energía</h2>
            {porEquipo.length === 0 ? <p className="ayuda">La línea no tiene equipos con medidor.</p> : (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                <thead><tr><th>Equipo</th><th>Inicio</th><th>Final</th><th>Consumo del turno</th></tr></thead>
                <tbody>{porEquipo.map((e) => (
                  <tr key={e.nombre}><td><strong>{e.nombre}</strong></td><td data-etiqueta="Inicio">{kwh(e.inicio)}</td><td data-etiqueta="Final">{kwh(e.fin)}</td>
                    <td data-etiqueta="Consumo del turno">{e.inicio != null && e.fin != null ? kwh(e.fin - e.inicio) : '—'}</td></tr>
                ))}</tbody>
              </table></div>
            )}
          </div>
        </div>
        <aside className="rp-lateral">
          {permisos.reabreTurnos && t.estado !== 'abierto' && !correccion && (
            <details className="agregar panel-nuevo">
              <summary><span className="si-cerrado">Reabrir para corregir</span><span className="si-abierto"><strong>Reabrir para corregir</strong><span>El turno sigue cerrado (con su firma y su lectura final) y acepta registros 2 horas, sin parar la línea. Si estaba aprobado, vuelve a «Por aprobar».</span></span></summary>
              <FormularioAccion accion={reabrirTurno.bind(null, t.id)} boton="Reabrir para corregir" claseBoton="boton secundario" cancelar>
                <label>Motivo <Req /><textarea name="motivo" required rows={3} maxLength={300} placeholder="Ej. Faltó registrar una merma" /></label>
              </FormularioAccion>
            </details>
          )}
          <div className="pl-panel">
            <div className="pl-panel-cabeza pl-panel-cabeza-clara"><strong>Lo registrado</strong><small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small></div>
            <ListaEventos eventos={eventos} turnoId={t.id} anula={admite && permisos.operaPlanta} fecha={t.fecha} />
          </div>
        </aside>
      </div>
    </section>
  );
}
