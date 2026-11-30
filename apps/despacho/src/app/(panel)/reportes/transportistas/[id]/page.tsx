import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarServicio, cargarServicioPorMes } from '@/lib/evaluacionServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { cargarViajes } from '@/lib/costosServidor';
import {
  accionSugerida, costosPorTransportista, evaluarServicio, fechaBolivia, metasServicio, PUNTAJE_CUMPLE, riesgosDe, type Tramo,
} from '@/lib/evaluacion';
import { porTonelada, totalViajes } from '@/lib/viajes';
import { formatoBs, formatoUsd } from '@/lib/costos';
import { formatoPct, formatoTn } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { fechaHoraBolivia } from '@/lib/programa';
import { NOVEDAD, type Novedad } from '@/lib/entrega';
import { mesVecino, nombreMes, periodoMes, ultimosMeses } from '@/lib/tendencia';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import EstadoServicio, { MarcaIndicador } from '@/componentes/EstadoServicio';
import { GraficoLinea } from '@/componentes/GraficosReporte';
import { formatoPuntaje, leerFiltrosEvaluacion, parametrosEvaluacion, textoIndicador } from '../filtros';

export const dynamic = 'force-dynamic';

const NOMBRE_TRAMO: Record<Tramo, string> = { 1: 'Tramo 1 · sale de fábrica', 2: 'Tramo 2 · sale del transbordo' };
const textoDif = (d: number | null) => (d === null ? 'sin comparación' : Math.abs(d) < 0.005 ? 'igual al promedio' : `${Math.round(Math.abs(d) * 100)} % ${d > 0 ? 'sobre' : 'bajo'} el promedio de su ruta`);

