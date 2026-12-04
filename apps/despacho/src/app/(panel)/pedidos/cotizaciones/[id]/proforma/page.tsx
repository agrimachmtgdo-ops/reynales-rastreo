import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import HojaFicha, { nandina } from '@/componentes/HojaFicha';
import { formatoFecha } from '@/lib/pedidos';
import { nombreMedio, nombreSeguro, textoPago } from '@/lib/comercial';
import { codigoCotizacion, estadoVisible, hoyLaPaz, precioNeto } from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, fechaLarga, montoEnLetras, nombrePais } from '@/lib/cotizacionesImpresion';
import { cantidadSacos, DOCUMENTOS_ENTREGA_DEFECTO, lugarCarga, lugarCompleto, plantaCorta, recogeElComprador, textoRiesgo, textoTolerancia } from '@/lib/incoterms';

export const dynamic = 'force-dynamic';

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });

/** V1b · factura proforma imprimible (diseño «Proforma PDF - v2 formato Reynales»), con la ficha técnica como anexo. */
export default async function PaginaProformaImpresa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const datos = await cargarCotizacionImpresa(id);
  if (!datos) notFound();
  const { c, descuentos, exportador: e, ficha } = datos;
  const codigo = codigoCotizacion(c, false);
  const estado = estadoVisible(c, hoyLaPaz());
  const borrador = !c.emitida_en;
  const base = Number(c.precio_base);
  const neto = precioNeto(base, descuentos);
  const ton = Number(c.toneladas);
  const total = Math.round(neto * ton * 100) / 100;
  const moneda = c.moneda === 'USD' ? 'USD' : 'Bs';
  const pago = textoPago(c);
  const tol = c.tolerancia_pct != null ? Number(c.tolerancia_pct) : null;
  const lugar = lugarCompleto(c.lugar);
  const planta = lugarCarga(e);
  const envase = c.presentacion ?? c.producto?.presentacion ?? null;
  const sacos = cantidadSacos(envase, ton);
  const nombreProducto = c.producto?.nombre_documentos || c.producto?.nombre || '';

  return (
    <section className="pagina-documento">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/pedidos/cotizaciones/${id}`}>‹ Volver a la cotización</Link>
        <div className="acciones-empaque">
          {['enviada', 'aprobada'].includes(estado) && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/contrato`}>Contrato</Link>}
          <BotonImprimir principal texto="Descargar PDF" />
        </div>
      </div>
      {borrador && <p className="clave-aviso no-imprimir">Borrador: todavía no tiene número. Emítala para enviarla al cliente; el tipo de cambio y los datos se fijan al emitir.</p>}
      {estado === 'reemplazada' && <p className="clave-aviso no-imprimir">Esta versión fue reemplazada por otra: no la envíe.</p>}
      {!ficha && <p className="nota-estimado no-imprimir">Este producto no tiene ficha técnica: la proforma sale sin anexo. Cárguela en Configuración → Fichas técnicas.</p>}

      <article className="hoja-documento hoja-proforma">
        <header className="cabeza-documento">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo.png" alt="Industrias Reynales" className="logo-documento" />
          <div className="titulo-documento">
            <h1>{borrador ? 'BORRADOR DE PROFORMA' : 'FACTURA PROFORMA'}</h1>
            <span className="subtitulo-gris">SIN DERECHO A CRÉDITO FISCAL</span>
          </div>
          <div className="numero-documento">
            {e.nit && <span>NIT {e.nit}</span>}
            <strong>N.º {codigo ?? '—'}{c.version > 1 ? ` v${c.version}` : ''}</strong>
            <span>{e.lugar_emision ? `${e.lugar_emision}, ` : ''}{fechaLarga(c.emitida_en ?? new Date().toISOString())}</span>
          </div>
        </header>

        <div className="dos-columnas-doc">
          <div>
            <span className="rotulo-doc">Exportador</span>
            <strong>{[e.titular, e.razon_social].filter(Boolean).join(' · ')}</strong>
            {e.nit && <p>NIT {e.nit}{e.matricula && e.matricula !== e.nit ? ` · Matrícula ${e.matricula}` : ''}</p>}
            <p>{[e.direccion, e.ciudad, e.pais].filter(Boolean).join(', ')}</p>
            <p>{[e.telefono && `Tel. ${e.telefono}`, e.correo].filter(Boolean).join(' · ')}</p>
          </div>
          <div>
            <span className="rotulo-doc">Importador</span>
            <strong>{c.cliente?.razon_social}</strong>
            {c.cliente?.nit_ruc && <p>{c.cliente.pais?.toUpperCase() === 'PE' ? 'RUC' : 'NIT/RUC'} {c.cliente.nit_ruc}</p>}
            <p>{[c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(', ')}</p>
            {c.contacto && <p>Atención: {c.contacto}</p>}
          </div>
        </div>

        <table className="tabla-doc tabla-proforma">
          <thead>
            <tr><th>Id</th><th>NANDINA</th><th>Descripción</th><th>Envase</th><th>Unidad</th><th className="numero">Peso total</th><th className="numero">{moneda} unitario</th><th className="numero">Subtotal</th></tr>
          </thead>
          <tbody>
            <tr>
              <td>1</td>
              <td>{nandina(c.producto?.partida_arancelaria) || '—'}</td>
              <td>
                <strong>{nombreProducto}</strong>
                <span className="detalle-origen">Origen: Bolivia</span>
                {descuentos.length > 0 && (
                  <span className="detalle-descuento">Precio base {moneda} {cifra(base)} · {descuentos.map((d) => `${d.concepto} ${d.tipo === 'pct' ? `${cifra(d.valor, 1)} %` : `${moneda} ${cifra(d.valor)}/TM`}`).join(' · ')}</span>
                )}
              </td>
              <td>{envase ?? '—'}{sacos != null && <span className="detalle-origen">{sacos.toLocaleString('es-BO')} sacos</span>}</td>
              <td>TM</td>
              <td className="numero">{cifra(ton)}</td>
              <td className="numero">{cifra(neto)}</td>
              <td className="numero">{cifra(total)}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr><th colSpan={5}>Total · 1 producto{sacos != null ? ` · ${sacos.toLocaleString('es-BO')} sacos` : ''}</th><th className="numero">TM {cifra(ton)}</th><th colSpan={2} className="numero">TOTAL {moneda} {cifra(total)}</th></tr>
          </tfoot>
        </table>
        <p className="son-doc">Son: {montoEnLetras(total, c.moneda)}.</p>

        <dl className="condiciones-doc">
          <div><dt>CONDICIONES DE VENTA</dt><dd>{c.incoterm} {lugar} — Incoterms® 2020. {textoRiesgo(c.incoterm, lugar, plantaCorta(e))}</dd></div>
          <div><dt>LUGAR DE CARGA</dt><dd>{planta}</dd></div>
          <div><dt>PLAZO DE DESPACHO</dt><dd>{c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}`}. Embarques parciales permitidos.</dd></div>
          <div><dt>CANTIDAD</dt><dd>{textoTolerancia(tol)}</dd></div>
          <div><dt>TÉRMINOS DE PAGO</dt><dd>{pago.principal}{pago.detalle ? ` · ${pago.detalle}` : ''}</dd></div>
          <div><dt>MEDIO DE PAGO</dt><dd>{nombreMedio(c.medio_pago)}</dd></div>
          <div><dt>VALIDEZ DE LA OFERTA</dt><dd>{c.validez_dias} {c.validez_dias === 1 ? 'día hábil' : 'días hábiles'}{c.vence_el ? ` (hasta el ${formatoFecha(c.vence_el)})` : ' desde su emisión'}</dd></div>
          <div><dt>SEGURO</dt><dd>{nombreSeguro(c.seguro)}</dd></div>
          {c.recargo_pct_semana != null && recogeElComprador(c.incoterm) && (
            <div><dt>RETRASO EN EL RECOJO</dt><dd>Recargo de {cifra(Number(c.recargo_pct_semana), 1)} % del valor por semana de retraso del comprador, hasta un máximo de {cifra(Number(c.recargo_tope_pct ?? 0), 1)} %.</dd></div>
          )}
          <div><dt>DOCUMENTOS QUE SE ENTREGAN</dt><dd>{e.documentos_entrega || DOCUMENTOS_ENTREGA_DEFECTO}</dd></div>
          <div><dt>CALIDAD</dt><dd>{ficha ? `Según ficha técnica adjunta ${ficha.codigo}, versión ${ficha.version}.` : 'Según especificación acordada entre las partes.'}</dd></div>
        </dl>

        {c.medio_pago === 'transferencia' && e.banco && (
          <dl className="condiciones-doc banco-doc">
            <div><dt>DATOS PARA EL PAGO</dt><dd>Beneficiario: {e.titular ?? e.razon_social}</dd></div>
            <div><dt>BANCO</dt><dd>{e.banco}{e.banco_direccion ? ` · ${e.banco_direccion}` : ''}</dd></div>
            <div><dt>CUENTA</dt><dd>{[e.tipo_cuenta, e.cuenta && `N.º ${e.cuenta}`].filter(Boolean).join(' ')}{e.swift ? ` · SWIFT ${e.swift}` : ''}</dd></div>
            {e.banco_intermediario && <div><dt>BANCO INTERMEDIARIO</dt><dd>{e.banco_intermediario}{e.swift_intermediario ? ` · SWIFT ${e.swift_intermediario}` : ''}{e.aba_intermediario ? ` · ABA ${e.aba_intermediario}` : ''}</dd></div>}
          </dl>
        )}

        <div className="firma-unica-doc">
          <strong>{e.firmante ?? e.titular}</strong>
          <span>{(e.cargo ?? '').toUpperCase()}</span>
        </div>
        <footer className="pie-documento">
          <span>{borrador ? 'Borrador generado por el panel' : `Emitida el ${fechaLarga(c.emitida_en!)}`}</span>
          <span>{ficha ? `Adjunto: Ficha técnica ${ficha.codigo} v${ficha.version}` : ''}</span>
        </footer>
      </article>

      {ficha && c.producto && (
        <div className="salto-pagina">
          <HojaFicha ficha={ficha} producto={c.producto} exportador={e} anexoDe={codigo} />
        </div>
      )}
    </section>
  );
}
