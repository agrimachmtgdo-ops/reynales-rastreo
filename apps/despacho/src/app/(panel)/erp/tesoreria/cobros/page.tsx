import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { monto } from '@/lib/tesoreria';
import { ESTADOS_COBRO, hoyLaPaz, leerYoVentas, num } from '@/lib/erp';
import { conFiltros, volverSeguro } from '@/lib/carteras';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { FormularioCobro, TablaCheques, TablaCobros, TablaDifCambio, type Cheque, type Cobro, type Dif, type VentaAnticipo } from '../../cobros/Cobros';

export const dynamic = 'force-dynamic';

const AQUI = '/erp/tesoreria/cobros';
const FILTROS = ['registrado', 'en_cartera', 'confirmado'] as const;

/** Finanzas › Tesorería › Cobros: el único lugar donde se registra y se confirma un cobro o el anticipo de un cliente. */
export default async function PaginaTesoreriaCobros({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; nuevo?: string; cliente?: string; volver?: string; estado?: string }>;
}) {
  const { ok, error, nuevo, cliente, volver: pedido, estado } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cobros" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Cobros" /></>;
  const hoy = hoyLaPaz();

  if (nuevo === 'cobro' && yo.factura) {
    const [cuentasR, tercerosR, ventasR, carteraR] = await Promise.all([
      supabase.rpc('erp_cuentas_cobro'), supabase.rpc('erp_terceros', { p_buscar: null }), completasRpc(supabase, 'erp_ventas_lista', { p_estado: 'aprobada' }), supabase.rpc('erp_cartera'),
    ]);
    const deuda = ((carteraR.data ?? []) as { tercero_id: string; cliente: string; moneda: 'BOB' | 'USD'; pendiente: number }[]).filter((c) => c.tercero_id === cliente);
    const volver = volverSeguro(pedido, AQUI);
    const origen = volver.startsWith('/erp/cobros') ? (deuda[0] ? `Cuentas por cobrar · ${deuda[0].cliente}` : 'Cuentas por cobrar') : 'Cobros';
    return (
      <>
        <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <FormularioCobro volver={volver} origen={origen} cliente={cliente} hoy={hoy}
          saldo={deuda.filter((d) => num(d.pendiente) > 0).map((d) => monto(num(d.pendiente), d.moneda)).join(' · ') || undefined}
          terceros={(tercerosR.data ?? []) as unknown[]} ventas={(ventasR.data ?? []) as VentaAnticipo[]}
          cuentas={(cuentasR.data ?? []) as { id: string; nombre: string; moneda: 'BOB' | 'USD'; clase: string }[]} />
      </>
    );
  }

  const [cobrosR, chequesR, difR] = await Promise.all([
    completasRpc(supabase, 'erp_cobros_lista', { p_tercero: null }, { orden: ['fecha', 'numero'], primero: ['en_cartera', 'registrado'] }), supabase.rpc('erp_cheques_cartera'),
    supabase.rpc('erp_dif_cambio', { p_desde: `${hoy.slice(0, 8)}01`, p_hasta: hoy }),
  ]);
  const todos = (cobrosR.data ?? []) as Cobro[];
  const elegido = FILTROS.find((e) => e === estado);
  const cobros = todos.filter((c) => !elegido || c.estado === elegido);
  const volver = conFiltros(AQUI, { estado: elegido });
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Cobros" ayuda="Aquí se registra y se confirma cada cobro y cada anticipo de un cliente.">
        {yo.factura && <Link className="boton" href={`${AQUI}?nuevo=cobro`}>Registrar cobro</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Un cobro se aplica a las facturas más antiguas del cliente; un anticipo queda a favor y se descuenta en cada factura de su venta. Lo que debe cada cliente se consulta en <Link href="/erp/cobros">Cuentas por cobrar</Link>.</p>
        <p>La comisión del banco es gasto: la factura se da por cobrada en el monto completo.</p>
        <p>El cobro cuenta cuando lo confirma el Gerente General (si él lo registró, lo confirma la Jefa administrativa financiera). Un cheque queda en cartera hasta que se acredita; si lo rechazan, la deuda vuelve.</p>
        <p>Si el banco devuelve un cobro ya confirmado, se rechaza desde su ficha. Un mes cerrado no cambia: el dinero sale y la deuda vuelve con la fecha del rechazo.</p>
        <p>En dólares, la diferencia entre el tipo de cambio de la factura y el del cobro queda en bolivianos.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      <div className="erp-filtros">
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          <Link href={AQUI} aria-current={!elegido ? 'page' : undefined}>Todos {todos.length}</Link>
          {FILTROS.map((e) => (
            <Link key={e} href={conFiltros(AQUI, { estado: e })} aria-current={elegido === e ? 'page' : undefined}>{ESTADOS_COBRO[e]} {todos.filter((c) => c.estado === e).length}</Link>
          ))}
        </nav>
      </div>
      {!elegido && <TablaCheques cheques={(chequesR.data ?? []) as Cheque[]} volver={volver} />}
      <TablaCobros cobros={cobros.slice(0, 200)} volver={volver} anula={yo.factura} titulo={cobros.length > 200 ? `Últimos 200 cobros de ${cobros.length}` : 'Cobros'} />
      <TablaDifCambio difs={(difR.data ?? []) as Dif[]} />
    </>
  );
}