function Cifra({ titulo, valor, detalle }: { titulo: string; valor: string; detalle?: string }) {
  return (
    <div className="cifra">
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

/**
 * Reportes R7b: ficha de un transportista para la reunión mensual. Con «para=transportista» se
 * imprime la versión que se le entrega: sin puesto, sin acción sugerida y sin datos de otras empresas.
 */
export default async function FichaTransportista({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { id } = await params;
  const sp = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const f = leerFiltrosEvaluacion(sp);
  const paraTransportista = sp.para === 'transportista';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportista }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').eq('id', id).maybeSingle(),
  ]);
  if (permisos.soloClientesPropios || !transportista) notFound();
  const veCostos = permisos.veCostos;
  const interno = !paraTransportista;

  const meses = ultimosMeses(f.hasta.slice(0, 7), 12);
  const [servicio, porMes, { metas: m }, costosPeriodo, costosAnio] = await Promise.all([
    cargarServicio(f.desde, f.hasta),
    cargarServicioPorMes(meses),
    cargarMetas(),
    veCostos ? cargarViajes(f.desde, f.hasta) : Promise.resolve(null),
    veCostos ? cargarViajes(`${meses[0]}-01`, f.hasta, id) : Promise.resolve(null),
  ]);
  const metas = metasServicio(m.senal_pct);
  const filas = evaluarServicio(servicio.datos, metas);
  const mias = filas.filter((x) => x.transportista_id === id);
  const serieMes = meses.map((mes) => {
    const lista = evaluarServicio(porMes.porMes.get(mes) ?? { cumplimiento: [], viajes: [], entregas: [] }, metas).filter((x) => x.transportista_id === id);
    return { mes, t1: lista.find((x) => x.tramo === 1) ?? null, t2: lista.find((x) => x.tramo === 2) ?? null };
  });
  const tramosConDatos = ([1, 2] as Tramo[]).filter((t) => mias.some((x) => x.tramo === t) || serieMes.some((s) => (t === 1 ? s.t1 : s.t2)));

  const viajesCosto = costosPeriodo && !costosPeriodo.error ? costosPeriodo.viajes : null;
  const misViajesCosto = viajesCosto?.filter((v) => v.transportista_id === id) ?? null;
  const costoDe = new Map((misViajesCosto ?? []).map((v) => [v.asignacion_id, v]));
  const total = misViajesCosto ? totalViajes(misViajesCosto) : null;
  const difRuta = (tramo?: Tramo) => (viajesCosto ? costosPorTransportista(viajesCosto, tramo).find((c) => c.transportista_id === id)?.difRuta ?? null : null);
  const anio = costosAnio && !costosAnio.error ? costosAnio.viajes : null;
  const costoMes = meses.map((mes) => {
    const lista = (anio ?? []).filter((v) => fechaBolivia(v.salida).startsWith(mes));
    const t = totalViajes(lista);
    return { mes, porTnBs: t.porTnBs, viajes: t.viajes, conCosto: t.conCosto };
  });

  const misViajes = servicio.datos.viajes.filter((v) => v.transportista_id === id);
  const ausencias = servicio.datos.cumplimiento.find((c) => c.transportista_id === id)?.detalle_ausencias ?? [];
  const rechazos = misViajes.filter((v) => v.rechazado);
  const conNovedad = servicio.datos.entregas.filter((e) => e.transportista_id === id && e.prueba === 'con_novedad');
  const riesgos = riesgosDe({
    viajes: misViajes.length, totalViajes: servicio.datos.viajes.length,
    ausencias: mias.find((x) => x.tramo === 1)?.ausencias ?? 0,
    pctSinCosto: misViajesCosto?.length ? misViajesCosto.filter((v) => v.costo_bs === null).length / misViajesCosto.length : null,
    puntajesMeses: serieMes.slice(-3).map((s) => (mias[0]?.tramo === 2 ? s.t2 : s.t1)?.puntaje ?? null),
  });
  const periodo = f.desde === f.hasta ? `el ${formatoFecha(f.desde)}` : `del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)}`;
  const q = parametrosEvaluacion({ desde: f.desde, hasta: f.hasta });
  const mesPrevio = periodoMes(mesVecino(f.hasta.slice(0, 7), -1));

  return (
    <>
      {interno && <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={veCostos} />}
      <section className="tarjeta ficha-transportista">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>{transportista.razon_social}</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Ficha de desempeño {periodo}{paraTransportista ? ' · Industrias Reynales' : ''}.
              {paraTransportista ? ' Versión para el transportista.' : ''}
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            <Link className="boton secundario" href={`/reportes/transportistas?${q}`}>← Todos los transportistas</Link>
            {interno
              ? <Link className="boton secundario" href={`/reportes/transportistas/${id}?${q}&para=transportista`}>Versión para el transportista</Link>
              : <Link className="boton secundario" href={`/reportes/transportistas/${id}?${q}`}>Versión interna</Link>}
            <BotonImprimir />
          </div>
        </div>
        <form className="filtros-reporte no-imprimir" method="get">
          <label>Desde<input type="date" name="desde" defaultValue={f.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={f.hasta} /></label>
          {paraTransportista && <input type="hidden" name="para" value="transportista" />}
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            <Link className="enlace-cancelar" href={`/reportes/transportistas/${id}?desde=${mesPrevio.desde}&hasta=${mesPrevio.hasta}${paraTransportista ? '&para=transportista' : ''}`}>Mes anterior</Link>
          </div>
        </form>
        {servicio.error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {servicio.error}</p>}
        {interno && riesgos.length > 0 && (
          <div className="aviso-riesgo"><strong>Señales de riesgo:</strong> {riesgos.map((r) => r.texto).join(' · ')}</div>
        )}
      </section>

      {mias.length === 0 ? (
        <section className="tarjeta"><p>Sin viajes ni camiones pedidos {periodo}.</p></section>
      ) : mias.map((x) => {
        const delTramo = filas.filter((y) => y.tramo === x.tramo && y.puesto !== null).length;
        return (
          <section key={x.tramo} className="tarjeta">
            <h2 style={{ marginTop: 0 }}>{NOMBRE_TRAMO[x.tramo]}</h2>
            <div className="cifras">
              <Cifra titulo="Puntaje de servicio" valor={formatoPuntaje(x.puntaje)} detalle={`cumple desde ${PUNTAJE_CUMPLE}`} />
              <div className="cifra"><span className="cifra-titulo">Estado</span><span className="cifra-valor"><EstadoServicio estado={x.estado} /></span></div>
              <Cifra titulo="Viajes" valor={String(x.viajes)} detalle={x.tramo === 1 ? 'salidas de fábrica' : 'salidas del transbordo'} />
              {interno && <Cifra titulo="Puesto" valor={x.puesto ? `${x.puesto} de ${delTramo}` : '—'} detalle={`ranking del tramo ${x.tramo}`} />}
              {interno && <Cifra titulo="Acción sugerida" valor={accionSugerida(x.estado, veCostos ? difRuta(x.tramo) : null)} />}
            </div>
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Indicador</th><th className="numero">Resultado</th><th>Detalle</th><th className="numero">Meta</th><th className="numero">Peso</th><th>Cómo se calcula</th></tr></thead>
              <tbody>{x.indicadores.filter((i) => i.peso > 0 || (i.valor === null && i.meta && (x.tramo === 1 || i.id === 'senal' || i.id === 'entrega'))).map((i) => {
                const t = textoIndicador(i);
                return (
                  <tr key={i.id}>
                    <td>{i.nombre}</td>
                    <td data-etiqueta="Resultado" className="numero">{t.valor} <MarcaIndicador cumple={i.cumple} /></td>
                    <td data-etiqueta="Detalle">{t.detalle || 'sin medir'}</td>
                    <td data-etiqueta="Meta" className="numero">{formatoPct(i.meta)}</td>
                    <td data-etiqueta="Peso" className="numero">{i.peso ? `${Math.round(i.peso)} %` : '—'}</td>
                    <td data-etiqueta="Cálculo" className="ayuda-campo">{i.id === 'presentacion' ? 'Llegaron ÷ confirmados' : i.id === 'puntualidad' ? 'A tiempo ÷ con hora' : i.id === 'calidad' ? 'Nunca rechazados ÷ inspeccionados' : i.id === 'senal' ? 'Tiempo con señal ÷ tiempo de viaje' : 'Sin novedad ÷ con prueba de entrega'}</td>
                  </tr>
                );
              })}</tbody>
            </table></div>
          </section>
        );
      })}

      {tramosConDatos.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Tendencia de 12 meses</h2>
          <div className="rejilla-graficos">
            {tramosConDatos.map((t) => (
              <GraficoLinea key={t} titulo={`Puntaje de servicio · tramo ${t}`} meta={PUNTAJE_CUMPLE} formato={(v) => formatoPuntaje(v)}
                datos={serieMes.map((s) => {
                  const fila = t === 1 ? s.t1 : s.t2;
                  return { etiqueta: nombreMes(s.mes, true), valor: fila?.puntaje ?? null, detalle: fila ? `${fila.viajes} viajes` : 'sin viajes' };
                })} />
            ))}
            {veCostos && anio && (
              <GraficoLinea titulo="Costo por tonelada (Bs)" formato={(v) => formatoBs(v, 0)}
                datos={costoMes.map((c) => ({ etiqueta: nombreMes(c.mes, true), valor: c.porTnBs, detalle: `${c.conCosto} de ${c.viajes} viajes con costo` }))} />
            )}
          </div>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Mes</th>{tramosConDatos.map((t) => <th key={t} className="numero">Puntaje tramo {t}</th>)}{veCostos && anio && <th className="numero">Costo por TN Bs</th>}</tr></thead>
            <tbody>{[...serieMes].reverse().map((s, k) => {
              const c = costoMes[costoMes.length - 1 - k]!;
              return (
                <tr key={s.mes}>
                  <td>{nombreMes(s.mes)}</td>
                  {tramosConDatos.map((t) => {
                    const fila = t === 1 ? s.t1 : s.t2;
                    return <td key={t} data-etiqueta={`Tramo ${t}`} className="numero">{fila ? <>{formatoPuntaje(fila.puntaje)}{fila.puntaje === null && <span className="ayuda-campo" style={{ display: 'block' }}>pocos datos</span>}</> : '—'}</td>;
                  })}
                  {veCostos && anio && <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(c.porTnBs, 2)}</td>}
                </tr>
              );
            })}</tbody>
          </table></div>
        </section>
      )}

      {veCostos && total && total.viajes > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Costos del período</h2>
          <div className="cifras">
            <Cifra titulo="Viajes con costo" valor={`${total.conCosto} de ${total.viajes}`} />
            <Cifra titulo="Toneladas" valor={formatoTn(total.toneladas)} />
            <Cifra titulo="Costo total" valor={formatoBs(total.costoBs)} detalle={formatoUsd(total.costoUsd)} />
            <Cifra titulo="Costo por viaje" valor={formatoBs(total.porViajeBs)} detalle={formatoUsd(total.porViajeUsd)} />
            <Cifra titulo="Costo por tonelada" valor={formatoBs(total.porTnBs, 2)} detalle={interno ? textoDif(difRuta()) : formatoUsd(total.porTnUsd, 2)} />
          </div>
        </section>
      )}

      {misViajes.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Viajes del período</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-viajes">
            <thead><tr><th>Salida</th><th>Misión</th><th>Tramo</th><th>Placa</th><th>Inspección</th>
              {veCostos && misViajesCosto && <><th className="numero">TN</th><th className="numero">Costo Bs</th><th className="numero">Costo $us</th><th className="numero">Por TN Bs</th></>}</tr></thead>
            <tbody>{[...misViajes].sort((a, b) => a.salida.localeCompare(b.salida)).map((v) => {
              const c = costoDe.get(v.id);
              return (
                <tr key={v.id} className={veCostos && misViajesCosto && c && c.costo_bs === null ? 'fila-sin-costo' : undefined}>
                  <td data-etiqueta="Salida">{fechaHoraBolivia(v.salida)}</td>
                  <td data-etiqueta="Misión">{interno ? <Link href={`/misiones/${v.mision_id}`}>{v.mision}</Link> : v.mision}</td>
                  <td data-etiqueta="Tramo">{v.tramo}</td>
                  <td data-etiqueta="Placa">{v.placa}</td>
                  <td data-etiqueta="Inspección">{v.tramo === 2 ? '—' : !v.inspeccionado ? 'Sin inspección' : v.rechazado ? 'Rechazado' : 'Aprobado'}</td>
                  {veCostos && misViajesCosto && <>
                    <td data-etiqueta="TN" className="numero">{formatoTn(c?.toneladas ?? null)}</td>
                    <td data-etiqueta="Costo Bs" className="numero">{c?.costo_bs == null ? 'Sin costo' : formatoBs(c.costo_bs, 2)}</td>
                    <td data-etiqueta="Costo $us" className="numero">{formatoUsd(c?.costo_usd ?? null, 2)}</td>
                    <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(porTonelada(c?.costo_bs ?? null, c?.toneladas ?? null), 2)}</td>
                  </>}
                </tr>
              );
            })}</tbody>
          </table></div>
        </section>
      )}

      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Novedades del período</h2>
        <div className="rejilla-novedades">
          <div>
            <h3>Camiones que no se presentaron ({ausencias.length})</h3>
            {ausencias.length ? <ul>{ausencias.map((a, i) => <li key={i}>{formatoFecha(a.carga)} · {a.placa} · {a.chofer} · {a.causa}</li>)}</ul> : <p className="ayuda">Ninguno.</p>}
          </div>
          <div>
            <h3>Rechazados en fábrica ({rechazos.length})</h3>
            {rechazos.length ? <ul>{rechazos.map((v) => <li key={v.id}>{fechaHoraBolivia(v.salida)} · {v.placa} · {v.mision}{v.motivo_rechazo ? ` · ${v.motivo_rechazo}` : ''}</li>)}</ul> : <p className="ayuda">Ninguno.</p>}
          </div>
          <div>
            <h3>Entregas con novedad ({conNovedad.length})</h3>
            {conNovedad.length ? <ul>{conNovedad.map((e) => <li key={e.id}>{fechaHoraBolivia(e.entrega)} · {e.placa} · {e.mision} · {NOVEDAD[(e.novedad ?? 'otra') as Novedad] ?? e.novedad}</li>)}</ul> : <p className="ayuda">Ninguna.</p>}
          </div>
        </div>
        <p className="ayuda" style={{ marginBottom: 0 }}>
          Presentación y puntualidad cuentan por la fecha de carga planificada; viajes e inspecciones, por la salida; señal y entregas, por la fecha de entrega.
        </p>
      </section>
    </>
  );
}
