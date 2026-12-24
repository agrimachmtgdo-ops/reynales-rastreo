import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { mesVecino, nombreMes, periodoMes } from '@/lib/tendencia';
import { bs, TEXTO_MEDIO, type MedioPago } from '@/lib/estiba';
import { mesValido, rangoSemana, totalesMovimientos } from '@/lib/estibaHistorial';
import { cargarMovimientosEstiba } from '@/lib/estibaServidor';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import { AGRUPAR_COSTOS, type AgruparCosto } from '@/lib/estibaLocal';
import Costo from './Costo';

export const dynamic = 'force-dynamic';

const dia = (f: string) => f.split('-').reverse().join('/');

/** P5 · Reportes → Costos → Pagos de estiba: lo que salió de caja a las cuadrillas en el mes, para contabilidad. */
export default async function PaginaPagosEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const mes = mesValido(sp.mes, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) notFound();
  const { desde, hasta } = periodoMes(mes, hoy);
  const { error, lista } = await cargarMovimientosEstiba(supabase, desde, hasta);
  const t = totalesMovimientos(lista);
  const siguiente = mesVecino(mes, 1);
  const costo = sp.vista === 'costo';
  const por = (AGRUPAR_COSTOS.find((a) => a.id === sp.por)?.id ?? 'documento') as AgruparCosto;
  const cola = costo ? `&vista=costo&por=${por}` : '';

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="estiba" esComercial={permisos.soloClientesPropios} veCostos
        titulo={costo ? 'Costo de estiba' : 'Pagos de estiba'}
        descripcion={costo ? <>Lo que costó la estiba en {nombreMes(mes)}, por fecha del trabajo: exportación, ventas nacionales y ventas locales.</> : <>Pagos de semana y anticipos entregados a las cuadrillas en {nombreMes(mes)}, por fecha de pago. Los anulados se muestran pero no suman.</>}
        acciones={<>
          {!error && !costo && <a className="boton secundario" href={`/reportes/estiba/exportar?mes=${mes}`}>Excel</a>}
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      <section className="tarjeta">
        <nav className="pestanas no-imprimir" aria-label="Pagos o costo">
          <Link href={`/reportes/estiba?mes=${mes}`} className={costo ? undefined : 'activa'} aria-current={costo ? undefined : 'page'}>Pagos</Link>
          <Link href={`/reportes/estiba?mes=${mes}&vista=costo`} className={costo ? 'activa' : undefined} aria-current={costo ? 'page' : undefined}>Costo del trabajo</Link>
        </nav>
        <nav className="selector-semana selector-mes no-imprimir" aria-label="Mes">
          <Link href={`/reportes/estiba?mes=${mesVecino(mes, -1)}${cola}`} aria-label="Mes anterior">‹</Link>
          <strong>{nombreMes(mes)}</strong>
          {siguiente <= hoy.slice(0, 7)
            ? <Link href={`/reportes/estiba?mes=${siguiente}${cola}`} aria-label="Mes siguiente">›</Link>
            : <span aria-hidden="true" className="inactivo">›</span>}
        </nav>
        {costo ? null : error ? <p className="mensaje-error">No se pudieron leer los pagos: {error}</p> : (
          <div className="cifras">
            <div className="cifra"><span className="cifra-titulo">Total entregado</span><span className="cifra-valor">{bs(t.total)}</span>
              <span className="cifra-detalle">{Object.entries(t.porMedio).map(([m, v]) => `${TEXTO_MEDIO[m as MedioPago] ?? 'Sin medio'} ${bs(v)}`).join(' · ') || 'Sin movimientos'}</span></div>
            <div className="cifra"><span className="cifra-titulo">Semanas pagadas</span><span className="cifra-valor">{bs(t.pagado)}</span>
              <span className="cifra-detalle">{t.semanas} {t.semanas === 1 ? 'pago' : 'pagos'}</span></div>
            <div className="cifra"><span className="cifra-titulo">Anticipos</span><span className="cifra-valor">{bs(t.anticipos)}</span>
              <span className="cifra-detalle">{t.cantidadAnticipos} {t.cantidadAnticipos === 1 ? 'anticipo' : 'anticipos'}</span></div>
            <div className={t.sinComprobante ? 'cifra cifra-alerta' : 'cifra'}><span className="cifra-titulo">Sin comprobante</span><span className="cifra-valor">{t.sinComprobante}</span>
              <span className="cifra-detalle">{t.sinComprobante ? 'Pagos con monto sin respaldo' : 'Todos con comprobante'}{t.anulados ? ` · ${t.anulados} ${t.anulados === 1 ? 'anulado' : 'anulados'}` : ''}</span></div>
          </div>
        )}
      </section>

      {costo ? <Costo mes={mes} hoy={hoy} por={por} /> : null}

      {!costo && !error && t.porCuadrilla.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Por cuadrilla</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Cuadrilla</th><th>Jefe</th><th className="numero">Semanas</th><th className="numero">Pagos de semana</th><th className="numero">Anticipos</th><th className="numero">Total</th></tr></thead>
            <tbody>{t.porCuadrilla.map((c) => (
              <tr key={c.cuadrilla_id}>
                <td><Link href={`/almacen/estiba/cuadrilla/${c.cuadrilla_id}?mes=${mes}`}>{c.nombre}</Link></td>
                <td data-etiqueta="Jefe">{c.jefe}</td>
                <td data-etiqueta="Semanas" className="numero">{c.semanas}</td>
                <td data-etiqueta="Pagos de semana" className="numero">{bs(c.pagos)}</td>
                <td data-etiqueta="Anticipos" className="numero">{bs(c.anticipos)}</td>
                <td data-etiqueta="Total" className="numero"><strong>{bs(c.total)}</strong></td>
              </tr>
            ))}</tbody>
            {t.porCuadrilla.length > 1 && <tfoot><tr><th colSpan={2}>Total</th><td className="numero">{t.semanas}</td><td className="numero">{bs(t.pagado)}</td><td className="numero">{bs(t.anticipos)}</td><td className="numero"><strong>{bs(t.total)}</strong></td></tr></tfoot>}
          </table></div>
        </section>
      )}

      {!costo && !error && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Detalle ({lista.length})</h2>
          {lista.length === 0 ? <p className="nota-estimado">Ningún pago ni anticipo de estiba en {nombreMes(mes)}.</p> : (
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pagos-estiba">
              <thead><tr><th>Fecha</th><th>Recibo</th><th>Cuadrilla</th><th>Concepto</th><th className="numero">Monto</th><th>Medio</th><th>Recibió</th><th>Comprobante</th></tr></thead>
              <tbody>{lista.map((m) => (
                <tr key={m.id} className={m.anulado ? 'movimiento-anulado' : undefined}>
                  <td data-etiqueta="Fecha">{dia(m.fecha)}</td>
                  <td data-etiqueta="Recibo">
                    <Link href={m.tipo === 'anticipo' ? `/almacen/estiba/anticipo/recibo?id=${m.id}` : `/almacen/estiba/recibo?semana=${m.semana}&cuadrilla=${m.cuadrilla_id}`}>{m.numero ?? 'Ver'}</Link>
                  </td>
                  <td data-etiqueta="Cuadrilla">{m.cuadrilla}<span className="detalle-celda">Jefe: {m.jefe}</span></td>
                  <td data-etiqueta="Concepto">{m.tipo === 'anticipo' ? 'Anticipo' : 'Pago de semana'} · {rangoSemana(m.semana)}
                    {m.supera_tope && !m.anulado && <span className="etiqueta etiqueta-tope">Sobre el tope</span>}
                    {m.anulado && <span className="detalle-celda">Anulado: {m.motivo_anulacion}</span>}</td>
                  <td data-etiqueta="Monto" className="numero"><strong>{bs(m.monto)}</strong></td>
                  <td data-etiqueta="Medio">{m.medio ? TEXTO_MEDIO[m.medio] : '—'}{m.referencia ? <span className="detalle-celda">N.º {m.referencia}</span> : null}</td>
                  <td data-etiqueta="Recibió">{m.recibio ?? '—'}{m.recibio_ci ? <span className="detalle-celda">C.I. {m.recibio_ci}</span> : null}</td>
                  <td data-etiqueta="Comprobante">{m.comprobante
                    ? <a href={`/almacen/estiba/comprobante/${m.id}`} target="_blank" rel="noreferrer">Ver</a>
                    : m.monto > 0 && !m.anulado ? <span className="texto-alerta">Falta</span> : '—'}</td>
                </tr>
              ))}</tbody>
            </table></div>
          )}
          <p className="ayuda-campo">Fechas del {dia(desde)} al {dia(hasta)}. La fecha es la del pago o la entrega del anticipo, no la de la semana trabajada.</p>
        </section>
      )}
    </>
  );
}
