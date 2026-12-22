import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { leerYoVentas, num } from '@/lib/erp';
import { avisos, filtrarCiclos, FILTROS_CICLO, pendientes, toneladas, type Ciclo } from '@/lib/ciclo';
import { conFiltros } from '@/lib/carteras';
import { Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import FiltrosCartera from '../../FiltrosCartera';
import { sumaPorMoneda } from '../../totales';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/ventas/ciclo';

/** Comercial y Ventas › Pedidos hasta el cobro (F3): cada pedido con lo despachado, aceptado, facturado y cobrado. */
export default async function PaginaCiclo({ searchParams }: { searchParams: Promise<{ q?: string; moneda?: string; estado?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yo } = await supabase.rpc('erp_yo_ventas');
  if (yo && !leerYoVentas(yo).ve) return <><AvisoLectura /><SinAcceso titulo="Pedidos hasta el cobro" /></>;
  const { data, error } = await supabase.rpc('erp_ciclo_lista');
  if (error) return error.code === 'PGRST202' ? <><AvisoLectura /><FaltaMigracion error={error} titulo="Pedidos hasta el cobro" /></>
    : <><AvisoLectura /><Encabezado titulo="Pedidos hasta el cobro" /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const todos = (data ?? []) as Ciclo[];
  const filas = filtrarCiclos(todos, q, monto);
  const suma = (f: (c: Ciclo) => number) => toneladas(filas.reduce((t, c) => t + f(c), 0));
  const dinero = (f: (c: Ciclo) => number) => sumaPorMoneda(filas.filter((c) => c.moneda && f(c) > 0) as (Ciclo & { moneda: 'BOB' | 'USD' })[], (c) => c.moneda, f) || '—';
  const volver = conFiltros(RUTA, q);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Pedidos hasta el cobro" ayuda="Lo pedido es un compromiso; la deuda del cliente nace con la factura. Aquí se ven por separado.">
        <Link className="boton secundario erp-boton-link" href="/erp/ventas">Ventas y facturación</Link>
      </Encabezado>
      <section className="erp-cifras" aria-label="Totales de los pedidos de la lista">
        <div className="erp-cifra"><span>Por despachar</span><strong>{suma((c) => pendientes(c).porDespachar)}</strong></div>
        <div className="erp-cifra"><span>En tránsito</span><strong>{suma((c) => pendientes(c).enTransito)}</strong></div>
        <div className="erp-cifra"><span>Despachado sin factura</span><strong>{suma((c) => pendientes(c).porFacturar)}</strong></div>
        <div className="erp-cifra"><span>Compromiso sin facturar</span><strong>{dinero((c) => pendientes(c).compromisoSinFacturar ?? 0)}</strong><small>No es deuda</small></div>
        <div className="erp-cifra"><span>Deuda facturada</span><strong>{dinero((c) => num(c.saldo))}</strong></div>
      </section>
      <FiltrosCartera accion={RUTA} valores={q} buscar="Pedido, cliente o producto" estados={FILTROS_CICLO} />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay pedidos con ese filtro.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ciclo">
            <thead><tr><th>Pedido</th><th>Cliente</th><th className="num">Pedido</th><th className="num">Despachado</th><th className="num">Sin factura</th><th className="num">Compromiso</th><th className="num">Facturado</th><th className="num">Deuda</th><th>Por resolver</th></tr></thead>
            <tbody>{filas.map((c) => {
              const a = avisos(c, monto);
              const m = c.moneda;
              return (
                <tr key={c.id}>
                  <td><Link href={conFiltros(`${RUTA}/${c.id}`, { volver })}><strong>{c.codigo}</strong></Link><span className="erp-secundario">Hasta el {fechaCorta(c.entrega_hasta)}{c.cerrado ? ' · cerrado' : ''}</span></td>
                  <td>{c.cliente}<span className="erp-secundario">{c.producto}</span></td>
                  <td className="num">{toneladas(num(c.pedido_kg))}</td><td className="num">{toneladas(num(c.despachado_kg))}{num(c.despachado_kg) > 0 ? <span className="erp-secundario">Aceptado {toneladas(num(c.aceptado_kg))}</span> : null}</td>
                  <td className="num">{num(c.por_facturar_kg) > 0 ? toneladas(num(c.por_facturar_kg)) : '—'}</td>
                  <td className="num">{m ? monto(num(c.compromiso), m) : '—'}</td>
                  <td className="num">{m ? monto(num(c.facturado), m) : '—'}{m && num(c.cobrado) > 0 ? <span className="erp-secundario">Cobrado {monto(num(c.cobrado), m)}</span> : null}</td>
                  <td className="num">{m ? <strong>{monto(num(c.saldo), m)}</strong> : '—'}</td>
                  <td>{a.length === 0 ? '—' : <Chip tono={a[0]!.grave ? 'error' : 'espera'}>{a[0]!.texto}</Chip>}{a.length > 1 ? <span className="erp-secundario">y {a.length - 1} más</span> : null}</td>
                </tr>
              );
            })}</tbody>
            <tfoot><tr><td colSpan={9}>{filas.length} de {todos.length} pedidos</td></tr></tfoot>
          </table></div>
        )}
      </section>
    </>
  );
}
