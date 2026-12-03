import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarCostos } from '@/lib/costosServidor';
import { costosPor, costosPorMes, formatoBs, formatoUsd, resumirCostos, textoAjuste, textoTarifa, type GrupoCosto } from '@/lib/costos';
import { formatoPct, formatoTn, leerFiltros } from '@/lib/reportes';
import { nombreMes, periodoMes, ultimosMeses } from '@/lib/tendencia';
import { formatoFecha } from '@/lib/pedidos';
import { fechaHoraBolivia } from '@/lib/programa';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import Definicion from '@/componentes/Definicion';
import FormularioAccion from '@/componentes/FormularioAccion';
import { GraficoBarras, GraficoLinea } from '@/componentes/GraficosReporte';
import { fijarTipoCambio } from './acciones';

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

function TablaGrupos({ titulo, primera, grupos, viajes = 'Viajes' }: { titulo: string; primera: string; grupos: GrupoCosto[]; viajes?: string }) {
  if (grupos.length === 0) return null;
  return (
    <>
      <h3>{titulo}</h3>
      <div className="tabla-desplazable"><table className="tabla-tarjetas">
        <thead><tr><th>{primera}</th><th className="numero">{viajes}</th><th className="numero">Toneladas</th><th className="numero">Costo total</th><th className="numero">Costo por TN</th><th className="numero">Sin costo</th></tr></thead>
        <tbody>{grupos.map((g) => (
          <tr key={g.id}>
            <td>{g.nombre}</td>
            <td data-etiqueta={viajes} className="numero">{g.viajes}</td>
            <td data-etiqueta="Toneladas" className="numero">{formatoTn(g.toneladas)}</td>
            <td data-etiqueta="Costo total" className="numero">{formatoBs(g.costo)}</td>
            <td data-etiqueta="Costo por TN" className="numero">{formatoBs(g.costoPorTn)}</td>
            <td data-etiqueta="Sin costo" className={`numero${g.sinCosto ? ' docs-faltan' : ''}`}>{g.sinCosto ? `${g.sinCosto} camión${g.sinCosto === 1 ? '' : 'es'}` : '—'}</td>
          </tr>
        ))}</tbody>
      </table></div>
    </>
  );
}

