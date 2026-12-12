import Link from 'next/link';
import {
  entregasPorSemana, formatoHoras, formatoPct, formatoTn, hallazgos, incidenciasPorMotivo, masAtrasadas,
  type FilaReporte, type FiltrosReporte, type GrupoServicio, resumenCamiones, resumir, servicioPor,
  tiempoPorTramo, tiempos, textoMotivo, toneladasPorCliente, variacion,
} from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import type { Metas } from '@/lib/metas';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { BarraMeta, BarraPartes, GraficoBarras, GraficoColumnas } from '@/componentes/GraficosReporte';

const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: 'numeric', month: 'short', timeZone: 'UTC' });

const trazo = { viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round', focusable: false } as const;
const ICONO = {
  volumen: <svg {...trazo}><path d="M21 8 12 3 3 8v8l9 5 9-5z" /><path d="m3 8 9 5 9-5M12 13v8" /></svg>,
  servicio: <svg {...trazo}><circle cx="12" cy="12" r="9" /><circle cx="12" cy="12" r="5" /><circle cx="12" cy="12" r="1" /></svg>,
  control: <svg {...trazo}><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z" /></svg>,
};

/** Número grande con su comparación contra el período anterior. */
function Cifra({ titulo, valor, detalle, cambio, ayuda, alerta, menosEsMejor }: {
  titulo: string; valor: string; detalle?: string; cambio?: string | null; ayuda?: string; alerta?: boolean; menosEsMejor?: boolean;
}) {
  const mejora = cambio ? (cambio.startsWith('+') ? !menosEsMejor : cambio.startsWith('−') ? !!menosEsMejor : null) : null;
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
      {cambio && <span className={`cifra-cambio ${mejora === true ? 'sube' : mejora === false ? 'baja' : ''}`}>{cambio} vs. período anterior</span>}
      {ayuda && <span className="cifra-detalle">{ayuda}</span>}
    </div>
  );
}

