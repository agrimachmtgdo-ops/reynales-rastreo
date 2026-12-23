import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { num } from '@/lib/erp';
import { bs, leerYoVl, PRESENTACIONES } from '@/lib/ventaLocal';
import { ComoFunciona, Encabezado, Resultado, SinAcceso } from '../../Pestanas';
import BotonEnviar from '../../Envio';
import { fijarPrecio, guardarPlanta } from '../acciones';
import '../ventaLocal.css';

export const dynamic = 'force-dynamic';

const RUTA = '/erp/ventas-locales/precios';

type Planta = { unidad_id: string; planta: string; prefijo: string; siguiente: number; proximo: string; caja_id: string | null; caja: string | null; activa: boolean };
type Precio = { producto_id: string; producto: string; presentacion: string; precio_saco: number | null; vigente_desde: string | null; proximo: number | null; proximo_desde: string | null };

/** Venta local › Precios y plantas (VL2): lista en Bs por saco de cada planta, sin IVA; numeración y caja de ventas por planta. */
export default async function PaginaPreciosVentaLocal({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; planta?: string }> }) {
  const { ok, error, planta: elegida } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('vl_yo');
  if (eYo) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Precios de venta local</h1>
        <div className="mensaje-error">{mensajeLectura('las ventas locales', eYo)}</div>
      </section>
      </>
    );
  }
  const yo = leerYoVl(yoCrudo);
  if (!yo.ve && !yo.vende) return <><AvisoLectura /><SinAcceso titulo="Precios de venta local" /></>;
  const { data: pData } = await supabase.rpc('vl_plantas_lista');
  const plantas = (pData ?? []) as Planta[];
  const planta = plantas.find((p) => p.unidad_id === elegida) ?? plantas[0];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const [preciosR, cajasR] = await Promise.all([
    planta ? supabase.rpc('vl_precios_lista', { p_unidad: planta.unidad_id, p_fecha: null }) : Promise.resolve({ data: [] }),
    yo.configura
      ? supabase.from('cuentas_bancarias').select('id, banco').eq('clase', 'caja').eq('moneda', 'BOB').eq('activa', true).is('fondo_fijo', null).order('banco')
      : Promise.resolve({ data: [] }),
  ]);
  const precios = (preciosR.data ?? []) as Precio[];
  const cajas = (cajasR.data ?? []) as { id: string; banco: string }[];
  const sinPrecio = precios.filter((p) => p.precio_saco === null).length;
  const volver = planta ? `${RUTA}?planta=${planta.unidad_id}` : RUTA;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Precios y plantas" ayuda="Precio de lista en Bs por saco (el descarte de soya, por kilo), sin IVA, de cada planta. El vendedor descuenta hasta el porcentaje permitido; más, lo aprueba gerencia.">
        <Link className="boton secundario" href="/erp/ventas-locales">Ventas locales</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Cada planta tiene su propia lista. Un precio nuevo rige desde hoy o desde una fecha futura; el anterior se cierra el día antes. Las notas ya registradas conservan su precio.</p>
        <p>Los precios los fija gerencia o el administrador. La numeración y la caja de ventas de cada planta las configura el Gerente General, el Jefe administrativo financiero o el administrador.</p>
        <p>Descuento que decide el vendedor sin aprobación: hasta {yo.descuento_max.toLocaleString('es-BO')} %.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {plantas.length > 1 && (
        <div className="erp-filtros">
          <div className="segmento-estado">
            {plantas.map((p) => (
              <Link key={p.unidad_id} href={`${RUTA}?planta=${p.unidad_id}`} aria-current={planta?.unidad_id === p.unidad_id ? 'page' : undefined}>{p.planta}{p.activa ? '' : ' (no vende)'}</Link>
            ))}
          </div>
        </div>
      )}

      {!planta ? <section className="erp-tarjeta"><p className="erp-vacio">No hay plantas configuradas.</p></section> : (
        <>
          <section className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza">
              <h2>Lista de {planta.planta}</h2>
              <span className="ayuda">{sinPrecio > 0 ? `${sinPrecio} ${sinPrecio === 1 ? 'producto' : 'productos'} sin precio: no se pueden vender` : 'Todos los productos tienen precio'}</span>
            </div>
            {precios.length === 0 ? <p className="erp-vacio">No hay productos activos que se vendan por saco, big bag o a granel.</p> : (
              <div className="erp-tabla-envoltura">
                <table className="erp-tabla">
                  <thead><tr><th>Producto</th><th>Presentación</th><th className="num">Precio</th><th>Desde</th><th>Próximo cambio</th></tr></thead>
                  <tbody>
                    {precios.map((p) => (
                      <tr key={p.producto_id}>
                        <td><strong>{p.producto}</strong></td>
                        <td>{PRESENTACIONES[p.presentacion] ?? p.presentacion}</td>
                        <td className="num">{p.precio_saco === null ? <span className="ayuda">Sin precio</span> : <><strong>{bs(num(p.precio_saco))}</strong>{p.presentacion === 'granel' ? ' por kg' : ' por saco'}</>}</td>
                        <td>{p.vigente_desde ? fechaCorta(p.vigente_desde) : '—'}</td>
                        <td>{p.proximo !== null && p.proximo_desde ? `${bs(num(p.proximo))} desde ${fechaCorta(p.proximo_desde)}` : '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {yo.fija_precios && precios.length > 0 && (
            <section className="erp-tarjeta">
              <div className="erp-tarjeta-cabeza"><h2>Fijar precio en {planta.planta}</h2></div>
              <form action={fijarPrecio} className="erp-rejilla">
                <input type="hidden" name="unidad" value={planta.unidad_id} />
                <input type="hidden" name="volver" value={volver} />
                <label className="erp-campo">Producto
                  <select name="producto" required defaultValue="">
                    <option value="">Elija…</option>
                    {precios.map((p) => <option key={p.producto_id} value={p.producto_id}>{p.producto} · {PRESENTACIONES[p.presentacion] ?? p.presentacion}</option>)}
                  </select>
                </label>
                <label className="erp-campo">Precio por saco (o por kg a granel), Bs sin IVA<input name="precio" required inputMode="decimal" placeholder="210,00" /></label>
                <label className="erp-campo">Rige desde<input type="date" name="desde" required defaultValue={hoy} min={hoy} /></label>
                <div className="erp-campo"><span>&nbsp;</span><BotonEnviar texto="Guardar precio" /></div>
              </form>
            </section>
          )}

          {yo.configura && (
            <section className="erp-tarjeta">
              <div className="erp-tarjeta-cabeza">
                <h2>Numeración y caja de {planta.planta}</h2>
                <span className="ayuda">Próxima nota: <strong>{planta.proximo}</strong></span>
              </div>
              <form action={guardarPlanta} className="erp-rejilla">
                <input type="hidden" name="unidad" value={planta.unidad_id} />
                <input type="hidden" name="volver" value={volver} />
                <label className="erp-campo">Prefijo<input name="prefijo" defaultValue={planta.prefijo} maxLength={5} pattern="[A-Za-z]{2,5}" required /></label>
                <label className="erp-campo">Siguiente número<input name="siguiente" inputMode="numeric" defaultValue={planta.siguiente} required /></label>
                <label className="erp-campo">Caja de ventas (Bs)
                  <select name="caja" defaultValue={planta.caja_id ?? ''}>
                    <option value="">Sin caja (no se cobra en efectivo)</option>
                    {cajas.map((c) => <option key={c.id} value={c.id}>{c.banco}</option>)}
                  </select>
                </label>
                <label className="erp-campo">Vende
                  <select name="activa" defaultValue={planta.activa ? 'si' : 'no'}><option value="si">Sí, habilitada</option><option value="no">No</option></select>
                </label>
                <div className="erp-campo"><span>&nbsp;</span><BotonEnviar texto="Guardar planta" /></div>
              </form>
              <p className="ayuda">Si la planta ya usa un talonario, ponga como siguiente el número que sigue al último entregado. La caja de ventas es una caja en Bs de Tesorería (no la caja chica); créela en «Cuentas y movimientos». {cajas.length === 0 ? 'Todavía no hay ninguna.' : ''}</p>
            </section>
          )}
        </>
      )}
    </>
  );
}
