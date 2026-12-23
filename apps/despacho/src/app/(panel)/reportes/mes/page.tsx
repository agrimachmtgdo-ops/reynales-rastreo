import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { cargarDatosMes, indicadoresDelMes, leerMes, notasDelMes } from '@/lib/reporteMesServidor';
import { fichasTransportistas, formatoHoras, formatoPct, formatoTn, hoyBolivia, servicioPor } from '@/lib/reportes';
import { causasDeFalla, cumplimientoPorCliente, motivoFalla, textoCausa } from '@/lib/cumplimiento';
import { formatoFecha } from '@/lib/pedidos';
import { mesVecino, nombreMes } from '@/lib/tendencia';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import SelectorMes from '@/componentes/SelectorMes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { esMateriaPrima } from '@/lib/recepciones';
import { leerFiltros, pct1, textoMinutos, tiempos, toneladas, totales } from '@/lib/recepcionesReportes';
import { cargarMetasRecepcion, cargarRecepciones } from '@/lib/recepcionesReportesServidor';

export const dynamic = 'force-dynamic';

/** Reportes R5: el mes en una página, lista para imprimir o guardar en PDF. */
export default async function PaginaReporteMes({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const mes = leerMes(p.mes, hoy);
  const d = await cargarDatosMes(mes);
  const indicadores = indicadoresDelMes(d);
  const notas = notasDelMes(d);
  const porCliente = cumplimientoPorCliente(d.envios);
  const causas = causasDeFalla(d.envios);
  const fallas = d.envios.filter((e) => e.otif === false);
  const toneladasCliente = servicioPor(d.filas, 'cliente');
  const transportistas = d.esComercial ? [] : fichasTransportistas(d.filas, d.metas.senal_pct / 100);
  const mesHoy = hoy.slice(0, 7);

  // RR4 · Recepciones de planta en el reporte del mes (solo quien ve los reportes de planta).
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const planta = permisos.veReportesPlanta ? await (async () => {
    const f = leerFiltros({ desde: d.actual.desde, hasta: d.actual.hasta }, hoy);
    const [a, b, { metas }] = await Promise.all([
      cargarRecepciones(supabase, f), cargarRecepciones(supabase, f, { desde: d.previo.desde, hasta: d.previo.hasta }), cargarMetasRecepcion(supabase),
    ]);
    const soya = (rs: typeof a.filas) => rs.filter((r) => esMateriaPrima(r.tipo));
    return { t: totales(soya(a.filas)), ta: totales(soya(b.filas)), ti: tiempos(a.filas), tia: tiempos(b.filas), metas, error: a.error ?? b.error };
  })() : null;

  const secciones = [
    { id: 'cifras', titulo: 'Cifras del mes' },
    { id: 'cumplimiento', titulo: 'Cumplimiento por cliente' },
    { id: 'entregas', titulo: 'Entregas por cliente' },
    ...(transportistas.length > 0 ? [{ id: 'transportistas', titulo: 'Transportistas' }] : []),
    ...(planta ? [{ id: 'recepciones', titulo: 'Recepciones de planta' }] : []),
  ];
  const n = (id: string) => secciones.findIndex((x) => x.id === id) + 1;
  const tonoCambio = (i: (typeof indicadores)[number]) => (!i.meta || !i.cambio ? undefined : i.cambio.startsWith('+') ? 'texto-cumple' : i.cambio.startsWith('−') ? 'texto-bajo' : undefined);
  const Encabezado = ({ id }: { id: string }) => (
    <div className="encabezado-bloque">
      <div>
        <p className="antetitulo-reportes">Sección {n(id)}</p>
        <h2>{secciones[n(id) - 1]!.titulo}</h2>
      </div>
    </div>
  );

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="mes" esComercial={d.esComercial} veCostos={d.veCostos} vePlanta={permisos.veReportesPlanta} logo
        titulo={`Reporte de ${d.actual.nombre}`}
        descripcion={<>
          Del {formatoFecha(d.actual.desde)} al {formatoFecha(d.actual.hasta)}{d.actual.enCurso ? ' (mes en curso, hasta hoy)' : ''}, comparado con {d.previo.nombre}.
          Generado el {formatoFecha(hoy)}.{d.esComercial ? ' Incluye solo sus clientes.' : ''}
        </>}
        acciones={<>
          <SelectorMes nombre={nombreMes(mes).replace(/^./, (c) => c.toUpperCase())} anterior={mesVecino(mes, -1)}
            siguiente={mes < mesHoy ? mesVecino(mes, 1) : null} href={(m) => `/reportes/mes?mes=${m}`}
            textoAnterior={nombreMes(mesVecino(mes, -1))} textoSiguiente={nombreMes(mesVecino(mes, 1))} />
          <a className="boton secundario" href={`/reportes/mes/exportar?mes=${mes}`}>Excel</a>
          <BotonImprimir principal texto="Imprimir o PDF" />
        </>} />
      {d.error && <p className="mensaje-error tarjeta">Algunas cifras no se pudieron calcular: {d.error}</p>}

      <div className="reporte-mes-rejilla">
        <div className="reporte-mes-principal">
          <section id="cifras" className="tarjeta reporte-mes tarjeta-tabla-reporte">
            <Encabezado id="cifras" />
            <div className="tabla-desplazable"><table className="tabla-cifras-mes">
              <thead><tr><th>Indicador</th><th className="numero">{nombreMes(mes, true)}</th><th className="numero">{nombreMes(mesVecino(mes, -1), true)}</th><th className="numero">Cambio</th><th className="numero">Meta</th></tr></thead>
              <tbody>{indicadores.map((i) => (
                <tr key={i.nombre} className={i.estado === 'bajo' ? 'fila-bajo' : undefined}>
                  <td><strong>{i.nombre}</strong><small>{i.base}</small></td>
                  <td className="numero valor-mes"><strong className={i.estado === 'bajo' ? 'texto-bajo' : i.estado === 'cumple' ? 'texto-cumple' : undefined}>{i.actual}</strong>
                    {i.estado && <span className="sr-only">{i.estado === 'cumple' ? ' (cumple la meta)' : ' (bajo la meta)'}</span>}</td>
                  <td className="numero valor-anterior">{i.anterior}</td>
                  <td className={`numero valor-cambio ${tonoCambio(i) ?? ''}`}>{i.cambio ?? '—'}</td>
                  <td className="numero">{i.meta ? <span className={`ficha-meta ${i.estado ?? ''}`}>{i.estado === 'cumple' ? '✓ ' : i.estado === 'bajo' ? '✗ ' : ''}{i.meta}</span> : '—'}</td>
                </tr>
              ))}</tbody>
            </table></div>
            {d.filas.length > 0 && d.filas.length < MINIMO_REPRESENTATIVO && (
              <p className="clave-aviso">Pocos datos todavía ({d.filas.length} entregas): los porcentajes pueden cambiar mucho con cada envío.</p>
            )}
          </section>

          <section id="cumplimiento" className="tarjeta reporte-mes">
            <Encabezado id="cumplimiento" />
            {porCliente.length === 0 ? <p className="ayuda">No hay envíos del programa con fecha comprometida en el mes.</p> : (
              <div className="tabla-desplazable"><table>
                <thead><tr><th>Cliente</th><th className="numero">Envíos</th><th className="numero">OTIF</th><th className="numero">A tiempo</th><th className="numero">Completo</th><th className="numero">TN faltantes</th></tr></thead>
                <tbody>{porCliente.map((c) => (
                  <tr key={c.cliente_id}>
                    <td><strong>{c.cliente}</strong></td><td className="numero">{c.medidos}</td><td className="numero">{formatoPct(c.pctOtif)}</td>
                    <td className="numero">{formatoPct(c.pctATiempo)}</td><td className="numero">{formatoPct(c.pctCompleto)}</td><td className="numero">{formatoTn(c.toneladasFaltantes)}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
            {fallas.length > 0 && (
              <div className="rejilla-dos">
                <div>
                  <h3>Causas de las fallas</h3>
                  <ul className="lista-simple">{causas.map((c) => <li key={c.causa}>{c.nombre}: <strong>{c.fallas}</strong> ({formatoPct(c.pct)})</li>)}</ul>
                </div>
                <div>
                  <h3>Envíos fuera de OTIF</h3>
                  <ul className="lista-simple">{fallas.slice(0, 10).map((e) => (
                    <li key={e.envio_id}>{e.pedido_codigo} · envío {e.numero} · {e.cliente}: {motivoFalla(e)}{e.causa ? ` (${textoCausa(e.causa)})` : ''}</li>
                  ))}{fallas.length > 10 && <li>… y {fallas.length - 10} más (ver Cumplimiento o el Excel).</li>}</ul>
                </div>
              </div>
            )}
          </section>

          <section id="entregas" className="tarjeta reporte-mes">
            <Encabezado id="entregas" />
            {toneladasCliente.length === 0 ? <p className="ayuda">No hay misiones entregadas en el mes.</p> : (
              <div className="tabla-desplazable"><table>
                <thead><tr><th>Cliente</th><th className="numero">Entregas</th><th className="numero">Toneladas</th><th className="numero">Llegada contra lo estimado</th><th className="numero">Viaje (mediana)</th></tr></thead>
                <tbody>{toneladasCliente.map((g) => (
                  <tr key={g.clave}>
                    <td><strong>{g.nombre}</strong></td><td className="numero">{g.entregas}</td><td className="numero">{formatoTn(g.toneladas)}</td>
                    <td className="numero">{g.conEstimada ? formatoPct(g.aTiempo / g.conEstimada) : '—'}</td><td className="numero">{formatoHoras(g.duracionMediana)}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
          </section>

          {transportistas.length > 0 && (
            <section id="transportistas" className="tarjeta reporte-mes">
              <Encabezado id="transportistas" />
              <div className="tabla-desplazable"><table>
                <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">TN desde fábrica</th><th className="numero">TN desde transbordo</th><th className="numero">Viaje (mediana)</th><th className="numero">Señal GPS</th><th className="numero">Con incidencias</th></tr></thead>
                <tbody>{transportistas.map((t) => (
                  <tr key={t.id}>
                    <td><strong>{t.nombre}</strong></td><td className="numero">{t.viajes}</td><td className="numero">{formatoTn(t.toneladas)}</td><td className="numero">{t.toneladasTransbordo ? formatoTn(t.toneladasTransbordo) : '—'}</td>
                    <td className="numero">{formatoHoras(t.duracionMediana)}</td><td className="numero">{formatoPct(t.pctSenal)}</td><td className="numero">{t.conIncidencias}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            </section>
          )}
          {planta && (
            <section id="recepciones" className="tarjeta reporte-mes">
              <Encabezado id="recepciones" />
              {planta.error && <p className="mensaje-error">No se pudieron leer las recepciones: {planta.error}</p>}
              {planta.t.camiones + planta.ta.camiones === 0 ? <p className="ayuda">No hubo recepciones de soya en el mes ni en el anterior.</p> : (
                <div className="tabla-desplazable"><table>
                  <thead><tr><th>Soya recibida</th><th className="numero">{nombreMes(mes, true)}</th><th className="numero">{nombreMes(mesVecino(mes, -1), true)}</th><th className="numero">Meta</th></tr></thead>
                  <tbody>
                    <tr><td><strong>Camiones recibidos</strong></td><td className="numero">{planta.t.recibidos}</td><td className="numero">{planta.ta.recibidos}</td><td className="numero">—</td></tr>
                    <tr><td><strong>Neto físico (t)</strong></td><td className="numero">{toneladas(planta.t.netoKg)}</td><td className="numero">{toneladas(planta.ta.netoKg)}</td><td className="numero">—</td></tr>
                    <tr><td><strong>Peso líquido (t)</strong></td><td className="numero">{toneladas(planta.t.liquidoKg)}</td><td className="numero">{toneladas(planta.ta.liquidoKg)}</td><td className="numero">—</td></tr>
                    <tr className={planta.t.grado != null && planta.t.grado < planta.metas.grado ? 'fila-bajo' : undefined}><td><strong>Grado promedio</strong></td>
                      <td className="numero">{planta.t.grado == null ? '—' : planta.t.grado.toLocaleString('es-BO', { maximumFractionDigits: 2 })}</td>
                      <td className="numero">{planta.ta.grado == null ? '—' : planta.ta.grado.toLocaleString('es-BO', { maximumFractionDigits: 2 })}</td><td className="numero">≥ {planta.metas.grado}</td></tr>
                    <tr><td><strong>Rechazos (% de camiones)</strong></td><td className="numero">{pct1(planta.t.pctRechazos)}</td><td className="numero">{pct1(planta.ta.pctRechazos)}</td><td className="numero">≤ {planta.metas.rechazos_pct} %</td></tr>
                    <tr><td><strong>Aceptados con condición</strong></td><td className="numero">{pct1(planta.t.pctCondicion)}</td><td className="numero">{pct1(planta.ta.pctCondicion)}</td><td className="numero">≤ {planta.metas.condicion_pct} %</td></tr>
                    <tr><td><strong>Tiempo en planta (mediana)</strong></td><td className="numero">{textoMinutos(planta.ti.mediana)}</td><td className="numero">{textoMinutos(planta.tia.mediana)}</td><td className="numero">≤ {planta.metas.planta_min} min</td></tr>
                    <tr><td><strong>Anuladas</strong></td><td className="numero">{planta.ti.anuladas}</td><td className="numero">{planta.tia.anuladas}</td><td className="numero">—</td></tr>
                  </tbody>
                </table></div>
              )}
              <p className="ayuda no-imprimir">Detalle en <Link href={`/reportes/recepciones?desde=${d.actual.desde}&hasta=${d.actual.hasta}`}>Planta · Recepciones</Link>.</p>
            </section>
          )}
        </div>

        <aside className="reporte-mes-lateral">
          {notas.length > 0 && (
            <section className="tarjeta hallazgos-mes">
              <p className="antetitulo-reportes">Lo más importante del mes</p>
              <ul>{notas.map((n) => <li key={n.texto} className={`hallazgo ${n.tono}`}>{n.texto}</li>)}</ul>
            </section>
          )}
          <nav className="tarjeta indice-reporte no-imprimir" aria-label="Contenido del reporte">
            <p>Contenido del reporte</p>
            <ol>{secciones.map((x, i) => <li key={x.id}><a href={`#${x.id}`}>{i + 1} · {x.titulo}</a></li>)}</ol>
            <p className="ayuda">
              La evolución de 12 meses está en <Link href={`/reportes/tendencia?hasta=${mes}`}>Tendencia</Link>; las definiciones, en <Link href="/reportes/indicadores">Indicadores y metas</Link>.
            </p>
          </nav>
        </aside>
      </div>
    </>
  );
}
