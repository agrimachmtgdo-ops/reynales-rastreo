import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarViajes } from '@/lib/costosServidor';
import { formatoBs, formatoUsd, textoAjuste, textoTarifa } from '@/lib/costos';
import { ESTADOS_VIAJE, porTonelada, textoEstado, totalViajes, totalesPorTransportista, type TotalViajes, type ViajeCosto } from '@/lib/viajes';
import { formatoTn } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { fechaHoraBolivia } from '@/lib/programa';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { leerFiltrosViajes, parametrosViajes } from './filtros';

export const dynamic = 'force-dynamic';

function Cifra({ titulo, valor, detalle, alerta }: { titulo: string; valor: string; detalle?: string; alerta?: boolean }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

/** Celdas de totales (las mismas en la tabla por transportista y al pie de cada grupo). */
function CeldasTotal({ t }: { t: TotalViajes }) {
  return (
    <>
      <td data-etiqueta="Viajes" className="numero">{t.viajes}{t.conCosto < t.viajes && <span className="ayuda-campo" style={{ display: 'block' }}>{t.viajes - t.conCosto} sin costo</span>}</td>
      <td data-etiqueta="Toneladas" className="numero">{formatoTn(t.toneladas)}</td>
      <td data-etiqueta="Total Bs" className="numero">{formatoBs(t.costoBs, 2)}</td>
      <td data-etiqueta="Total $us" className="numero">{formatoUsd(t.costoUsd, 2)}</td>
      <td data-etiqueta="Por viaje Bs" className="numero">{formatoBs(t.porViajeBs, 2)}</td>
      <td data-etiqueta="Por viaje $us" className="numero">{formatoUsd(t.porViajeUsd, 2)}</td>
      <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(t.porTnBs, 2)}</td>
      <td data-etiqueta="Por TN $us" className="numero">{formatoUsd(t.porTnUsd, 2)}</td>
    </>
  );
}

function FilaViaje({ v }: { v: ViajeCosto }) {
  const sinCosto = v.costo_bs === null;
  return (
    <tr className={sinCosto ? 'fila-sin-costo' : undefined}>
      <td data-etiqueta="Carga">{fechaHoraBolivia(v.salida)}</td>
      <td data-etiqueta="Misión"><Link href={`/misiones/${v.mision_id}`}>{v.mision_codigo}</Link>{v.ultimo_tramo > 1 && <span className="ayuda-campo" style={{ display: 'block' }}>tramo {v.tramo}</span>}</td>
      <td data-etiqueta="Cliente">{v.cliente}</td>
      <td data-etiqueta="Ruta">{v.origen} → {v.destino}</td>
      <td data-etiqueta="Placa">{v.placa ?? '—'}</td>
      <td data-etiqueta="Chofer">{v.chofer ?? '—'}</td>
      <td data-etiqueta="Estado">{textoEstado(v.etapa)}</td>
      <td data-etiqueta="TN" className="numero">{formatoTn(v.toneladas)}</td>
      <td data-etiqueta="Tarifa" className={sinCosto ? 'docs-faltan' : undefined}>
        {v.tarifa === null ? (sinCosto ? 'Sin costo' : 'Sin tarifa') : textoTarifa(v)}
        {v.origen_tarifa === 'directo' && <span className="ayuda-campo" style={{ display: 'block' }}>anotada en el camión</span>}
      </td>
      <td data-etiqueta="Ajuste">{textoAjuste(v) ?? '—'}</td>
      <td data-etiqueta="Costo Bs" className="numero"><strong>{formatoBs(v.costo_bs, 2)}</strong></td>
      <td data-etiqueta="Costo $us" className="numero">{formatoUsd(v.costo_usd, 2)}</td>
      <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(porTonelada(v.costo_bs, v.toneladas), 2)}</td>
      <td data-etiqueta="Por TN $us" className="numero">{formatoUsd(porTonelada(v.costo_usd, v.toneladas), 2)}</td>
    </tr>
  );
}

