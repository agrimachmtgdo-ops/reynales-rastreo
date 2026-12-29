import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { montoUsd } from '@/lib/precios';
import { crearClienteServidor } from '@/lib/supabase/server';
import PestanasPrecios from '../PestanasPrecios';
import { leerCotizado } from './datos';

export const dynamic = 'force-dynamic';

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const nombreMes = (m: string) => `${MESES[Number(m.slice(5, 7)) - 1]} ${m.slice(0, 4)}`;
const pct = (n: number | null) => (n == null ? '—' : `${n < 0 ? '−' : n > 0 ? '+' : ''}${Math.abs(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`);
const t = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 0 });

/** Módulo Precios · cotizado frente a lista: descuentos, ventas bajo el piso y quién los dio, por mes. */
export default async function PaginaCotizado({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const d = await leerCotizado(sp.mes);
  if (!d) return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><p>Este reporte lo ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  if ('error' in d) return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><div className="mensaje-error">No se pudo leer todo lo cotizado y no se muestra un resumen incompleto: {d.error}</div></section></>;

  // Conteo de la pestaña «Por aprobar» (solo quien fija precios ve propuestas ajenas).
  const supabase = await crearClienteServidor();
  const { count } = d.soloPropias ? { count: 0 } : await supabase.from('precios_propuestas').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente');
  const g = d.total;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-precios">
      <div className="cabecera-pagina">
        <div>
          <h1>Precios</h1>
          <p className="ayuda">Cuánto se cotizó frente a la lista: descuentos, ventas bajo el piso y quién los dio.</p>
        </div>
        <div className="botones">
          <FiltrosAutomaticos className="filtro-mes-precios">
            <label><span className="solo-lector">Mes</span><input type="month" name="mes" defaultValue={d.mes} data-auto /></label>
          </FiltrosAutomaticos>
          <a className="boton secundario" href={`/precios/cotizado/exportar?mes=${d.mes}`}>Excel</a>
        </div>
      </div>
      <PestanasPrecios activa="cotizado" porAprobar={count ?? 0} edita={!d.soloPropias} />

      <div className="cifras-pedidos cifras-precios" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Cotizaciones emitidas en {nombreMes(d.mes)}</span>
          <strong>{g ? `${g.cotizaciones} · ${t(g.toneladas)} t` : '0'}</strong>
          <span className="cifra-detalle">USD {t(d.usd)} cotizados{d.enBolivianos > 0 && ` · ${d.enBolivianos} en Bs aparte`}</span>
        </div>
        <div className="cifra-pedido">
          <span className="cifra-titulo">Descuento promedio sobre lista</span>
          <strong>{pct(g?.descuentoPct ?? null)}</strong>
          <span className="cifra-detalle">USD {t(g?.usdBajoLista ?? 0)} dejados en la mesa</span>
        </div>
        <div className={`cifra-pedido${g && g.bajoPiso > 0 ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Bajo el piso</span>
          <strong>{g ? `${g.bajoPiso} de ${g.cotizaciones}` : '—'}</strong>
          <span className="cifra-detalle">{g && g.bajoPiso > 0 ? 'Cada una pasó por gerencia' : 'Ninguna bajo el piso'}</span>
        </div>
        <div className={`cifra-pedido${g && g.sinLista > 0 ? ' cifra-alerta' : ''}`}>
          <span className="cifra-titulo">Sin precio de lista al cotizar</span>
          <strong>{g?.sinLista ?? 0}</strong>
          <span className="cifra-detalle">{g && g.sinLista > 0 ? 'No se pudo comparar' : 'Todas tenían lista'}</span>
        </div>
      </div>

      {!g ? (
        <section className="tarjeta"><p className="vacio-pedidos">No hay cotizaciones emitidas en {nombreMes(d.mes)}{d.soloPropias ? ' a su nombre' : ''}.</p></section>
      ) : (
        <>
          <section className="tarjeta tarjeta-cotizado">
            <h2>Por producto e Incoterm</h2>
            <div className="tabla-desplazable">
              <table className="tabla-cotizado">
                <thead><tr><th>Producto · Incoterm</th><th>Cotizaciones</th><th>Toneladas</th><th>Lista USD/t</th><th>Neto prom. USD/t</th><th>Descuento</th><th>Bajo piso</th></tr></thead>
                <tbody>
                  {d.porProducto.map((x) => (
                    <tr key={x.clave} className={x.bajoPiso > 0 ? 'fila-bajo-piso' : undefined}>
                      <th scope="row">{x.nombre}</th>
                      <td>{x.cotizaciones}</td>
                      <td>{t(x.toneladas)}</td>
                      <td className={x.lista == null ? 'texto-alerta' : undefined}>{x.lista == null ? 'Sin lista' : montoUsd(Math.round(x.lista))}</td>
                      <td>{x.neto == null ? '—' : montoUsd(Math.round(x.neto))}</td>
                      <td>{pct(x.descuentoPct)}</td>
                      <td>{x.lista == null && x.bajoPiso === 0 ? '—' : x.bajoPiso > 0 ? <strong>{x.bajoPiso}</strong> : 0}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
          <section className="tarjeta tarjeta-cotizado">
            <h2>{d.soloPropias ? 'Sus descuentos' : 'Descuentos por comercial'}</h2>
            <div className="tabla-desplazable">
              <table className="tabla-cotizado">
                <thead><tr><th>Comercial</th><th>Cotizaciones</th><th>Descuento prom.</th><th>USD bajo la lista</th><th>Bajo piso</th><th>Aprobadas</th></tr></thead>
                <tbody>
                  {d.porComercial.map((x) => (
                    <tr key={x.clave}>
                      <th scope="row">{x.nombre}</th>
                      <td>{x.cotizaciones}</td>
                      <td>{pct(x.descuentoPct)}</td>
                      <td>{t(x.usdBajoLista)}</td>
                      <td>{x.bajoPiso > 0 ? <strong>{x.bajoPiso}</strong> : 0}</td>
                      <td>{x.aprobadas} de {x.cotizaciones}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p className="ayuda pie-precios">
              Cuenta las cotizaciones emitidas en el mes (sin borradores ni versiones reemplazadas) con el precio de lista vigente el día de emisión.
              El neto es la base menos los descuentos; las cotizaciones en bolivianos no se comparan.{d.soloPropias ? ' Usted ve solo sus propias cifras.' : ' El comercial ve solo sus propias cifras.'}
            </p>
          </section>
        </>
      )}
    </div>
    </>
  );
}
