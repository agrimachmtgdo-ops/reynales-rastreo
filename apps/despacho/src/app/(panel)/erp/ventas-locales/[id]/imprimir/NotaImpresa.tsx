import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import type { Empresa } from '@/lib/empresaDatos';
import { kg1 } from '@/lib/ultimoSaco';
import { montoEnLetras } from '@/lib/estiba';
import { num } from '@/lib/erp';
import { fechaCorta } from '@/lib/tesoreria';
import { bs, facturaDeNota, MEDIOS_COBRO, MODALIDADES, PRESENTACIONES, condicionPago, unidadVenta } from '@/lib/ventaLocal';

export type LineaImpresa = { id: string; producto: string; presentacion: string; sacos: number; precio_lista: number; precio: number; descuento_pct: number; importe: number };
export type NotaParaImprimir = {
  id: string; codigo: string; planta: string; fecha: string; registrado_en: string; cliente: string; documento: string | null; tipo_documento: string | null;
  telefono: string | null; modalidad: string; destino: string | null; fecha_entrega: string | null; flete_bs: number | null; placa: string | null;
  conductor: string | null; forma_pago: string; plazo_dias: number; factura_numero: string | null; nota: string | null; total: number; estado: string;
  vendedor: string | null; lineas: LineaImpresa[]; cargas: { lote: string; sacos: number; kg?: number; devuelta: boolean }[];
  cobro: { medio: string; cuenta: string | null; referencia: string | null; fecha: string } | null; vence: string | null;
};

const COPIAS = ['Original · cliente', 'Copia · contabilidad'] as const;
/** Kilos por unidad de cada presentación, para el peso total. */
const KG: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200, granel: 1 };
const LP = { timeZone: 'America/La_Paz' } as const;

/**
 * Nota de venta impresa (revisada 20-dic-2026): hoja carta, original para el cliente y copia para contabilidad.
 * Al cliente se le muestra solo el precio cobrado (sin precio de lista ni descuento) y la factura solo si se anotó un número.
 */
