import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { leerEstado } from '@/lib/tipoCambio';
import { leerCuotas } from '@/lib/cobranzasServidor';
import FormularioAbono, { type ClienteOpcion, type CuentaOpcion } from './FormularioAbono';

export const dynamic = 'force-dynamic';

/** Cobranzas · Registrar abono (comprobante, datos del depósito y aplicación a cuotas). */
export default async function PaginaRegistrarAbono({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Registrar abono</h1><p>Los abonos los registran administración, gerencia, tesorería y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [{ data: cli }, { data: ctas, error }, { data: cq }, { data: tcData }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4').eq('activa', true).eq('clase', 'banco').order('banco'),
    supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: null }),
    supabase.rpc('estado_tipo_cambio'),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Registrar abono</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const clientes: ClienteOpcion[] = ((cli ?? []) as { id: string; razon_social: string }[]).map((c) => ({ id: c.id, nombre: c.razon_social }));
  const cliente = sp.cliente && clientes.some((c) => c.id === sp.cliente) ? sp.cliente : null;
  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cobranzas">
      <div className="cabecera-pagina cob-cabecera">
        <div>
          <p className="migas">Cobranzas · Abonos</p>
          <h1>Registrar abono</h1>
          <p className="ayuda">Anote el depósito del cliente con su comprobante y aplíquelo a las cuotas que paga.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href={cliente ? `/cobranzas?cliente=${cliente}` : '/cobranzas'}>Volver a Cobranzas</Link></div>
      </div>
      <FormularioAbono clientes={clientes} cuentas={(ctas ?? []) as CuentaOpcion[]} cuotas={leerCuotas(cq)} clienteInicial={cliente}
        puedeConfirmar={permisos.gestionaCobranzas} hoy={hoyLaPaz()} tcHoy={leerEstado(tcData)?.valor_hoy ?? null} />
    </div>
    </>
  );
}