/** Reportes R7a: todos los viajes de un día o un rango, con lo que cuesta cada uno (Bs y $us). */
export default async function PaginaViajes({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const f = leerFiltrosViajes(await searchParams);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportistas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
  ]);
  if (!permisos.veCostos) notFound();
  const datos = await cargarViajes(f.desde, f.hasta, f.transportista, f.estado);
  const total = totalViajes(datos.viajes);
  const porTransportista = totalesPorTransportista(datos.viajes);
  const nombreT = f.transportista ? (transportistas ?? []).find((x) => x.id === f.transportista)?.razon_social : undefined;
  const periodo = f.desde === f.hasta ? `el ${formatoFecha(f.desde)}` : `del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)}`;
  const q = parametrosViajes(f);

  return (
    <>
      <NavReportes activa="viajes" esComercial={permisos.soloClientesPropios} veCostos />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Viajes y costos</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Camiones que salieron {periodo}{nombreT ? `, de ${nombreT}` : ''} (de fábrica o del transbordo, hora de Bolivia)
              {f.estado === 'entregados' ? ', solo entregados' : f.estado === 'en_camino' ? ', solo en camino' : ', entregados y en camino'}.
              Dólares a {datos.tipoCambio.toLocaleString('es-BO')} Bs.
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            {!datos.error && <a className="boton secundario" href={`/reportes/viajes/exportar?${q}`}>Descargar Excel</a>}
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
          <label>Estado
            <select name="estado" defaultValue={f.estado}>
              {ESTADOS_VIAJE.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
            </select>
          </label>
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {(f.transportista || f.estado !== 'todos') && <Link href={`/reportes/viajes?desde=${f.desde}&hasta=${f.hasta}`} className="enlace-cancelar">Quitar filtros</Link>}
          </div>
        </FiltrosAutomaticos>

        {datos.error ? <p className="mensaje-error">{datos.falta ? datos.error : `No se pudo armar el detalle: ${datos.error}`}</p> : total.viajes === 0 ? (
          <p>No salieron camiones {periodo}{nombreT ? ` de ${nombreT}` : ''}. Elija otra fecha o un rango.</p>
        ) : (
          <div className="cifras">
            <Cifra titulo="Viajes" valor={String(total.viajes)} detalle={`${total.conCosto} con costo`} alerta={total.conCosto < total.viajes} />
            <Cifra titulo="Toneladas" valor={formatoTn(total.toneladas)} detalle="balanza o declaradas" />
            <Cifra titulo="Costo total" valor={formatoBs(total.costoBs)} detalle={formatoUsd(total.costoUsd)} />
            <Cifra titulo="Costo por viaje" valor={formatoBs(total.porViajeBs)} detalle={formatoUsd(total.porViajeUsd)} />
            <Cifra titulo="Costo por tonelada" valor={formatoBs(total.porTnBs, 2)} detalle={formatoUsd(total.porTnUsd, 2)} />
          </div>
        )}
      </section>

      {total.viajes > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Por transportista</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-totales">
            <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Toneladas</th><th className="numero">Total Bs</th><th className="numero">Total $us</th>
              <th className="numero">Por viaje Bs</th><th className="numero">Por viaje $us</th><th className="numero">Por TN Bs</th><th className="numero">Por TN $us</th></tr></thead>
            <tbody>{porTransportista.map((t) => (
              <tr key={t.id}><td><a href={`#t-${t.id}`}>{t.nombre}</a></td><CeldasTotal t={t} /></tr>
            ))}</tbody>
            {porTransportista.length > 1 && <tfoot><tr className="fila-total"><td>Total</td><CeldasTotal t={total} /></tr></tfoot>}
          </table></div>
          <p className="ayuda" style={{ marginBottom: 0 }}>
            Los promedios usan solo los viajes con costo; el costo por tonelada, los que además tienen peso. Un viaje sin costo se completa en la misión, en «Costo del viaje».
          </p>
        </section>
      )}

      {porTransportista.map((t) => {
        const lista = datos.viajes.filter((v) => v.transportista_id === t.id);
        return (
          <section key={t.id} id={`t-${t.id}`} className="tarjeta grupo-viajes">
            <h2 style={{ marginTop: 0 }}>{t.nombre} · {t.viajes} viaje{t.viajes === 1 ? '' : 's'}</h2>
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-viajes">
              <thead><tr><th>Carga</th><th>Misión</th><th>Cliente</th><th>Ruta</th><th>Placa</th><th>Chofer</th><th>Estado</th><th className="numero">TN</th>
                <th>Tarifa</th><th>Ajuste</th><th className="numero">Costo Bs</th><th className="numero">Costo $us</th><th className="numero">Por TN Bs</th><th className="numero">Por TN $us</th></tr></thead>
              <tbody>{lista.map((v) => <FilaViaje key={v.asignacion_id} v={v} />)}</tbody>
              <tfoot><tr className="fila-total">
                <td colSpan={7}>Subtotal {t.nombre}</td>
                <td data-etiqueta="TN" className="numero">{formatoTn(t.toneladas)}</td>
                <td colSpan={2}>{t.conCosto < t.viajes ? `${t.viajes - t.conCosto} sin costo` : ''}</td>
                <td data-etiqueta="Costo Bs" className="numero"><strong>{formatoBs(t.costoBs, 2)}</strong></td>
                <td data-etiqueta="Costo $us" className="numero">{formatoUsd(t.costoUsd, 2)}</td>
                <td data-etiqueta="Por TN Bs" className="numero">{formatoBs(t.porTnBs, 2)}</td>
                <td data-etiqueta="Por TN $us" className="numero">{formatoUsd(t.porTnUsd, 2)}</td>
              </tr></tfoot>
            </table></div>
          </section>
        );
      })}
    </>
  );
}
