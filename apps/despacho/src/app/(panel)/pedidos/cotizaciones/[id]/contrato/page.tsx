import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import { crearClienteServidor } from '@/lib/supabase/server';
import { estadoVisible, hoyLaPaz } from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, nombreLinea } from '@/lib/cotizacionesImpresion';
import { armarContrato, firmanteComprador, huellaCorta, lineaFirmante, unir, type EventoContrato } from '@/lib/contrato';
import { contratoVigente, plantillaContrato } from '@/lib/pdf/contratoServidor';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

/**
 * Contrato de una hoja (diseño «Contrato PDF - v1 una hoja»). Antes de emitirlo es una vista previa armada con los datos
 * actuales; ya emitido (W5a) muestra el contenido congelado, y la copia para firmar es el PDF con QR.
 */
export default async function PaginaContrato({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const datos = await cargarCotizacionImpresa(id);
  if (!datos) notFound();
  const { c, lineas } = datos;
  if (!c.emitida_en) {
    return (
      <>
      <AvisoLectura />
      <section className="pagina-documento carta">
        <p className="clave-aviso">El contrato se genera desde una proforma emitida. <Link href={`/pedidos/cotizaciones/${id}`}>Volver a la cotización</Link></p>
      </section>
      </>
    );
  }
  const supabase = await crearClienteServidor();
  const emitido = await contratoVigente(id);
  const plantilla = emitido ? null : await plantillaContrato(supabase);
  const x = emitido?.contenido ?? armarContrato(datos, plantilla);
  // E2 · bloque del comprador: quien firmó o a quien se envió el enlace (puede firmar), con su cargo.
  const { data: enviados } = emitido
    ? await supabase.from('contrato_eventos').select('tipo, detalle').eq('contrato_id', emitido.id).eq('tipo', 'enviado').order('en')
    : { data: [] };
  const firmante = emitido ? firmanteComprador(emitido, (enviados ?? []) as Pick<EventoContrato, 'tipo' | 'detalle'>[]) : null;
  const estado = estadoVisible(c, hoyLaPaz());
  const sinFicha = lineas.filter((l) => !l.ficha);

  return (
    <>
    <AvisoLectura />
    <section className="pagina-documento carta">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/pedidos/cotizaciones/${id}`}>‹ Volver a la cotización</Link>
        <div className="acciones-empaque">
          {emitido
            ? <a className="boton" href={`/pedidos/cotizaciones/${id}/contrato/pdf?descargar`}>Descargar PDF para firmar</a>
            : <BotonImprimir principal texto="Imprimir vista previa" />}
        </div>
      </div>
      {emitido ? (
        <p className="ayuda no-imprimir">Contrato emitido el {new Date(emitido.generado_en).toLocaleString('es-BO', { timeZone: 'America/La_Paz', hour12: false })} · huella {huellaCorta(emitido.huella)}. Este contenido ya no cambia; para firmar use el PDF (lleva el QR de verificación y la hoja de constancia).</p>
      ) : (
        <>
          <p className="clave-aviso no-imprimir">Vista previa con los datos actuales. {estado === 'aprobada' ? 'Al abrir la cotización se emite el contrato con su huella.' : 'El contrato se emite cuando el cliente aprueba la proforma.'}</p>
          {x.plantilla_borrador && <p className="nota-estimado no-imprimir">Las cláusulas son la plantilla v{x.plantilla} en borrador, pendiente de la revisión del abogado.</p>}
          {sinFicha.length > 0 && <p className="clave-aviso no-imprimir">{unir(sinFicha.map((l) => l.producto?.nombre ?? nombreLinea(l)))} {sinFicha.length === 1 ? 'no tiene' : 'no tienen'} ficha técnica vigente: el contrato dice «según especificación acordada».</p>}
          {!c.cliente?.direccion && <p className="clave-aviso no-imprimir">El cliente no tiene dirección cargada: complétela en Catálogos → Clientes para que figure en el contrato.</p>}
        </>
      )}

      <article className="hoja-documento hoja-contrato">
        <header className="cabeza-documento">
          <LogoEmpresa className="logo-documento" />
          <div className="numero-documento">
            <strong className="titulo-contrato">{x.titulo[0]}</strong>
            <strong className="titulo-contrato">{x.titulo[1]}</strong>
            <span>{x.lugar_fecha}</span>
          </div>
        </header>
        <div className="introduccion-contrato">
          <p>{x.destinatario}</p>
          <p>{x.introduccion}</p>
        </div>
        <dl className="clausulas-contrato">
          {x.clausulas.map((cl, i) => (
            <div key={i}><dt>{cl.titulo.toUpperCase()}</dt><dd>{cl.texto}</dd></div>
          ))}
        </dl>
        <p className="ayuda-doc">{x.cierre}</p>
        <div className="firmas-doc">
          <div><strong>{emitido?.firma_reynales_nombre ?? x.firmas.vendedor.nombre}</strong><span>{emitido?.firma_reynales_cargo ? `${emitido.firma_reynales_cargo.toUpperCase()} · EL VENDEDOR` : x.firmas.vendedor.cargo}</span></div>
          {firmante
            ? <div><strong>{x.firmas.comprador.nombre}</strong><span>{lineaFirmante(firmante)}</span></div>
            : <div><strong>{x.firmas.comprador.nombre}</strong><span>{x.firmas.comprador.cargo}</span><span className="linea-dato-firma">Nombre: ____________________</span><span className="linea-dato-firma">DNI / C.I.: ____________________</span></div>}
        </div>
        <footer className="pie-documento">
          <span>{x.pie[0]}</span>
          <span>{x.pie[1]}</span>
        </footer>
      </article>
    </section>
    </>
  );
}
