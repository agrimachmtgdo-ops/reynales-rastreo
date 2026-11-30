import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { armarResumen, type FilaResumen } from '@/lib/evaluacionResumen';
import {
  INDICADORES, MINIMO_INDICADORES, MINIMO_VIAJES, MINIMO_VIAJES_DEPENDENCIA, PUNTAJE_ATENCION, PUNTAJE_CUMPLE, TEXTO_ESTADO, UMBRAL_DEPENDENCIA,
  type Tramo,
} from '@/lib/evaluacion';
import { formatoBs, formatoUsd } from '@/lib/costos';
import { formatoPct, formatoTn } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import EstadoServicio, { COLOR_ESTADO, MarcaIndicador } from '@/componentes/EstadoServicio';
import { GraficoBarrasReferencia } from '@/componentes/GraficosReporte';
import { formatoPuntaje, leerFiltrosEvaluacion, parametrosEvaluacion, textoIndicador, variacion } from './filtros';

export const dynamic = 'force-dynamic';

const NOMBRE_TRAMO: Record<Tramo, string> = { 1: 'Tramo 1 · salen de fábrica', 2: 'Tramo 2 · salen del transbordo' };

function Cifra({ titulo, valor, detalle, alerta }: { titulo: string; valor: string; detalle?: string; alerta?: boolean }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

const textoDif = (d: number | null) => (d === null ? '—' : Math.abs(d) < 0.005 ? 'igual' : `${d > 0 ? '+' : '−'}${Math.round(Math.abs(d) * 100)} %`);

function TablaServicio({ filas, tramo, veCostos, q }: { filas: FilaResumen[]; tramo: Tramo; veCostos: boolean; q: string }) {
  const indicadores = INDICADORES.filter((i) => i.peso[tramo] > 0);
  return (
    <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-evaluacion">
      <thead><tr>
        <th className="numero">Puesto</th><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Puntaje</th><th>Estado</th>
        {indicadores.map((i) => <th key={i.id} className="numero" title={i.calculo}>{i.nombre}<span className="ayuda-campo" style={{ display: 'block', fontWeight: 400 }}>peso {i.peso[tramo]}</span></th>)}
        <th>Riesgo</th><th>Acción sugerida</th>
      </tr></thead>
      <tbody>{filas.map((f) => {
        const v = variacion(f.puntaje, f.anterior);
        return (
          <tr key={f.transportista_id}>
            <td data-etiqueta="Puesto" className="numero">{f.puesto ?? '—'}</td>
            <td data-etiqueta="Transportista"><Link href={`/reportes/transportistas/${f.transportista_id}?${q}`}>{f.transportista}</Link></td>
            <td data-etiqueta="Viajes" className="numero">{f.viajes}</td>
            <td data-etiqueta="Puntaje" className="numero">
              <strong>{formatoPuntaje(f.puntaje)}</strong>
              {v && <span className="ayuda-campo" style={{ display: 'block' }} title="Frente al período anterior del mismo largo">{v}</span>}
            </td>
            <td data-etiqueta="Estado"><EstadoServicio estado={f.estado} />
              {f.estado === 'pocos_datos' && <span className="ayuda-campo" style={{ display: 'block' }}>{f.viajes < MINIMO_VIAJES ? `${f.viajes} de ${MINIMO_VIAJES} viajes` : `${f.medidos} de ${MINIMO_INDICADORES[tramo]} indicadores`}</span>}
            </td>
            {indicadores.map((def) => {
              const ind = f.indicadores.find((x) => x.id === def.id)!;
              const t = textoIndicador(ind);
              return (
                <td key={def.id} data-etiqueta={def.nombre} className="numero">
                  {t.valor} <MarcaIndicador cumple={ind.cumple} />
                  {t.detalle && <span className="ayuda-campo" style={{ display: 'block' }}>{t.detalle}</span>}
                </td>
              );
            })}
            <td data-etiqueta="Riesgo">{f.riesgos.length ? <ul className="lista-riesgos">{f.riesgos.map((r) => <li key={r.id}>{r.texto}</li>)}</ul> : '—'}</td>
            <td data-etiqueta="Acción sugerida">{f.accion}
              {veCostos && f.costo?.difRuta != null && <span className="ayuda-campo" style={{ display: 'block' }}>costo/TN {textoDif(f.costo.difRuta)} vs. su ruta</span>}
            </td>
          </tr>
        );
      })}</tbody>
    </table></div>
  );
}

/** Reportes R7b: evaluación de transportistas (servicio, costo y riesgo, con acción sugerida). */
export default async function PaginaTransportistas({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const f = leerFiltrosEvaluacion(await searchParams);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportistas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
  ]);
  if (permisos.soloClientesPropios) notFound();
  const veCostos = permisos.veCostos;
  const pestana = veCostos ? f.pestana : 'servicio';
  const r = await armarResumen(f.desde, f.hasta, veCostos);
  const filas = f.transportista ? r.filas.filter((x) => x.transportista_id === f.transportista) : r.filas;
  const costos = r.costos && f.transportista ? r.costos.filter((c) => c.transportista_id === f.transportista) : r.costos;
  const periodo = f.desde === f.hasta ? `el ${formatoFecha(f.desde)}` : `del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)}`;
  const q = parametrosEvaluacion({ desde: f.desde, hasta: f.hasta });
  const qFiltro = parametrosEvaluacion(f);
  const noCumple = new Set(r.filas.filter((x) => x.estado === 'no_cumple').map((x) => x.transportista_id));
  const atencion = new Set(r.filas.filter((x) => x.estado === 'atencion').map((x) => x.transportista_id));
  const viajesT = { 1: r.datos.viajes.filter((v) => v.tramo === 1).length, 2: r.datos.viajes.filter((v) => v.tramo === 2).length };
  const sinDatos = r.filas.length === 0;

  return (
    <>
      <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Evaluación de transportistas</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Período {periodo}. Servicio, costo y riesgo se muestran por separado; la acción sugerida es una guía para conversar, no una decisión automática.
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            {!r.error && !sinDatos && <a className="boton secundario" href={`/reportes/transportistas/exportar?${qFiltro}`}>Descargar Excel</a>}
            {veCostos && <Link className="boton secundario" href={`/reportes/viajes?${q}`}>Detalle de viajes</Link>}
            <BotonImprimir />
          </div>
        </div>

        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Desde<input type="date" name="desde" defaultValue={f.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={f.hasta} /></label>
          <label>Transportista
            <select name="transportista" defaultValue={f.transportista ?? ''}>
              <option value="">Todos</option>
              {(transportistas ?? []).map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
            </select>
          </label>
          {pestana === 'costos' && <input type="hidden" name="pestana" value="costos" />}
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {f.transportista && <Link href={`/reportes/transportistas?${q}${pestana === 'costos' ? '&pestana=costos' : ''}`} className="enlace-cancelar">Quitar filtro</Link>}
          </div>
        </FiltrosAutomaticos>

        {r.error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {r.error}</p>}
        {sinDatos ? <p>No hubo viajes ni camiones pedidos {periodo}. Elija otro período.</p> : (
          <div className="cifras">
            <Cifra titulo="Viajes" valor={String(r.datos.viajes.length)} detalle={`${viajesT[1]} de fábrica · ${viajesT[2]} de transbordo`} />
            {veCostos && r.totalCosto && <Cifra titulo="Costo total" valor={formatoBs(r.totalCosto.costoBs)} detalle={formatoUsd(r.totalCosto.costoUsd)} alerta={r.totalCosto.conCosto < r.totalCosto.viajes} />}
            {veCostos && r.totalCosto && <Cifra titulo="Costo por tonelada" valor={formatoBs(r.totalCosto.porTnBs, 2)} detalle={formatoUsd(r.totalCosto.porTnUsd, 2)} />}
            <Cifra titulo="No cumple" valor={String(noCumple.size)} detalle={`${atencion.size} en atención`} alerta={noCumple.size > 0} />
          </div>
        )}
        {veCostos && r.errorCostos && <p className="ayuda">Costos: {r.errorCostos}</p>}
      </section>

      {!sinDatos && veCostos && (
        <nav className="pestanas no-imprimir" aria-label="Vista">
          <Link href={`/reportes/transportistas?${qFiltro}`} className={pestana === 'servicio' ? 'activa' : undefined} aria-current={pestana === 'servicio' ? 'page' : undefined}>Servicio</Link>
          <Link href={`/reportes/transportistas?${qFiltro}&pestana=costos`} className={pestana === 'costos' ? 'activa' : undefined} aria-current={pestana === 'costos' ? 'page' : undefined}>Costos</Link>
        </nav>
      )}

      {!sinDatos && pestana === 'servicio' && ([1, 2] as Tramo[]).map((tramo) => {
        const delTramo = filas.filter((x) => x.tramo === tramo);
        if (!delTramo.length) return null;
        const conPuntaje = delTramo.filter((x) => x.puntaje !== null);
        return (
          <section key={tramo} className="tarjeta">
            <h2 style={{ marginTop: 0 }}>{NOMBRE_TRAMO[tramo]}</h2>
            <GraficoBarrasReferencia
              titulo="Puntaje de servicio (0 a 100)" maximo={100} formato={(v) => formatoPuntaje(v)}
              referencia={{ valor: PUNTAJE_CUMPLE, texto: `cumple desde ${PUNTAJE_CUMPLE}` }}
              datos={conPuntaje.map((x) => ({ etiqueta: x.transportista, valor: x.puntaje!, texto: TEXTO_ESTADO[x.estado], color: COLOR_ESTADO[x.estado], detalle: `${x.viajes} viajes` }))}
            />
            <TablaServicio filas={delTramo} tramo={tramo} veCostos={veCostos} q={q} />
          </section>
        );
      })}

      {!sinDatos && pestana === 'servicio' && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Cómo se calcula</h2>
          <ul className="ayuda" style={{ margin: 0 }}>
            <li>Cada indicador cuenta su cumplimiento frente a la meta (con tope en la meta) y se pondera; 100 significa todos los indicadores medidos en su meta. Si falta un indicador, su peso se reparte entre los demás.</li>
            <li>Metas: presentación {formatoPct(r.metas.presentacion)}, puntualidad {formatoPct(r.metas.puntualidad)}, calidad en fábrica {formatoPct(r.metas.calidad)}, señal {formatoPct(r.metas.senal)} y entrega sin novedad {formatoPct(r.metas.entrega)}.</li>
            <li>«Cumple» desde {PUNTAJE_CUMPLE} puntos; «Atención» de {PUNTAJE_ATENCION} a {PUNTAJE_CUMPLE}; «No cumple» por debajo de {PUNTAJE_ATENCION}. Para tener puntaje hacen falta {MINIMO_VIAJES} viajes y {MINIMO_INDICADORES[1]} indicadores medidos ({MINIMO_INDICADORES[2]} en el tramo 2).</li>
            <li>Cada dato cuenta por su propia fecha: presentación y puntualidad, por la carga planificada; viajes y calidad, por la salida; señal y entrega, por la fecha de entrega de la misión.</li>
            <li>Riesgo: dependencia si un transportista hace más del {Math.round(UMBRAL_DEPENDENCIA * 100)} % de los viajes (desde {MINIMO_VIAJES_DEPENDENCIA} viajes en total), 2 o más ausencias, más del 10 % de viajes sin costo o puntaje en caída 2 meses seguidos.</li>
            <li>Acción sugerida: «Cumple» y costo igual o hasta 10 % sobre su ruta, mantener; más de 10 % sobre su ruta, negociar; «Atención», conversar; «No cumple», reducir viajes o aplicar la penalidad.</li>
          </ul>
        </section>
      )}

      {!sinDatos && pestana === 'costos' && costos && r.rutas && (
        <>
          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Costo por transportista</h2>
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-totales">
              <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Toneladas</th><th className="numero">Total Bs</th><th className="numero">Total $us</th>
                <th className="numero">Por viaje Bs</th><th className="numero">Por viaje $us</th><th className="numero">Por TN Bs</th><th className="numero">Por TN $us</th><th className="numero">Vs. su ruta</th></tr></thead>
              <tbody>{costos.map((c) => (
                <tr key={c.transportista_id}>
                  <td><Link href={`/reportes/transportistas/${c.transportista_id}?${q}`}>{c.transportista}</Link></td>
                  <td data-etiqueta="Viajes" className="numero">{c.viajes}{c.conCosto < c.viajes && <span className="ayuda-campo" style={{ display: 'block' }}>{c.viajes - c.conCosto} sin costo</span>}</td>
                  <td data-etiqueta="Toneladas" className="numero">{formatoTn(c.toneladas)}</td>
                  <td data-etiqueta="Total Bs" className="numero">{formatoBs(c.costoBs, 2)}</td>
                  <td data-etiqueta="Total $us" className="numero">{formatoUsd(c.costoUsd, 2)}</td>
                  <td data-etiqueta="Por viaje Bs" className="numero">{formatoBs(c.porViajeBs, 2)}</td>
                  <td data-etiqueta="Por viaje $us" className="numero">{formatoUsd(c.porViajeUsd, 2)}</td>
                  <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(c.porTnBs, 2)}</td>
                  <td data-etiqueta="Por TN $us" className="numero">{formatoUsd(c.porTnUsd, 2)}</td>
                  <td data-etiqueta="Vs. su ruta" className="numero">{textoDif(c.difRuta)}</td>
                </tr>
              ))}</tbody>
            </table></div>
            <p className="ayuda" style={{ marginBottom: 0 }}>
              Viajes por fecha de salida (de fábrica o del transbordo). «Vs. su ruta» compara lo que costó cada tonelada con el promedio de los demás
              transportistas en las mismas rutas; sin otro transportista en la ruta, no hay comparación. Dólares a {(r.tipoCambio ?? 0).toLocaleString('es-BO')} Bs.
            </p>
          </section>

          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Costo por tonelada en cada ruta</h2>
            <div className="rejilla-graficos">
              {r.rutas.filter((ruta) => ruta.transportistas.some((t) => t.porTnBs !== null)).slice(0, 6).map((ruta) => (
                <GraficoBarrasReferencia key={ruta.ruta} titulo={ruta.ruta} formato={(v) => formatoBs(v, 0)}
                  referencia={ruta.porTnBs !== null ? { valor: ruta.porTnBs, texto: `promedio ${formatoBs(ruta.porTnBs, 0)}` } : undefined}
                  datos={ruta.transportistas.filter((t) => t.porTnBs !== null).map((t) => ({ etiqueta: t.transportista, valor: t.porTnBs!, detalle: `${t.viajes} viajes` }))} />
              ))}
            </div>
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Ruta</th><th className="numero">Viajes</th><th className="numero">Promedio por TN Bs</th><th className="numero">Promedio por TN $us</th><th>Transportistas (de menor a mayor costo por TN)</th></tr></thead>
              <tbody>{r.rutas.map((ruta) => (
                <tr key={ruta.ruta}>
                  <td>{ruta.ruta}</td>
                  <td data-etiqueta="Viajes" className="numero">{ruta.viajes}</td>
                  <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(ruta.porTnBs, 2)}</td>
                  <td data-etiqueta="Por TN $us" className="numero">{formatoUsd(ruta.porTnUsd, 2)}</td>
                  <td data-etiqueta="Transportistas">{ruta.transportistas.map((t) => `${t.transportista} (${t.porTnBs === null ? 'sin costo' : formatoBs(t.porTnBs, 0)})`).join(' · ')}</td>
                </tr>
              ))}</tbody>
            </table></div>
          </section>
        </>
      )}
      {!sinDatos && pestana === 'costos' && !costos && <section className="tarjeta"><p className="mensaje-error">{r.errorCostos ?? 'No se pudieron leer los costos.'}</p></section>}
    </>
  );
}
