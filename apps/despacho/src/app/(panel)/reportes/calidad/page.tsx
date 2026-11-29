import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCalidadCarga } from '@/lib/calidadCargaServidor';
import {
  analizarCamion, faltanteKg, faltantesPorLote, fichasInspeccion, puntosQueFallan, resumirCalidad, type AnalisisCamion,
} from '@/lib/calidadCarga';
import { formatoHoras, formatoPct, leerFiltros } from '@/lib/reportes';
import { formatoKg } from '@/lib/lotes';
import { textoPunto, PUNTOS_INSPECCION } from '@/lib/inspeccion';
import { fechaHoraBolivia } from '@/lib/programa';
import { formatoFecha } from '@/lib/pedidos';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import Definicion from '@/componentes/Definicion';
import { GraficoBarras } from '@/componentes/GraficosReporte';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

function Cifra({ titulo, valor, detalle, alerta, definicion }: { titulo: string; valor: string; detalle?: string; alerta?: boolean; definicion?: string }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}{definicion && <> <Definicion texto={definicion} /></>}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

const de = (n: number, total: number) => `${n} de ${total}`;
const pctKg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })} %`;

/** Qué le faltó al camión al salir de fábrica. */
function faltas(a: AnalisisCamion): string[] {
  return [a.sinInspeccion && 'inspección aprobada', a.sinPrecinto && 'precinto (carga sin cerrar)', a.sinLotes && 'lotes'].filter((x): x is string => !!x);
}

/** Calidad de carga en fábrica: inspecciones, salidas incompletas, tiempos, lotes y faltantes. */
export default async function PaginaCalidadCarga({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const filtros = leerFiltros(sp);
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }, { data: transportistas }] = await Promise.all([
    cargarCalidadCarga(filtros.desde, filtros.hasta),
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
  ]);
  // Decisión 5 del plan: comercial no ve la calidad de carga.
  if (permisos.soloClientesPropios) notFound();

  const t = filtros.transportista;
  const nombreT = t ? (transportistas ?? []).find((x) => x.id === t)?.razon_social : undefined;
  const camiones = datos.camiones.filter((c) => !t || c.transportista_id === t).map((c) => analizarCamion(c, datos.toleranciaLotes));
  const inspecciones = datos.inspecciones.filter((i) => !t || i.transportista_id === t);
  const entregas = datos.entregas.filter((e) => !nombreT || e.transportista === nombreT);
  const r = resumirCalidad(inspecciones, camiones, entregas);
  const puntos = puntosQueFallan(inspecciones);
  const fichas = fichasInspeccion(inspecciones, camiones);
  const incompletas = camiones.filter((a) => a.sinInspeccion || a.sinPrecinto || a.sinLotes);
  const liberados = camiones.filter((a) => a.liberado);
  const rechazos = inspecciones.filter((i) => i.resultado === 'rechazado');
  const fueraTolerancia = camiones.filter((a) => a.lotesBalanza?.fuera).sort((a, b) => b.lotesBalanza!.pct - a.lotesBalanza!.pct);
  const sinBalanza = camiones.filter((a) => !a.sinLotes && a.camion.toneladas_cargadas == null).length;
  const lentos = [...camiones].filter((a) => a.espera !== null || a.carga !== null)
    .sort((a, b) => ((b.espera ?? 0) + (b.carga ?? 0)) - ((a.espera ?? 0) + (a.carga ?? 0))).slice(0, 5);
  const porLote = faltantesPorLote(entregas);
  const q = new URLSearchParams({ desde: filtros.desde, hasta: filtros.hasta });
  if (t) q.set('transportista', t);

  return (
    <>
      <NavReportes activa="calidad" esComercial={false} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Calidad de carga en fábrica</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Camiones que salieron de fábrica e inspecciones hechas entre el {formatoFecha(filtros.desde)} y el {formatoFecha(filtros.hasta)}{nombreT ? `, de ${nombreT}` : ''}.
              {!datos.inspeccionObligatoria && ' La inspección está en modo «solo alerta»: un camión puede salir sin ella.'}
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            <a className="boton secundario" href={`/reportes/calidad/exportar?${q.toString()}`}>Exportar a Excel (CSV)</a>
            <BotonImprimir />
          </div>
        </div>

        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Desde<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          <label>Transportista
            <select name="transportista" defaultValue={t ?? ''}>
              <option value="">Todos</option>
              {(transportistas ?? []).map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
            </select>
          </label>
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {t && <Link href={`/reportes/calidad?desde=${filtros.desde}&hasta=${filtros.hasta}`} className="enlace-cancelar">Quitar transportista</Link>}
          </div>
        </FiltrosAutomaticos>

        {datos.error ? <p className="mensaje-error">No se pudo armar el reporte: {datos.error}</p> : (
          <>
            <div className="cifras">
              <Cifra titulo="Salidas de fábrica" valor={String(r.salidas)} detalle="camiones del tramo 1" />
              <Cifra titulo="Salidas completas" valor={formatoPct(r.salidasCompletas)} detalle={`${de(r.salidas - incompletas.length, r.salidas)} con inspección, precinto y lotes`}
                alerta={incompletas.length > 0} definicion="Camiones que salieron con la inspección aprobada, la carga cerrada con precinto y los lotes registrados. Un camión liberado por el administrador cuenta como completo en inspección y precinto." />
              <Cifra titulo="Inspecciones" valor={String(r.inspecciones)} detalle={`${r.aprobadas} aprobadas · ${r.rechazadas} rechazadas`} />
              <Cifra titulo="Camiones rechazados" valor={formatoPct(r.tasaRechazo)} detalle={`${de(r.camionesRechazados, r.camionesInspeccionados)} inspeccionados`}
                alerta={r.camionesRechazados > 0} definicion="Camiones rechazados al menos una vez en la inspección ÷ camiones inspeccionados. Un camión rechazado puede limpiarse y aprobarse después." />
              <Cifra titulo="Espera en fábrica" valor={formatoHoras(r.esperaMediana)} detalle={`mediana · peor 10 %: ${formatoHoras(r.esperaPeor10)}`}
                definicion="Desde que el camión llega a fábrica hasta que se aprueba su inspección y empieza la carga." />
              <Cifra titulo="Duración de la carga" valor={formatoHoras(r.cargaMediana)} detalle={`mediana · peor 10 %: ${formatoHoras(r.cargaPeor10)}`}
                definicion="Desde el inicio de carga (inspección aprobada) hasta que almacén cierra la carga con el precinto." />
              <Cifra titulo="Lotes fuera de tolerancia" valor={String(r.lotesFuera)} detalle={`de ${r.conBalanza} con lotes y balanza · ±${pctKg(datos.toleranciaLotes)}`} alerta={r.lotesFuera > 0}
                definicion="Camiones en los que la suma de los lotes difiere del neto de balanza en más de la tolerancia." />
              <Cifra titulo="Entregas con faltante" valor={String(r.entregasFaltante)} detalle={r.faltanteKg ? `${formatoKg(r.faltanteKg)} en total` : 'en el período'} alerta={r.entregasFaltante > 0} />
            </div>
            {r.salidas > 0 && r.salidas < MINIMO_REPRESENTATIVO && (
              <p className="clave-aviso">Pocos datos todavía ({r.salidas} salidas): los porcentajes pueden cambiar mucho con cada camión.</p>
            )}
          </>
        )}
      </section>

      {!datos.error && r.salidas === 0 && r.inspecciones === 0 && r.entregasFaltante === 0 && (
        <section className="tarjeta"><p>No hay salidas de fábrica, inspecciones ni entregas con faltante en este período.</p></section>
      )}

      {(incompletas.length > 0 || liberados.length > 0) && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Salidas que requieren atención</h2>
          {incompletas.length > 0 && (
            <>
              <h3>Salieron sin inspección, sin precinto o sin lotes ({incompletas.length})</h3>
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Misión</th><th>Placa</th><th>Transportista</th><th>Cliente</th><th>Salida</th><th>Le faltó</th></tr></thead>
                <tbody>{incompletas.map((a) => (
                  <tr key={a.camion.id}>
                    <td><Link href={`/misiones/${a.camion.mision_id}`}>{a.camion.mision}</Link></td>
                    <td data-etiqueta="Placa">{a.camion.placa}</td>
                    <td data-etiqueta="Transportista">{a.camion.transportista}</td>
                    <td data-etiqueta="Cliente">{a.camion.cliente}</td>
                    <td data-etiqueta="Salida">{fechaHoraBolivia(a.camion.salida)}</td>
                    <td data-etiqueta="Le faltó" className="docs-faltan">{faltas(a).join(', ')}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            </>
          )}
          {liberados.length > 0 && (
            <>
              <h3>Liberados por el administrador ({liberados.length})</h3>
              <ul className="lista-simple">
                {liberados.map((a) => (
                  <li key={a.camion.id}>
                    <Link href={`/misiones/${a.camion.mision_id}`}>{a.camion.mision}</Link> · {a.camion.placa} · {a.camion.transportista} ·
                    {' '}{fechaHoraBolivia(a.camion.liberado_en)} · motivo: {a.camion.liberado_motivo ?? '—'}
                  </li>
                ))}
              </ul>
            </>
          )}
        </section>
      )}

      {r.inspecciones > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Inspecciones del camión</h2>
          {puntos.length > 0 ? (
            <GraficoBarras titulo="Puntos que más fallan en los rechazos" unidad="rechazos" unidadUno="rechazo"
              datos={puntos.map((p) => ({ etiqueta: p.punto, valor: p.veces }))} />
          ) : <p>Ninguna inspección rechazada en el período.</p>}

          <h3>Por transportista</h3>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr>
              <th>Transportista</th><th className="numero">Camiones inspeccionados</th><th className="numero">Rechazados</th>
              <th className="numero">Inspecciones</th><th className="numero">Salidas</th><th className="numero">Salidas sin inspección</th><th>Punto que más falla</th>
            </tr></thead>
            <tbody>{fichas.map((f) => (
              <tr key={f.transportista_id}>
                <td>{f.transportista}</td>
                <td data-etiqueta="Camiones inspeccionados" className="numero">{f.camionesInspeccionados}</td>
                <td data-etiqueta="Rechazados" className={`numero${f.camionesRechazados ? ' docs-faltan' : ''}`}>
                  {f.camionesRechazados ? `${f.camionesRechazados} (${formatoPct(f.camionesInspeccionados ? f.camionesRechazados / f.camionesInspeccionados : null)})` : '—'}
                </td>
                <td data-etiqueta="Inspecciones" className="numero">{f.inspecciones}</td>
                <td data-etiqueta="Salidas" className="numero">{f.salidas}</td>
                <td data-etiqueta="Salidas sin inspección" className={`numero${f.salidasSinInspeccion ? ' docs-faltan' : ''}`}>{f.salidasSinInspeccion || '—'}</td>
                <td data-etiqueta="Punto que más falla">{f.puntoFrecuente ?? '—'}</td>
              </tr>
            ))}</tbody>
          </table></div>

          {rechazos.length > 0 && (
            <>
              <h3>Rechazos ({rechazos.length})</h3>
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Fecha</th><th>Misión</th><th>Placa</th><th>Transportista</th><th>No cumplió</th><th>Motivo</th><th>Carga anterior</th></tr></thead>
                <tbody>{rechazos.map((i) => (
                  <tr key={i.id}>
                    <td>{fechaHoraBolivia(i.realizada_en)}</td>
                    <td data-etiqueta="Misión">{i.mision_id ? <Link href={`/misiones/${i.mision_id}`}>{i.mision}</Link> : i.mision}</td>
                    <td data-etiqueta="Placa">{i.placa}</td>
                    <td data-etiqueta="Transportista">{i.transportista}</td>
                    <td data-etiqueta="No cumplió">{PUNTOS_INSPECCION.filter((p) => i.puntos?.[p.id] === false).map((p) => textoPunto(p.id)).join('; ') || '—'}</td>
                    <td data-etiqueta="Motivo">{i.motivo ?? '—'}</td>
                    <td data-etiqueta="Carga anterior">{i.carga_anterior ?? '—'}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            </>
          )}
        </section>
      )}

      {r.salidas > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Tiempos en fábrica</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Tramo</th><th className="numero">Mediana</th><th className="numero">Peor 10 %</th><th className="numero">Camiones con dato</th></tr></thead>
            <tbody>
              <tr>
                <td>Espera: llegada a fábrica → inicio de carga</td>
                <td data-etiqueta="Mediana" className="numero">{formatoHoras(r.esperaMediana)}</td>
                <td data-etiqueta="Peor 10 %" className="numero">{formatoHoras(r.esperaPeor10)}</td>
                <td data-etiqueta="Camiones con dato" className="numero">{de(r.conEspera, r.salidas)}</td>
              </tr>
              <tr>
                <td>Carga: inicio → cierre con precinto</td>
                <td data-etiqueta="Mediana" className="numero">{formatoHoras(r.cargaMediana)}</td>
                <td data-etiqueta="Peor 10 %" className="numero">{formatoHoras(r.cargaPeor10)}</td>
                <td data-etiqueta="Camiones con dato" className="numero">{de(r.conCarga, r.salidas)}</td>
              </tr>
            </tbody>
          </table></div>
          {(r.conEspera < r.salidas || r.conCarga < r.salidas) && (
            <p className="ayuda">
              Un camión no tiene dato si no se marcó su llegada a fábrica (en Programa), si salió sin inspección aprobada o si no se cerró su carga en Almacén.
            </p>
          )}
          {lentos.length > 0 && (
            <>
              <h3>Los que más tardaron</h3>
              <ul className="lista-simple">
                {lentos.map((a) => (
                  <li key={a.camion.id}>
                    <Link href={`/misiones/${a.camion.mision_id}`}>{a.camion.mision}</Link> · {a.camion.placa} · {a.camion.transportista} ·
                    {' '}espera {formatoHoras(a.espera)} · carga {formatoHoras(a.carga)}
                  </li>
                ))}
              </ul>
            </>
          )}
        </section>
      )}

      {r.salidas > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Lotes frente a balanza</h2>
          <p className="ayuda">
            Se compara la suma de los lotes de cada camión con el neto de balanza. Tolerancia: ±{pctKg(datos.toleranciaLotes)}.
            {sinBalanza > 0 && ` ${sinBalanza} ${sinBalanza === 1 ? 'camión tiene' : 'camiones tienen'} lotes pero no peso de balanza.`}
            {r.sinLotes > 0 && ` ${r.sinLotes} ${r.sinLotes === 1 ? 'salió' : 'salieron'} sin lotes.`}
          </p>
          {fueraTolerancia.length === 0 ? <p>{r.conBalanza ? 'Todos los camiones con lotes y balanza están dentro de la tolerancia.' : 'Ningún camión tiene lotes y balanza para comparar.'}</p> : (
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Misión</th><th>Placa</th><th>Transportista</th><th className="numero">Lotes</th><th className="numero">Balanza (neto)</th><th className="numero">Diferencia</th></tr></thead>
              <tbody>{fueraTolerancia.map((a) => (
                <tr key={a.camion.id}>
                  <td><Link href={`/misiones/${a.camion.mision_id}`}>{a.camion.mision}</Link></td>
                  <td data-etiqueta="Placa">{a.camion.placa}</td>
                  <td data-etiqueta="Transportista">{a.camion.transportista}</td>
                  <td data-etiqueta="Lotes" className="numero">{formatoKg(a.camion.kg_lotes ?? 0)}</td>
                  <td data-etiqueta="Balanza (neto)" className="numero">{formatoKg((a.camion.toneladas_cargadas ?? 0) * 1000)}</td>
                  <td data-etiqueta="Diferencia" className="numero docs-faltan">
                    {a.lotesBalanza!.difKg > 0 ? '+' : '−'}{formatoKg(Math.abs(a.lotesBalanza!.difKg))} ({pctKg(a.lotesBalanza!.pct)})
                  </td>
                </tr>
              ))}</tbody>
            </table></div>
          )}
        </section>
      )}

      {entregas.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Faltantes en la entrega por lote</h2>
          <p className="ayuda">
            Entregas en las que el cliente recibió menos de lo despachado (más de ±{pctKg(datos.toleranciaEntrega)} o con novedad «faltante»),
            y los lotes que llevaba esa misión. Un lote que se repite puede indicar un problema de envasado o de conteo en fábrica.
          </p>
          {porLote.length > 0 && (
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Lote</th><th>Producto</th><th className="numero">Entregas con faltante</th><th className="numero">Faltante de esas entregas</th><th>Misiones</th></tr></thead>
              <tbody>{porLote.map((l) => (
                <tr key={`${l.producto}|${l.lote}`}>
                  <td><Link href={`/lotes?q=${encodeURIComponent(l.lote)}`}>{l.lote}</Link></td>
                  <td data-etiqueta="Producto">{l.producto}</td>
                  <td data-etiqueta="Entregas con faltante" className={`numero${l.entregas > 1 ? ' docs-faltan' : ''}`}>{l.entregas}</td>
                  <td data-etiqueta="Faltante de esas entregas" className="numero">{formatoKg(l.faltanteKg)}</td>
                  <td data-etiqueta="Misiones">{l.misiones.join(', ')}</td>
                </tr>
              ))}</tbody>
            </table></div>
          )}
          <h3>Entregas con faltante ({entregas.length})</h3>
          <ul className="lista-simple">
            {entregas.map((e) => (
              <li key={e.asignacion_id}>
                {e.mision_id ? <Link href={`/misiones/${e.mision_id}`}>{e.mision}</Link> : e.mision} · {e.cliente} · {e.transportista} ·
                {' '}{fechaHoraBolivia(e.registrada_en)} · faltan {formatoKg(faltanteKg(e))} de {formatoKg(e.kg_despachados)}
                {e.lotes.length === 0 && ' · sin lotes registrados'}
              </li>
            ))}
          </ul>
        </section>
      )}
    </>
  );
}
