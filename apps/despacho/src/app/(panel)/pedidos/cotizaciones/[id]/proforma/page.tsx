import AvisoLectura from '@/componentes/AvisoLectura';
import { Fragment } from 'react';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import HojaFicha from '@/componentes/HojaFicha';
import { codigoCotizacion, estadoVisible, hoyLaPaz } from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, fichasDeLineas, nombreLinea } from '@/lib/cotizacionesImpresion';
import { contenidoProforma, type FilaDatos } from '@/lib/proformaContenido';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

/** Tabla de condiciones con barra de título; cada fila lleva uno o dos datos (igual que el PDF). */
function TablaDatos({ titulo, filas, verde = false }: { titulo: string; filas: FilaDatos[]; verde?: boolean }) {
  return (
    <table className={`tabla-condiciones-doc${verde ? ' verde' : ''}`}>
      <thead><tr><th colSpan={4}>{titulo}</th></tr></thead>
      <tbody>
        {filas.map((f, i) => (
          <tr key={i}>
            {f.map((d, j) => (
              <Fragment key={d.titulo}>
                <th scope="row">{d.titulo}</th>
                <td colSpan={f.length === 1 ? 3 : 1} className={j === 0 && f.length === 2 ? 'mitad' : undefined}>{d.fuerte && <strong>{d.fuerte} </strong>}{d.texto}</td>
              </Fragment>
            ))}
          </tr>
        ))}
      </tbody>
    </table>
  );
}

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
    <>
    <AvisoLectura />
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
        <header className="cabeza-proforma-doc">
          <LogoEmpresa className="logo-documento" />
          <div>
            <h1>{k.titulo}</h1>
            <span className="subtitulo-gris">SIN DERECHO A CRÉDITO FISCAL</span>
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
              {p.nota && <p className="tenue">{p.nota}</p>}
            </div>
          ))}
        </div>

        <table className="tabla-doc tabla-proforma">
          <thead>
            <tr><th>N.º</th><th>NANDINA</th><th>Descripción</th><th>Envase</th><th className="numero">Cantidad (TM)</th><th className="numero">Precio {k.moneda}/TM</th><th className="numero">Subtotal {k.moneda}</th></tr>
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
                <td>{l.envase}{l.sacos && <span className="detalle-origen">{l.sacos}</span>}</td>
                <td className="numero">{l.toneladas}</td>
                <td className="numero">{l.unitario}</td>
                <td className="numero fuerte">{l.subtotal}</td>
              </tr>
            ))}
          </tbody>
          <tfoot>
            <tr><th colSpan={4}>{k.totalProductos}</th><th className="numero">{k.totalToneladas}</th><th className="numero">TOTAL {k.moneda}</th><th className="numero total-proforma">{k.total}</th></tr>
          </tfoot>
        </table>
        <p className="son-doc"><strong>Son:</strong> <em>{k.son}</em></p>

        <div className="tablas-condiciones-doc">
          <TablaDatos titulo="Condiciones de entrega" filas={k.entrega} />
          <TablaDatos titulo="Condiciones de pago" filas={k.pago} />
        </div>
        {k.banco && <TablaDatos titulo="Datos para el pago" filas={k.banco} verde />}

        <div className="firma-proforma-doc">
          <strong>{k.firma.nombre}</strong>
          <span>{k.firma.cargo}</span>
        </div>
        <footer className="pie-documento">
          <span>{k.pie}</span>
        </footer>
      </article>

      {anexos.map((a) => (
        <div key={a.ficha.id} className="salto-pagina">
          <HojaFicha ficha={a.ficha} producto={a.producto} exportador={e} anexoDe={codigo} />
        </div>
      ))}
    </section>
    </>
  );
}