/** Contenido del reporte (separado de la carga de datos). */
export default function ContenidoReporte({ filtros, filas, filasAnteriores, metas, clientes, transportistas, productos }: {
  filtros: FiltrosReporte; filas: FilaReporte[]; filasAnteriores: FilaReporte[]; metas: Metas;
  clientes: { id: string; razon_social: string }[]; transportistas: { id: string; razon_social: string }[];
  productos: { id: string; nombre: string }[];
}) {
  const r = resumir(filas);
  const ra = resumir(filasAnteriores);
  const semanas = entregasPorSemana(filas, filtros);
  const porCliente = toneladasPorCliente(filas);
  const porTramo = tiempoPorTramo(filas);
  const META_PUNTUALIDAD = metas.puntualidad_pct / 100;
  const SENAL_MINIMA = metas.senal_pct / 100;
  const hayFiltros = !!(filtros.cliente || filtros.pais || filtros.transportista || filtros.producto || filtros.programa);
  const puntualidad = r.conEstimada > 0 ? r.aTiempo / r.conEstimada : null;
  const cam = resumenCamiones(filas);
  const notas = hallazgos(filas, filasAnteriores, META_PUNTUALIDAD, SENAL_MINIMA);
  const motivos = incidenciasPorMotivo(filas);
  const atrasadas = masAtrasadas(filas);
  const porClienteServ = servicioPor(filas, 'cliente');
  const porDestino = servicioPor(filas, 'destino');
  const porProducto = servicioPor(filas, 'producto');
  const tnTotal = porProducto.reduce((t, g) => t + g.toneladas, 0);

  return (
    <>
      <FiltrosAutomaticos className="filtros-reporte barra-filtros no-imprimir">
          <label>Entregadas desde<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          <label>
            Cliente
            <select name="cliente" defaultValue={filtros.cliente ?? ''}>
              <option value="">Todos</option>
              {(clientes ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <label>
            País de destino
            <select name="pais" defaultValue={filtros.pais ?? ''}>
              <option value="">Todos</option>
              <option value="BO">Bolivia</option>
              <option value="PE">Perú</option>
              <option value="CL">Chile</option>
            </select>
          </label>
          <label>
            Transportista
            <select name="transportista" defaultValue={filtros.transportista ?? ''}>
              <option value="">Todos</option>
              {(transportistas ?? []).map((t) => <option key={t.id} value={t.id}>{t.razon_social}</option>)}
            </select>
          </label>
          <label>
            Producto
            <select name="producto" defaultValue={filtros.producto ?? ''}>
              <option value="">Todos</option>
              {(productos ?? []).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
          <label>
            Programa
            <select name="programa" defaultValue={filtros.programa ?? ''}>
              <option value="">Todas las misiones</option>
              <option value="programa">Solo del Programa</option>
              <option value="fuera">Solo fuera del Programa</option>
            </select>
          </label>
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {hayFiltros && <Link href={`/reportes/operacion?desde=${filtros.desde}&hasta=${filtros.hasta}`} className="enlace-cancelar">Quitar filtros</Link>}
          </div>
      </FiltrosAutomaticos>
      <p className="ayuda no-imprimir nota-filtros">
        Las fechas se aplican al elegirlas; cliente, país, transportista, producto y programa, con «Aplicar». El enlace de esta página guarda los filtros: puede copiarlo y compartirlo.
        {ra.entregas === 0 && filas.length > 0 && ' No hubo entregas en el período anterior: por eso no se muestran comparaciones.'}
      </p>

      <div className="grupos-cifras-op">
      <section className="tarjeta grupo-cifras-op">
        <h2><span className="grupo-secciones-icono" aria-hidden="true">{ICONO.volumen}</span>Volumen</h2>
        <div className="cifras">
          <Cifra titulo="Entregas" valor={String(r.entregas)} cambio={variacion(r.entregas, ra.entregas)} />
          <Cifra titulo="Toneladas despachadas" valor={`${formatoTn(r.toneladas)} TN`} detalle="pesadas en fábrica" cambio={variacion(r.toneladas, ra.toneladas)} />
          <Cifra titulo="Camiones despachados" valor={String(cam.camiones)} detalle="salidas de fábrica" />
          <Cifra titulo="Carga por camión" valor={cam.tnPorCamion === null ? '—' : `${formatoTn(cam.tnPorCamion)} TN`}
            detalle={cam.tnPorCamion === null ? 'sin pesos registrados' : `promedio · referencia 29 TN`} />
        </div>
      </section>
      <section className="tarjeta grupo-cifras-op servicio">
        <h2><span className="grupo-secciones-icono" aria-hidden="true">{ICONO.servicio}</span>Servicio al cliente</h2>
        <div className="cifras">
          <Cifra titulo="Llegada contra lo estimado" valor={formatoPct(puntualidad)} alerta={puntualidad !== null && puntualidad < META_PUNTUALIDAD}
            detalle={r.conEstimada ? `${r.aTiempo} de ${r.conEstimada} llegaron dentro de lo estimado al salir · meta ${formatoPct(META_PUNTUALIDAD)}` : 'sin llegada estimada: se guarda desde R2a al salir cada camión'} />
          <Cifra titulo="Duración del viaje" menosEsMejor valor={formatoHoras(r.viajeMediana)} detalle={r.viajeMediana === null ? undefined : `típica (mediana) · los más lentos: ${formatoHoras(r.viajePeor10)}`}
            cambio={variacion(r.viajeMediana, ra.viajeMediana)} />
          <Cifra titulo="Espera en frontera" menosEsMejor valor={r.fronteraMediana === null ? 'Sin cruces' : formatoHoras(r.fronteraMediana)}
            detalle={r.fronteraMediana === null ? undefined : `típica · los más lentos: ${formatoHoras(r.fronteraPeor10)}`} cambio={variacion(r.fronteraMediana, ra.fronteraMediana)} />
          <Cifra titulo="Espera en el transbordo" menosEsMejor valor={r.esperaTransbordoMediana === null ? 'Sin transbordos' : formatoHoras(r.esperaTransbordoMediana)}
            detalle={r.esperaTransbordoMediana === null ? undefined : `típica · los más lentos: ${formatoHoras(r.esperaTransbordoPeor10)}`}
            cambio={variacion(r.esperaTransbordoMediana, ra.esperaTransbordoMediana)} />
        </div>
      </section>
      <section className="tarjeta grupo-cifras-op control">
        <h2><span className="grupo-secciones-icono" aria-hidden="true">{ICONO.control}</span>Control</h2>
        <div className="cifras">
          <Cifra titulo="Documentos completos" valor={`${r.docsCompletos} de ${r.entregas}`} ayuda="los documentos que exige cada cliente y destino" alerta={r.docsCompletos < r.entregas} />
          <Cifra titulo="Con incidencias" valor={`${r.conIncidencias} de ${r.entregas}`} ayuda="alertas o emergencias en el viaje" alerta={r.conIncidencias > 0} />
          <Cifra titulo="Camiones sin peso" valor={`${cam.sinPeso} de ${cam.camiones}`} ayuda="sin ticket de balanza registrado" alerta={cam.sinPeso > 0} />
          <Cifra titulo="Señal GPS" valor={formatoPct(cam.pctSenal)} ayuda={`del recorrido con señal · mínimo ${formatoPct(SENAL_MINIMA)}`}
            alerta={cam.pctSenal !== null && cam.pctSenal < SENAL_MINIMA} />
        </div>
      </section>
      </div>

      {notas.length > 0 && (
        <section className="tarjeta hallazgos-mes hallazgos-periodo">
          <p className="antetitulo-reportes">Lo más importante del período</p>
          <ul>{notas.map((n) => <li key={n.texto} className={`hallazgo ${n.tono}`}>{n.texto}</li>)}</ul>
        </section>
      )}

      {filas.length === 0 ? (
        <section className="tarjeta"><p>No hay misiones entregadas en este período{hayFiltros ? ' con estos filtros' : ''}.</p></section>
      ) : (
        <>
          {porTramo.viajes > 0 && (
            <section className="tarjeta tarjeta-tramos">
              <p className="antetitulo-reportes">Dónde se va el tiempo</p>
              <BarraPartes titulo={`Tiempo por tramo en viajes con transbordo (mediana de ${porTramo.viajes} ${porTramo.viajes === 1 ? 'viaje' : 'viajes'})`} partes={porTramo.partes} />
            </section>
          )}

          <section className="tarjeta rejilla-graficos">
            <div>
              <GraficoColumnas titulo="Entregas por semana" unidad="entregas"
                datos={semanas.map((s) => ({ etiqueta: fechaCorta(s.semana), valor: s.entregas, detalle: `${formatoTn(s.toneladas)} TN` }))} />
              <details className="tabla-grafico">
                <summary>Ver tabla</summary>
                <table><thead><tr><th>Semana del</th><th>Entregas</th><th>Toneladas</th></tr></thead>
                  <tbody>{semanas.map((s) => <tr key={s.semana}><td>{fechaCorta(s.semana)}</td><td>{s.entregas}</td><td>{formatoTn(s.toneladas)}</td></tr>)}</tbody></table>
              </details>
            </div>
            <div>
              <GraficoBarras titulo="Toneladas por producto" unidad="TN"
                datos={porProducto.map((g) => ({ etiqueta: g.nombre, valor: g.toneladas, detalle: `${g.entregas} ${g.entregas === 1 ? 'entrega' : 'entregas'}` }))} />
              <details className="tabla-grafico">
                <summary>Ver tabla</summary>
                <table><thead><tr><th>Producto</th><th>Entregas</th><th>Toneladas</th><th>% del total</th></tr></thead>
                  <tbody>{porProducto.map((g) => <tr key={g.clave}><td>{g.nombre}</td><td>{g.entregas}</td><td>{formatoTn(g.toneladas)}</td><td>{tnTotal ? formatoPct(g.toneladas / tnTotal) : '—'}</td></tr>)}</tbody></table>
              </details>
            </div>
            <div>
              <GraficoBarras titulo="Toneladas por cliente" unidad="TN"
                datos={porCliente.map((c) => ({ etiqueta: c.cliente, valor: c.toneladas, detalle: `${c.entregas} entregas` }))} />
              <details className="tabla-grafico">
                <summary>Ver tabla</summary>
                <table><thead><tr><th>Cliente</th><th>Entregas</th><th>Toneladas</th></tr></thead>
                  <tbody>{porCliente.map((c) => <tr key={c.cliente}><td>{c.cliente}</td><td>{c.entregas}</td><td>{formatoTn(c.toneladas)}</td></tr>)}</tbody></table>
              </details>
            </div>
            <div>
              {motivos.length === 0
                ? <figure className="grafico"><figcaption>Incidencias por motivo</figcaption><p className="ayuda">Sin incidencias en el período.</p></figure>
                : <GraficoBarras titulo="Incidencias por motivo" unidad="misiones" unidadUno="misión" datos={motivos.map((m) => ({ etiqueta: textoMotivo(m.motivo), valor: m.misiones }))} />}
            </div>
            <div>
              <BarraMeta titulo="Llegada contra lo estimado" valor={puntualidad} meta={META_PUNTUALIDAD}
                detalle={r.conEstimada ? `${r.aTiempo} de ${r.conEstimada} misiones llegaron dentro de lo estimado al salir` : 'Se mide desde R2a: al salir, cada camión guarda su llegada estimada.'} />
            </div>
          </section>

          <section className="tarjeta rejilla-tablas">
            <TablaServicio titulo="Servicio por cliente" columna="Cliente" grupos={porClienteServ} meta={META_PUNTUALIDAD} />
            <TablaServicio titulo="Servicio por destino" columna="Destino" grupos={porDestino} meta={META_PUNTUALIDAD} />
            <TablaServicio titulo="Servicio por producto" columna="Producto" grupos={porProducto} meta={META_PUNTUALIDAD} />
          </section>

          {atrasadas.length > 0 && (
            <section className="tarjeta">
              <h2>Entregas más atrasadas</h2>
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Misión</th><th>Cliente</th><th>Destino</th><th>Comprometida</th><th>Entregada</th><th className="numero">Atraso</th><th>Incidencias</th></tr></thead>
                <tbody>{atrasadas.map(({ f, retraso }) => (
                  <tr key={f.id}>
                    <td><Link href={`/misiones/${f.id}`}>{f.codigo}</Link></td>
                    <td data-etiqueta="Cliente">{f.cliente}</td>
                    <td data-etiqueta="Destino">{f.destino} ({f.pais})</td>
                    <td data-etiqueta="Comprometida">{formatoHora(f.entrega_comprometida)}</td>
                    <td data-etiqueta="Entregada">{formatoHora(f.entrega)}</td>
                    <td data-etiqueta="Atraso" className="numero docs-faltan">{formatoHoras(retraso)}</td>
                    <td data-etiqueta="Incidencias">{f.incidencias === 0 ? 'Ninguna' : f.motivos.map(textoMotivo).join(', ')}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            </section>
          )}

          <section className="tarjeta no-imprimir">
            <h2>Transportistas</h2>
            <p style={{ marginBottom: 0 }}>
              La ficha de cada transportista (viajes, duración, señal GPS, incidencias, confirmación, presentación y rechazos) está en una sola
              pantalla: <Link href={`/cumplimiento?vista=transportistas&desde=${filtros.desde}&hasta=${filtros.hasta}`}>ver Transportistas de estas fechas</Link>.
            </p>
          </section>

          <section className="tarjeta">
            <h2>Detalle por misión ({filas.length})</h2>
            <div className="tabla-desplazable"><table className="tabla-reporte">
              <thead><tr>
                <th>Misión</th><th>Cliente</th><th>Destino</th><th>Salida de fábrica</th><th>Entrega</th><th>Duración</th>
                <th>Espera transbordo</th><th>Espera frontera</th><th>TN</th><th>Camiones</th><th>Docs</th><th>Contra lo comprometido</th><th>Incidencias</th>
              </tr></thead>
              <tbody>
                {filas.map((f) => {
                  const t = tiempos(f);
                  return (
                    <tr key={f.id}>
                      <td><Link href={`/misiones/${f.id}`}>{f.codigo}</Link>{f.fuera_programa && <span className="ayuda-campo" style={{ display: 'block' }}>Fuera del Programa</span>}</td>
                      <td>{f.cliente}</td>
                      <td>{f.destino} ({f.pais})</td>
                      <td>{formatoHora(f.salida)}</td>
                      <td>{formatoHora(f.entrega)}</td>
                      <td>{formatoHoras(t.viaje)}</td>
                      <td>{f.transbordo ? formatoHoras(t.esperaTransbordo) : 'sin transbordo'}</td>
                      <td>{formatoHoras(t.frontera)}</td>
                      <td>{formatoTn(f.toneladas)}</td>
                      <td>{f.camiones.map((c) => `${c.placa} (${c.transportista}${f.transbordo ? `, tramo ${c.tramo}` : ''})`).join(' · ')}</td>
                      <td>{f.docs_completos ? '✓ Completos' : <span className="docs-faltan">Incompletos</span>}</td>
                      <td>{t.retraso === null ? '—' : t.retraso === 0 ? '✓ A tiempo' : <span className="docs-faltan">{formatoHoras(t.retraso)} tarde</span>}</td>
                      <td>{f.incidencias === 0 ? 'Ninguna' : f.motivos.map(textoMotivo).join(', ')}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table></div>
          </section>
        </>
      )}
    </>
  );
}

/** Entregas, toneladas y llegada contra lo estimado de un grupo (cliente, destino o producto). */
function TablaServicio({ titulo, columna, grupos, meta }: { titulo: string; columna: string; grupos: GrupoServicio[]; meta: number }) {
  return (
    <div>
      <h2>{titulo}</h2>
      <div className="tabla-desplazable"><table className="tabla-tarjetas">
        <thead><tr><th>{columna}</th><th className="numero">Entregas</th><th className="numero">TN</th><th className="numero">Dentro de lo estimado</th><th className="numero">Atraso típico</th><th className="numero">Duración típica</th></tr></thead>
        <tbody>{grupos.map((g) => {
          const p = g.conEstimada ? g.aTiempo / g.conEstimada : null;
          return (
            <tr key={g.clave}>
              <td>{g.nombre}</td>
              <td data-etiqueta="Entregas" className="numero">{g.entregas}</td>
              <td data-etiqueta="TN" className="numero">{formatoTn(g.toneladas)}</td>
              <td data-etiqueta="Dentro de lo estimado" className={`numero${p !== null && p < meta ? ' docs-faltan' : ''}`}>
                {p === null ? '—' : `${formatoPct(p)} (${g.aTiempo}/${g.conEstimada})`}
              </td>
              <td data-etiqueta="Atraso típico" className="numero">{g.retrasoMediano === null ? '—' : formatoHoras(g.retrasoMediano)}</td>
              <td data-etiqueta="Duración típica" className="numero">{formatoHoras(g.duracionMediana)}</td>
            </tr>
          );
        })}</tbody>
      </table></div>
    </div>
  );
}
