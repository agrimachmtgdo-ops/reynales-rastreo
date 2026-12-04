import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { SELECT_EVENTO, SELECT_TURNO, ESTADO_TURNO, fechaLarga, horaBolivia, kgTexto, kwh, resumenEventos, tituloTurno, type EventoTurno, type TurnoPlanta } from '@/lib/turnos';
import ListaEventos from '@/app/planta/ListaEventos';
import { aprobarTurno, reabrirTurno } from '@/app/planta/acciones';
import type { Balance } from '@/lib/balance';
import TarjetaBalance from '../TarjetaBalance';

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
  const balance = bal as Balance | null;
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  const est = ESTADO_TURNO[t.estado];
  const eventos = (ev ?? []) as unknown as EventoTurno[];
  const r = resumenEventos(eventos);
  const admite = t.estado === 'abierto' || (t.estado === 'cerrado' && !!t.cerrado_en && Date.parse(t.cerrado_en) > Date.now() - 2 * 3_600_000);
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
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · {t.turno?.hora_inicio.slice(0, 5)} a {t.turno?.hora_fin.slice(0, 5)}</p>
        </div>
        {t.estado === 'cerrado' && permisos.apruebaTurnos && (
          <div className="rp-acciones"><FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton="Aprobar turno">{null}</FormularioAccion></div>
        )}
      </div>

      <div className="rp-cifras">
        <div><small>Entró</small><strong>{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}</strong><span>Soya {kgTexto(r.soyaKg + r.subproductoKg)} · aditivos {kgTexto(r.aditivosKg)}</span></div>
        <div><small>Envasado</small><strong>{kgTexto(r.envasadoKg)}</strong><span>{r.envasadoUnidades.toLocaleString('es-BO')} sacos o big bags{r.transferidoKg ? ` · subproducto a silo ${kgTexto(r.transferidoKg)}` : ''}</span></div>
        <div><small>Mermas</small><strong>{kgTexto(r.mermaKg + r.mermaEstimadaKg)}</strong><span>{kgTexto(r.mermaKg)} pesadas · {kgTexto(r.mermaEstimadaKg)} estimadas</span></div>
        <div><small>Paradas</small><strong className={r.paradaMin ? 'oro' : undefined}>{r.paradaMin} min</strong><span>{r.paradas} parada{r.paradas === 1 ? '' : 's'}</span></div>
      </div>

      {balance && <TarjetaBalance b={balance} referencia="Referencia: el balance oficial es el del día." />}

      <div className="rp-dos">
        <div className="rp-principal">
          <div className="tarjeta">
            <h2>Firmas</h2>
            <dl className="ficha-datos">
              <div><dt>Abrió</dt><dd>{t.jefe_apertura?.nombre} · {horaBolivia(t.abierto_en)}</dd></div>
              <div><dt>Cerró</dt><dd>{t.jefe_cierre ? `${t.jefe_cierre.nombre} · ${horaBolivia(t.cerrado_en)}` : 'Sigue abierto'}</dd></div>
              <div><dt>Aprobó</dt><dd>{t.aprobado_en ? `${t.aprobador?.nombre ?? 'Producción'} · ${horaBolivia(t.aprobado_en)}` : '—'}</dd></div>
              {t.motivo_reapertura && <div><dt>Reabierto</dt><dd>{t.motivo_reapertura}{t.reabierto_en ? ` · ${horaBolivia(t.reabierto_en)}` : ''}</dd></div>}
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
          {permisos.esAdmin && t.estado !== 'abierto' && (
            <details className="agregar panel-nuevo">
              <summary><span className="si-cerrado">Reabrir turno</span><span className="si-abierto"><strong>Reabrir turno</strong><span>Vuelve a la tableta para corregir; se borra la lectura final y la aprobación.</span></span></summary>
              <FormularioAccion accion={reabrirTurno.bind(null, t.id)} boton="Reabrir" claseBoton="boton secundario" cancelar>
                <label>Motivo <Req /><textarea name="motivo" required rows={3} maxLength={300} placeholder="Ej. Faltó registrar una merma" /></label>
              </FormularioAccion>
            </details>
          )}
          <div className="pl-panel">
            <div className="pl-panel-cabeza pl-panel-cabeza-clara"><strong>Lo registrado</strong><small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small></div>
            <ListaEventos eventos={eventos} turnoId={t.id} anula={admite && permisos.operaPlanta} />
          </div>
        </aside>
      </div>
    </section>
  );
}
