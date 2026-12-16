import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, FORMAS_PAGO, leerYo, num } from '@/lib/erp';
import { FaltaMigracion, SinAcceso } from '../../Pestanas';
import Imprimir from '../../Imprimir';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

type Linea = { id: string; descripcion: string; cantidad: number; unidad: string | null; precio: number };

/** Orden de compra o compra, lista para imprimir. */
export default async function PaginaCompra({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Compra" />;
  if (!leerYo(yoCrudo).acceso) return <SinAcceso titulo="Compra" />;
  const [{ data }, empresa] = await Promise.all([supabase.rpc('erp_compra_detalle', { p_id: id }), empresaPublica()]);
  if (!data) notFound();
  const { compra: c, lineas } = data as { compra: Record<string, string | number | boolean | null>; lineas: Linea[] };
  const moneda = c.moneda as 'BOB' | 'USD';

  return (
    <div className="erp-documento" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
      <div className="erp-form-barra erp-no-imprimir">
        <Link href="/erp/compras" className="erp-volver" aria-label="Volver a Compras">←</Link>
        <Link href="/erp/compras">Compras</Link>
        <span aria-hidden="true">›</span>
        <strong>{c.con_oc ? 'OC' : 'C'}-{String(c.numero)}</strong>
        <span style={{ marginLeft: 'auto' }}><Imprimir /></span>
      </div>
      <section className="tarjeta erp-tarjeta">
        <p className="teso-antetitulo">{empresa.razon_social || empresa.nombre_corto}</p>
        <h1>{c.con_oc ? 'Orden de compra' : 'Compra'} N° {String(c.numero)}</h1>
        <p>Fecha {fechaCorta(String(c.fecha))} · Estado: {ESTADOS[String(c.estado)] ?? String(c.estado)}</p>
        <div className="rejilla">
          <p><strong>Proveedor</strong><br />{String(c.proveedor)}<br />NIT o CI {String(c.documento ?? '—')}
            {c.telefono ? <><br />{String(c.telefono)}</> : null}{c.direccion ? <><br />{String(c.direccion)}{c.ciudad ? `, ${String(c.ciudad)}` : ''}</> : null}</p>
          <p><strong>Condiciones</strong><br />{FORMAS_PAGO[String(c.forma_pago)] ?? String(c.forma_pago)}{c.plazo_dias ? ` a ${String(c.plazo_dias)} días` : ''}
            <br />{c.con_factura ? `Con factura${c.factura_numero ? ` N° ${String(c.factura_numero)}` : ''}` : 'Sin factura'}
            {c.area ? <><br />Área: {String(c.area)}</> : null}{c.solicitante ? <><br />Solicitante: {String(c.solicitante)}</> : null}</p>
        </div>
        <table className="erp-tabla">
          <thead><tr><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Precio unitario</th><th className="num">Importe</th></tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id}>
                <td>{l.descripcion}</td><td className="num">{num(l.cantidad).toLocaleString('es-BO')}</td><td>{l.unidad ?? ''}</td>
                <td className="num">{monto(num(l.precio), moneda)}</td><td className="num">{monto(Math.round(num(l.cantidad) * num(l.precio) * 100) / 100, moneda)}</td>
              </tr>
            ))}
            <tr><td colSpan={4}><strong>Total</strong></td><td className="num"><strong>{monto(num(c.total), moneda)}</strong></td></tr>
          </tbody>
        </table>
        {c.nota ? <p>Nota: {String(c.nota)}</p> : null}
        <div className="rejilla erp-firmas">
          <p>Registró<br /><strong>{String(c.registrado ?? '—')}</strong></p>
          <p>Aprobó<br /><strong>{String(c.aprobado ?? 'Pendiente')}</strong></p>
        </div>
      </section>
    </div>
  );
}
