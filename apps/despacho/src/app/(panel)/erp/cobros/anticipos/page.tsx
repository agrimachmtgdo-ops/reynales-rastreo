import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_COBRO, leerYoVentas, num } from '@/lib/erp';
import { conFiltros } from '@/lib/carteras';
import { Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip, tonoEstado } from '../../Controles';
import { sumaPorMoneda } from '../../totales';
import type { Cobro } from '../Cobros';

export const dynamic = 'force-dynamic';

/** Finanzas › Cuentas por cobrar › Anticipos: dinero recibido de clientes que todavía no se aplicó a una factura. */
export default async function PaginaAnticipos() {
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Anticipos de clientes" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Anticipos de clientes" /></>;
  const { data } = await completasRpc(supabase, 'erp_cobros_lista', { p_tercero: null }, { orden: ['fecha', 'numero'], primero: ['en_cartera', 'registrado'] });
  const filas = ((data ?? []) as Cobro[]).filter((c) => num(c.disponible) > 0 || (c.tipo === 'anticipo' && ['registrado', 'en_cartera'].includes(c.estado)));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Anticipos de clientes" ayuda="Recibido y sin aplicar. No está descontado del saldo por cobrar.">
        {yo.factura && <Link className="boton erp-boton-link" href={conFiltros('/erp/tesoreria/cobros', { nuevo: 'cobro', volver: '/erp/cobros/anticipos' })}>Registrar anticipo</Link>}
      </Encabezado>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay anticipos sin aplicar.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cobro</th><th>Cliente</th><th>Fecha</th><th className="num">Recibido</th><th className="num">Aplicado</th><th className="num">Sin aplicar</th><th>Estado</th></tr></thead>
              <tbody>
                {filas.map((c) => (
                  <tr key={c.id}>
                    <td><strong>C-{c.numero}</strong><span className="erp-secundario">{c.tipo === 'anticipo' ? `Anticipo${c.venta_numero ? ` de la venta V-${c.venta_numero}` : ''}` : 'Cobro con sobrante'}</span></td>
                    <td><Link href={`/erp/cobros?cliente=${c.tercero_id}`}>{c.cliente}</Link></td><td>{fechaCorta(c.fecha)}</td>
                    <td className="num">{monto(num(c.importe), c.moneda)}</td><td className="num">{monto(num(c.aplicado), c.moneda)}</td><td className="num"><strong>{monto(num(c.disponible), c.moneda)}</strong></td>
                    <td><Chip tono={tonoEstado(c.estado)}>{ESTADOS_COBRO[c.estado] ?? c.estado}</Chip></td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr><td colSpan={5}>{filas.length} {filas.length === 1 ? 'anticipo' : 'anticipos'}</td><td className="num">{sumaPorMoneda(filas, (c) => c.moneda, (c) => num(c.disponible))}</td><td></td></tr></tfoot>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