export function NotaImpresa({ n, empresa, impreso, impaga = false }: { n: NotaParaImprimir; empresa: Empresa; impreso: Date; impaga?: boolean }) {
  const hora = new Date(n.registrado_en).toLocaleTimeString('es-BO', { ...LP, hour: '2-digit', minute: '2-digit' });
  const anulada = ['anulada', 'rechazada'].includes(n.estado);
  const lotes = [...new Set(n.cargas.filter((c) => !c.devuelta).map((c) => c.lote))];
  const sacos = n.lineas.filter((l) => l.presentacion !== 'granel').reduce((s, l) => s + num(l.sacos), 0);
  const kg = n.lineas.reduce((s, l) => s + num(l.sacos) * (KG[l.presentacion] ?? 0), 0);
  // Lo que pesó de verdad la carga: por saco no cambia el precio, pero el comprobante lo dice.
  const cargado = n.cargas.filter((c) => !c.devuelta);
  const real = cargado.length && cargado.every((c) => c.kg != null) ? cargado.reduce((s, c) => s + num(c.kg!), 0) : null;
  const factura = facturaDeNota(n.factura_numero);
  // Un cobro rechazado no es un pago: el comprobante no puede decir «Pagado».
  const pagado = n.forma_pago !== 'credito' && n.cobro && !impaga;
  const pago = n.forma_pago === 'credito'
    ? `Crédito a ${n.plazo_dias} días${n.vence ? ` · vence ${fechaCorta(n.vence)}` : ''}`
    : pagado ? `Pagado · ${(MEDIOS_COBRO[n.cobro!.medio] ?? n.cobro!.medio).toLowerCase()} · ${fechaCorta(n.cobro!.fecha)}` : impaga ? 'Contado · cobro rechazado, por cobrar' : 'Contado · por cobrar en caja';
  const entrega = [n.destino, n.fecha_entrega ? fechaCorta(n.fecha_entrega) : null, n.placa ? `Placa ${n.placa}` : null, n.conductor].filter(Boolean).join(' · ');
  const lugarEmpresa = [`Planta ${n.planta}`, empresa.direccion, empresa.ciudad].filter(Boolean).join(' · ');
  const contacto = [empresa.nit ? `NIT ${empresa.nit}` : null, empresa.telefono ? `Tel. ${empresa.telefono}` : null].filter(Boolean).join(' · ');
  const impresoTexto = `${impreso.toLocaleDateString('es-BO', { ...LP, day: '2-digit', month: '2-digit', year: 'numeric' })} ${impreso.toLocaleTimeString('es-BO', { ...LP, hour: '2-digit', minute: '2-digit' })}`;

  return (
    <>
      {COPIAS.map((copia, i) => (
        <article key={copia} className={`vl-hoja${i > 0 ? ' salto-pagina' : ''}${anulada ? ' vl-anulada' : ''}`}>
          {anulada && <div className="vl-sello" aria-hidden="true">{n.estado === 'anulada' ? 'ANULADA' : 'RECHAZADA'}</div>}
          <header className="vl-cabeza">
            <div className="vl-empresa">
              <LogoEmpresa className="vl-logo" />
              <div>
                <strong>{empresa.razon_social || empresa.nombre_corto}</strong>
                <span>{lugarEmpresa}</span>
                {contacto && <span>{contacto}</span>}
              </div>
            </div>
            <div className="vl-numero">
              <span>Nota de venta</span>
              <strong>N° {n.codigo}</strong>
              <span>{fechaCorta(n.fecha)} · {hora}</span>
            </div>
          </header>

          <div className="vl-partes">
            <div><span>Cliente</span><strong>{n.cliente}</strong>
              <small>{n.documento ? `${(n.tipo_documento ?? 'NIT/CI').toUpperCase()} ${n.documento}` : 'Sin NIT o CI'}{n.telefono ? ` · Tel. ${n.telefono}` : ''}</small></div>
            <div><span>Entrega</span><strong>{MODALIDADES[n.modalidad] ?? n.modalidad}</strong>
              <small>{entrega || 'Placa y conductor se anotan al cargar'}</small></div>
            <div><span>Pago</span><strong>{condicionPago(n)}</strong><small>Vendedor: {n.vendedor ?? '—'}</small></div>
          </div>

          <table className="vl-tabla">
            <thead><tr><th>Producto</th><th>Presentación</th><th className="num">Cantidad</th><th className="num">Precio</th><th className="num">Importe</th></tr></thead>
            <tbody>
              {n.lineas.map((l) => (
                <tr key={l.id}>
                  <td><strong>{l.producto}</strong></td>
                  <td>{PRESENTACIONES[l.presentacion] ?? l.presentacion}</td>
                  <td className="num">{num(l.sacos).toLocaleString('es-BO')} {unidadVenta(l.presentacion)}</td>
                  <td className="num">{bs(num(l.precio))}</td>
                  <td className="num"><strong>{bs(num(l.importe))}</strong></td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <td colSpan={2}>Total{kg > 0 ? ` · ${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} t` : ''}</td>
                <td className="num">{sacos > 0 ? `${sacos.toLocaleString('es-BO')} sacos` : ''}</td>
                <td />
                <td className="num">{bs(num(n.total))}</td>
              </tr>
            </tfoot>
          </table>

          <div className="vl-pie-montos">
            <div className="vl-letras">
              <p><strong>Son:</strong> {montoEnLetras(num(n.total))}</p>
              <p>{factura ? <>Factura N° <strong>{factura}</strong> (emitida aparte).</> : 'Sin factura.'} Esta nota no incluye IVA.</p>
              {real !== null ? <p>Peso real entregado: <strong>{kg1(real)}</strong>.</p> : null}
              {n.flete_bs ? <p>Flete acordado: {bs(num(n.flete_bs))} (no incluido en el total).</p> : null}
              {n.nota ? <p>Observación: {n.nota}</p> : null}
            </div>
            <div className={`vl-total${pagado ? ' pagado' : ''}`}>
              <span>Total sin IVA</span>
              <strong>{bs(num(n.total))}</strong>
              <small>{pago}</small>
            </div>
          </div>

          <div className="vl-firmas">
            <div><span className="vl-linea" /><strong>Entregué conforme</strong><small>Almacén{lotes.length ? ` · lote ${lotes.join(', ')}` : ''}</small></div>
            <div><span className="vl-linea" /><strong>Recibí conforme</strong><small>Nombre, CI y firma de quien retira</small></div>
          </div>

          <footer className="vl-pie">
            <strong>{copia}</strong>
            <span>Impreso {impresoTexto} · N° {n.codigo}</span>
          </footer>
        </article>
      ))}
    </>
  );
}