/** Reportes R6: costo del flete por camión, en bolivianos (tarifa de la solicitud más el ajuste). */
export default async function PaginaCostos({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const filtros = leerFiltros(sp);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  // Decisión del plan: comercial y almacén no ven costos.
  if (!permisos.veCostos) notFound();

  const mesHasta = filtros.hasta.slice(0, 7);
  const meses = ultimosMeses(mesHasta, 12);
  const [datos, serie12] = await Promise.all([
    cargarCostos(filtros.desde, filtros.hasta),
    cargarCostos(`${meses[0]}-01`, periodoMes(mesHasta).hasta),
  ]);
  const camiones = datos.camiones;
  const r = resumirCostos(camiones);
  const porRuta = costosPor(camiones, 'ruta');
  const porTransportista = costosPor(camiones, 'transportista');
  const porCliente = costosPor(camiones, 'cliente');
  const tendencia = costosPorMes(serie12.camiones, meses);
  const sinCosto = camiones.filter((c) => c.costo_bs === null);
  // Tipo de cambio diario (solo referencia); la tabla la leen quienes ven costos.
  const { data: tcData } = await supabase.from('tipos_cambio').select('fecha, bs_por_usd').order('fecha', { ascending: false }).limit(10);
  const tiposCambio = (tcData ?? []) as { fecha: string; bs_por_usd: number }[];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const ultimoTc = tiposCambio[0] ?? null;
  const faltaHoy = ultimoTc !== null && ultimoTc.fecha !== hoy;
  const q = new URLSearchParams({ desde: filtros.desde, hasta: filtros.hasta });

  return (
    <>
      <NavReportes activa="costos" esComercial={permisos.soloClientesPropios} veCostos
        titulo="Costo del flete"
        descripcion={<>Misiones entregadas entre el {formatoFecha(filtros.desde)} y el {formatoFecha(filtros.hasta)}. Todo en bolivianos, como se pagan los fletes. Los $us son solo referencia, al tipo de cambio del día de cada viaje.</>}
        acciones={<>
          {!datos.error && <a className="boton secundario" href={`/reportes/costos/exportar?${q.toString()}`}>Excel</a>}
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      <section className="tarjeta">
        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Desde<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          <div className="acciones-filtro"><button className="boton">Aplicar</button></div>
        </FiltrosAutomaticos>

        {datos.error ? <p className="mensaje-error">{datos.falta ? datos.error : `No se pudo armar el reporte: ${datos.error}`}</p> : (
          <>
            <div className="cifras">
              <Cifra titulo="Costo total del flete" valor={formatoBs(r.total)} detalle={`${r.totalUsd !== null ? `${formatoUsd(r.totalUsd)} · ` : ''}${r.camiones} camiones · ${r.misiones} misiones`}
                definicion="Suma del costo de cada camión: la tarifa de su solicitud (por viaje, o por tonelada × peso de balanza) más el ajuste anotado en la misión." />
              <Cifra titulo="Costo por tonelada" valor={formatoBs(r.costoPorTn)} detalle={r.misionesCompletas ? `${r.costoPorTnUsd !== null ? `${formatoUsd(r.costoPorTnUsd, 2)} · ` : ''}${r.misionesCompletas} de ${r.misiones} misiones · ${formatoTn(r.toneladasCompletas)} TN` : 'sin misiones con todos sus camiones con costo'}
                definicion="Costo de las misiones que tienen costo en todos sus camiones ÷ sus toneladas de balanza en fábrica. Con transbordo se suman los dos tramos y las toneladas se cuentan una vez." />
              <Cifra titulo="Costo promedio por camión" valor={formatoBs(r.costoPorViaje)} detalle={`${r.costoPorViajeUsd !== null ? `${formatoUsd(r.costoPorViajeUsd)} · ` : ''}camiones con costo`} />
              <Cifra titulo="Camiones sin tarifa" valor={formatoPct(r.pctSinTarifa)} detalle={`${r.sinTarifa} de ${r.camiones}`} alerta={r.sinTarifa > 0}
                definicion="Camiones sin una solicitud confirmada con tarifa (o por tonelada sin peso de balanza). Su costo es solo el ajuste, si lo tiene." />
            </div>
            {r.misiones > 0 && r.misiones < MINIMO_REPRESENTATIVO && (
              <p className="clave-aviso">Pocos datos todavía ({r.misiones} misiones): el costo por tonelada puede cambiar mucho con cada viaje.</p>
            )}
            {r.camiones === 0 && <p>No hay misiones entregadas en este período.</p>}
          </>
        )}
      </section>

      {!serie12.error && (
        <section className="tarjeta rejilla-graficos">
          <GraficoLinea titulo="Costo por tonelada (12 meses)" formato={(v) => formatoBs(v)}
            datos={tendencia.map((m) => ({ etiqueta: nombreMes(m.mes, true), valor: m.costoPorTn, detalle: `${m.misionesCompletas} misiones con costo completo` }))} />
          <GraficoLinea titulo="Costo total del flete (12 meses)" formato={(v) => formatoBs(v)}
            datos={tendencia.map((m) => ({ etiqueta: nombreMes(m.mes, true), valor: m.camiones ? m.total : null, detalle: `${m.camiones} camiones` }))} />
          <GraficoLinea titulo="Camiones sin tarifa (12 meses)" porcentaje formato={(v) => formatoPct(v)}
            datos={tendencia.map((m) => ({ etiqueta: nombreMes(m.mes, true), valor: m.pctSinTarifa, detalle: `${m.sinTarifa} de ${m.camiones}` }))} />
        </section>
      )}

      {r.camiones > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Dónde se va el flete</h2>
          {porRuta.some((g) => g.costoPorTn !== null) && (
            <GraficoBarras titulo="Costo por tonelada según la ruta (Bs)" unidad="Bs/TN"
              datos={porRuta.filter((g) => g.costoPorTn !== null).slice(0, 8).map((g) => ({ etiqueta: g.nombre, valor: Math.round(g.costoPorTn!), detalle: `${g.viajes} misiones` }))} />
          )}
          <TablaGrupos titulo="Por ruta" primera="Ruta (origen → destino)" grupos={porRuta} viajes="Misiones" />
          <TablaGrupos titulo="Por transportista" primera="Transportista" grupos={porTransportista} viajes="Camiones" />
          <TablaGrupos titulo="Por cliente" primera="Cliente" grupos={porCliente} viajes="Misiones" />
          <p className="ayuda" style={{ marginBottom: 0 }}>
            Por transportista, el costo por tonelada se calcula con los camiones que tienen costo y peso (de balanza o, en el segundo tramo, el declarado en el transbordo).
          </p>
        </section>
      )}

      {sinCosto.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Camiones sin costo ({sinCosto.length})</h2>
          <p className="ayuda">No tienen tarifa ni ajuste. Abra la misión y anote el «Costo del viaje» de cada camión.</p>
          <ul className="lista-simple">
            {sinCosto.map((c) => (
              <li key={c.asignacion_id}>
                <Link href={`/misiones/${c.mision_id}`}>{c.mision_codigo}</Link> · {c.placa ?? 'sin placa'} · {c.transportista} · tramo {c.tramo}
                {c.tarifa_tipo && c.tarifa_tipo !== 'viaje' && c.tarifa !== null && c.toneladas === null ? ' · tarifa por peso sin peso de balanza' : ''}
              </li>
            ))}
          </ul>
        </section>
      )}

      {r.camiones > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Detalle por camión</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Misión</th><th>Entrega</th><th>Ruta</th><th>Transportista</th><th>Placa</th><th className="numero">TN</th><th>Tarifa</th><th className="numero">Tarifa (Bs)</th><th>Ajuste</th><th className="numero">Costo (Bs)</th><th className="numero">Referencia ($us)</th></tr></thead>
            <tbody>{camiones.map((c) => (
              <tr key={c.asignacion_id}>
                <td><Link href={`/misiones/${c.mision_id}`}>{c.mision_codigo}</Link>{c.ultimo_tramo > 1 && <span className="ayuda-campo" style={{ display: 'block' }}>tramo {c.tramo}</span>}</td>
                <td data-etiqueta="Entrega">{fechaHoraBolivia(c.entrega)}</td>
                <td data-etiqueta="Ruta">{c.origen} → {c.destino}</td>
                <td data-etiqueta="Transportista">{c.transportista}</td>
                <td data-etiqueta="Placa">{c.placa ?? '—'}</td>
                <td data-etiqueta="TN" className="numero">{formatoTn(c.toneladas)}</td>
                <td data-etiqueta="Tarifa" className={c.sin_tarifa ? 'docs-faltan' : undefined}>{textoTarifa(c)}</td>
                <td data-etiqueta="Tarifa (Bs)" className="numero">{formatoBs(c.costo_tarifa_bs, 2)}</td>
                <td data-etiqueta="Ajuste">{textoAjuste(c) ?? '—'}</td>
                <td data-etiqueta="Costo (Bs)" className="numero"><strong>{formatoBs(c.costo_bs, 2)}</strong></td>
                <td data-etiqueta="Referencia ($us)" className="numero">{formatoUsd(c.costo_usd, 2)}{c.tipo_cambio != null && c.costo_usd != null && <span className="ayuda-campo" style={{ display: 'block' }}>T/C {c.tipo_cambio.toLocaleString('es-BO')}</span>}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      {!datos.falta && (
        <section className="tarjeta no-imprimir">
          <h2 style={{ marginTop: 0 }}>Tipo de cambio del dólar (referencia)</h2>
          <p className="ayuda">
            Los fletes se acuerdan y se pagan en bolivianos. El dólar solo se muestra como referencia: cada camión usa el tipo de cambio
            del día de su viaje (o el último anterior que esté cargado). Cambiar el de hoy no cambia los viajes pasados.
          </p>
          {faltaHoy && <p className="clave-aviso">Falta el tipo de cambio de hoy: se usa el del {formatoFecha(ultimoTc?.fecha ?? hoy)}.</p>}
          {tiposCambio.length > 0 && (
            <div className="tabla-desplazable"><table className="tabla-tarjetas" style={{ maxWidth: 420 }}>
              <thead><tr><th>Fecha</th><th className="numero">Bs por dólar</th></tr></thead>
              <tbody>{tiposCambio.map((t) => (
                <tr key={t.fecha}>
                  <td data-etiqueta="Fecha">{formatoFecha(t.fecha)}</td>
                  <td data-etiqueta="Bs por dólar" className="numero">{Number(t.bs_por_usd).toLocaleString('es-BO', { maximumFractionDigits: 4 })}</td>
                </tr>
              ))}</tbody>
            </table></div>
          )}
          {permisos.esAdmin && (
            <FormularioAccion accion={fijarTipoCambio} boton="Guardar tipo de cambio" claseBoton="boton secundario">
              <div className="rejilla">
                <label>Fecha<input type="date" name="fecha" defaultValue={hoy} max={hoy} required /></label>
                <label>Bolivianos por dólar<input name="tipo_cambio" inputMode="decimal" defaultValue={ultimoTc ? Number(ultimoTc.bs_por_usd).toLocaleString('es-BO') : datos.tipoCambio.toLocaleString('es-BO')} required /></label>
              </div>
              <p className="ayuda">Anote el del día (por ejemplo, el referencial del Banco Central). Si ya hay uno en esa fecha, se corrige.</p>
            </FormularioAccion>
          )}
        </section>
      )}
    </>
  );
}
