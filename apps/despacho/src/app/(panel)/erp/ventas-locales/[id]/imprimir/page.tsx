import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { empresaCompleta } from '@/lib/empresa';
import { montoEnLetras } from '@/lib/estiba';
import { num } from '@/lib/erp';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { bs, MEDIOS_COBRO, MODALIDADES, PRESENTACIONES, textoPago } from '@/lib/ventaLocal';
import '../../ventaLocal.css';

export const dynamic = 'force-dynamic';

type Linea = { id: string; producto: string; presentacion: string; sacos: number; precio_lista: number; precio: number; descuento_pct: number; importe: number };
type Nota = {
  id: string; codigo: string; planta: string; fecha: string; registrado_en: string; cliente: string; documento: string | null; tipo_documento: string | null;
  telefono: string | null; modalidad: string; destino: string | null; fecha_entrega: string | null; flete_bs: number | null; placa: string | null;
  conductor: string | null; forma_pago: string; plazo_dias: number; factura_numero: string | null; nota: string | null; total: number; estado: string;
  vendedor: string | null; lineas: Linea[]; cargas: { lote: string; sacos: number; devuelta: boolean }[];
  cobro: { medio: string; cuenta: string | null; referencia: string | null; fecha: string } | null; vence: string | null;
};

const COPIAS = ['Original: cliente', 'Copia: contabilidad'] as const;

/** Nota de venta impresa (diseño Subframe «04 Nota de venta impresa»): hoja carta, original para el cliente y copia para contabilidad. */
export default async function PaginaNotaImpresa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data }, empresa] = await Promise.all([supabase.rpc('vl_nota_detalle', { p_id: id }), empresaCompleta(supabase)]);
  const n = data as Nota | null;
  if (!n) notFound();
  const hora = new Date(n.registrado_en).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit' });
  const anulada = ['anulada', 'rechazada'].includes(n.estado);
  const lotes = n.cargas.filter((c) => !c.devuelta).map((c) => c.lote);
  const pago = n.forma_pago === 'credito'
    ? `${textoPago(n.forma_pago, n.plazo_dias)}${n.vence ? ` · vence ${fechaCorta(n.vence)}` : ''}`
    : n.cobro ? `Pagado · ${(MEDIOS_COBRO[n.cobro.medio] ?? n.cobro.medio).toLowerCase()} · recibió la contadora` : 'Contado · por cobrar en caja';

  return (
    <section className="pagina-documento carta vl-impresa">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/erp/ventas-locales?id=${n.id}`}>‹ Volver a la nota</Link>
        <div className="acciones-empaque"><BotonImprimir principal texto="Imprimir o guardar PDF" /></div>
      </div>
      {anulada && <p className="clave-aviso no-imprimir">Esta nota está {n.estado === 'anulada' ? 'anulada' : 'rechazada'}: no la entregue.</p>}
      {COPIAS.map((copia, i) => (
        <article key={copia} className={`vl-hoja${i > 0 ? ' salto-pagina' : ''}`}>
          <header className="vl-cabeza">
            <div className="vl-empresa">
              <LogoEmpresa className="vl-logo" />
              <div>
                <strong>{empresa.razon_social || empresa.nombre_corto}</strong>
                {empresa.nit && <span>NIT {empresa.nit}</span>}
                <span>Planta {n.planta}{empresa.telefono ? ` · ${empresa.telefono}` : ''}</span>
              </div>
            </div>
            <div className="vl-numero">
              <span>Nota de venta</span>
              <strong>N° {n.codigo}</strong>
              <span>{fechaCorta(n.fecha)} · {hora}</span>
              {anulada && <em>ANULADA</em>}
            </div>
          </header>

          <div className="vl-partes">
            <div><span>Cliente</span><strong>{n.cliente}</strong><small>{n.documento ? `${(n.tipo_documento ?? 'NIT/CI').toUpperCase()} ${n.documento}` : 'Sin NIT o CI'}{n.telefono ? ` · ${n.telefono}` : ''}</small></div>
            <div><span>Entrega</span><strong>{MODALIDADES[n.modalidad] ?? n.modalidad}</strong>
              <small>{[n.destino, n.fecha_entrega ? fechaCorta(n.fecha_entrega) : null, n.placa, n.conductor].filter(Boolean).join(' · ') || 'Placa y conductor al cargar'}</small></div>
            <div><span>Pago</span><strong>{textoPago(n.forma_pago, n.plazo_dias)}</strong><small>Vendedor: {n.vendedor ?? '—'}</small></div>
          </div>

          <table className="vl-tabla">
            <thead><tr><th>Producto</th><th className="num">Sacos</th><th className="num">Precio lista</th><th className="num">Descuento</th><th className="num">Precio</th><th className="num">Importe</th></tr></thead>
            <tbody>
              {n.lineas.map((l) => (
                <tr key={l.id}>
                  <td>{l.producto} <small>· {PRESENTACIONES[l.presentacion] ?? l.presentacion}</small></td>
                  <td className="num">{num(l.sacos).toLocaleString('es-BO')}</td>
                  <td className="num">{bs(num(l.precio_lista))}</td>
                  <td className="num">{num(l.descuento_pct) > 0 ? `${num(l.descuento_pct).toLocaleString('es-BO')} %` : '—'}</td>
                  <td className="num">{bs(num(l.precio))}</td>
                  <td className="num">{bs(num(l.importe))}</td>
                </tr>
              ))}
            </tbody>
          </table>

          <div className="vl-pie-montos">
            <div className="vl-letras">
              <p><strong>Son:</strong> {montoEnLetras(num(n.total))}</p>
              <p>Esta nota no incluye IVA. La factura, si corresponde, se emite aparte.</p>
              <p>N° de factura: {n.factura_numero ?? '—'}</p>
              {n.flete_bs ? <p>Flete acordado: {bs(num(n.flete_bs))} (no incluido en el total).</p> : null}
              {n.nota ? <p>Nota: {n.nota}</p> : null}
            </div>
            <div className="vl-total">
              <span>Total sin IVA</span>
              <strong>{bs(num(n.total))}</strong>
              <small>{pago}</small>
            </div>
          </div>

          <div className="vl-firmas">
            <div><span className="vl-linea" /><strong>Entregué conforme</strong><small>Almacén{lotes.length ? ` · lote ${lotes.join(', ')}` : ' · lote'}</small></div>
            <div><span className="vl-linea" /><strong>Recibí conforme</strong><small>Nombre y CI de quien retira</small></div>
          </div>

          <footer className="vl-pie">
            <strong>{copia}</strong>
            <span>Impreso desde el sistema · hoja carta</span>
          </footer>
        </article>
      ))}
    </section>
  );
}
