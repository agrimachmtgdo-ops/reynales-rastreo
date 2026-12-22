import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { monto } from '@/lib/tesoreria';
import { leerYoVentas, num } from '@/lib/erp';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import SelectTercero from '../../SelectTercero';
import { fijarCredito } from '../../acciones';

export const dynamic = 'force-dynamic';

type Credito = { tercero_id: string; moneda: 'BOB' | 'USD'; limite: number; plazo_dias: number };

/** Finanzas › Cuentas por cobrar › Crédito: el límite que revisa la salida del camión. Antes estaba en Control de despacho. */
export default async function PaginaCredito({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Crédito de clientes" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Crédito de clientes" /></>;
  const [creditoR, tercerosR] = await Promise.all([
    supabase.from('erp_credito').select('tercero_id, moneda, limite, plazo_dias'), supabase.rpc('erp_terceros', { p_buscar: null }),
  ]);
  const terceros = (tercerosR.data ?? []) as { id: string; nombre: string; documento: string | null; roles: string[] }[];
  const nombre = new Map(terceros.map((t) => [t.id, t.nombre]));
  const creditos = ((creditoR.data ?? []) as Credito[]).sort((a, b) => (nombre.get(a.tercero_id) ?? '').localeCompare(nombre.get(b.tercero_id) ?? ''));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Crédito de clientes" ayuda="Límite y plazo de cada cliente de venta nacional. Los fija el Gerente General." />
      <Resultado ok={ok} error={error} />
      <p className="mensaje-aviso" role="status">Hoy hay dos límites: este lo revisan la salida del camión y la venta local; la confirmación del pedido revisa el de <Link href="/cobranzas/gestion">Gestión de cobranza</Link>. Se unificarán en una etapa posterior.</p>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Límite que usa la salida del camión</h2></div>
        {creditos.length === 0 ? <p className="erp-vacio">Ningún cliente tiene límite. Sin límite, cualquier deuda pide autorización.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cliente</th><th className="num">Límite</th><th className="num">Plazo</th></tr></thead>
              <tbody>
                {creditos.map((c) => (
                  <tr key={c.tercero_id}>
                    <td><Link href={`/erp/cobros?cliente=${c.tercero_id}`}>{nombre.get(c.tercero_id) ?? 'Cliente'}</Link></td>
                    <td className="num">{monto(num(c.limite), c.moneda)}</td><td className="num">{c.plazo_dias} días</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {yo.gg && (
          <form action={fijarCredito} className="erp-formulario" style={{ padding: 20, borderTop: '1px solid var(--e-borde)' }}>
            <input type="hidden" name="volver" value="/erp/cobros/credito" />
            <h3 style={{ margin: 0, fontSize: 15 }}>Fijar o quitar un límite</h3>
            <div className="erp-rejilla tres">
              <div className="ancho"><SelectTercero terceros={terceros} etiqueta="Cliente" rol="cliente" /></div>
              <label className="erp-campo">Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
              <label className="erp-campo">Límite<input name="limite" inputMode="decimal" placeholder="Vacío quita el límite" /></label>
              <label className="erp-campo">Plazo, días<input name="plazo_dias" inputMode="numeric" defaultValue="30" /></label>
            </div>
            <div><button className="boton">Guardar límite</button></div>
          </form>
        )}
      </section>
    </>
  );
}
