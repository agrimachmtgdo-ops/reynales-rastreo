import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import HojaFicha from '@/componentes/HojaFicha';
import { codigoCotizacion, estadoVisible, hoyLaPaz } from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, fichasDeLineas, nombreLinea } from '@/lib/cotizacionesImpresion';
import { contenidoProforma } from '@/lib/proformaContenido';

export const dynamic = 'force-dynamic';

/** Factura proforma imprimible en una sola hoja carta (I8), con la ficha técnica como anexo en hoja aparte. */
export default async function PaginaProformaImpresa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const datos = await cargarCotizacionImpresa(id);
  if (!datos) notFound();
  const { c, lineas, exportador: e } = datos;
  const codigo = codigoCotizacion(c, false);
  const estado = estadoVisible(c, hoyLaPaz());
  const borrador = !c.emitida_en;
  const anexos = fichasDeLineas(lineas);
  const sinFicha = lineas.filter((l) => !l.ficha);
  const k = contenidoProforma(datos);

  return (
    <section className="pagina-documento carta">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/pedidos/cotizaciones/${id}`}>‹ Volver a la cotización</Link>
        <div className="acciones-empaque">
          {['enviada', 'aprobada'].includes(estado) && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/contrato`}>Contrato</Link>}
          <BotonImprimir principal texto="Descargar PDF" />
        </div>
      </div>
      {borrador && <p className="clave-aviso no-imprimir">Borrador: todavía no tiene número. Emítala para enviarla al cliente; el tipo de cambio y los datos se fijan al emitir.</p>}
      {estado === 'reemplazada' && <p className="clave-aviso no-imprimir">Esta versión fue reemplazada por otra: no la envíe.</p>}
      {sinFicha.length > 0 && <p className="nota-estimado no-imprimir">{sinFicha.map(nombreLinea).join(', ')} {sinFicha.length === 1 ? 'no tiene' : 'no tienen'} ficha técnica: sale sin anexo. Cárguela en Configuración → Fichas técnicas.</p>}

      {/* I8 · una sola hoja carta; mismo contenido que el PDF (lib/proformaContenido.ts). */}
      <article className="hoja-documento hoja-proforma">
        <header className="cabeza-documento">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo.png" alt="Industrias Reynales" className="logo-documento" />
          <div className="titulo-documento">
            <h1>{k.titulo}</h1>
            <span className="subtitulo-gris">SIN DERECHO A CRÉDITO FISCAL</span>
          </div>
          <div className="numero-documento">
            {k.nit && <span>NIT {k.nit}</span>}
            <strong>{k.numero}</strong>
          </div>
        </header>

        <dl className="banda-clave-doc">
          {k.clave.map((d) => (
            <div key={d.titulo} className={d.destacado ? 'destacado' : undefined}>
              <dt>{d.titulo}</dt>
              <dd><strong>{d.valor}</strong>{d.detalle && <span>{d.detalle}</span>}</dd>
            </div>
          ))}
        </dl>

        <div className="partes-doc">
          {k.partes.map((p) => (
            <div key={p.titulo}>
              <span className="rotulo-doc">{p.titulo}</span>
              <strong>{p.nombre}</strong>
              {p.lineas.map((l, i) => <p key={i}>{l}</p>)}
            </div>
          ))}
        </div>

        <table className="tabla-doc tabla-proforma">
          <thead>
            <tr><th>Id</th><th>NANDINA</th><th>Descripción</th><th>Envase</th><th className="numero">Peso TM</th><th className="numero">{k.moneda} unitario</th><th className="numero">Subtotal</th></tr>
          </thead>
          <tbody>
            {k.filas.map((l) => (
              <tr key={l.id}>
                <td>{l.orden}</td>
                <td>{l.nandina}</td>
                <td>
                  <strong>{l.nombre}</strong>
                  <span className="detalle-origen">Origen: Bolivia</span>
                  {l.descuento && <span className="detalle-descuento">{l.descuento}</span>}
                </td>
                <td className="envase-proforma">{l.envase}</td>
                <td className="numero">{l.toneladas}{l.sacos && <span className="detalle-origen">{l.sacos}</span>}</td>
                <td className="numero">{l.unitario}</td>
                <td className="numero">{l.subtotal}</td>
              </tr>
            ))}
          </tbody>
          <tfoot>
            <tr><th colSpan={4}>{k.totalProductos}</th><th className="numero">{k.totalToneladas}</th><th colSpan={2} className="numero">{k.total}</th></tr>
          </tfoot>
        </table>
        <p className="son-doc">{k.son}</p>

        <div className="rejilla-condiciones-doc">
          <div>
            <span className="rotulo-doc">Condiciones de entrega</span>
            <dl>{k.entrega.map((d) => <div key={d.titulo}><dt>{d.titulo}</dt><dd>{d.texto}</dd></div>)}</dl>
          </div>
          <div className="columna-pago-doc">
            <div>
              <span className="rotulo-doc">Condiciones de pago</span>
              <dl>{k.pago.map((d) => <div key={d.titulo}><dt>{d.titulo}</dt><dd>{d.texto}</dd></div>)}</dl>
            </div>
            {k.banco && (
              <div className="banco-proforma-doc">
                <span className="rotulo-doc">Datos bancarios para el pago</span>
                <dl>{k.banco.map((d) => <div key={d.titulo}><dt>{d.titulo}</dt><dd>{d.texto}</dd></div>)}</dl>
              </div>
            )}
            <div className="firma-proforma-doc">
              <strong>{k.firma.nombre}</strong>
              <span>{k.firma.cargo}</span>
            </div>
          </div>
        </div>
        <footer className="pie-documento">
          <span>{k.pie.emision}</span>
          <span>{k.pie.adjunto}</span>
        </footer>
      </article>

      {anexos.map((a) => (
        <div key={a.ficha.id} className="salto-pagina">
          <HojaFicha ficha={a.ficha} producto={a.producto} exportador={e} anexoDe={codigo} />
        </div>
      ))}
    </section>
  );
}
