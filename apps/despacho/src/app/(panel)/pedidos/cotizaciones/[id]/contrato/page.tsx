import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import { nandina } from '@/componentes/HojaFicha';
import { crearClienteServidor } from '@/lib/supabase/server';
import { formatoFecha } from '@/lib/pedidos';
import { nombreMedio, nombreSeguro, textoPago } from '@/lib/comercial';
import { codigoCotizacion, estadoVisible, hoyLaPaz } from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, fechaLarga, fichasDeLineas, montoEnLetras, nombreLinea, nombrePais, toleranciaLineas } from '@/lib/cotizacionesImpresion';
import { cantidadSacos, DOCUMENTOS_ENTREGA_DEFECTO, lugarCarga, lugarCompleto, plantaCorta, recogeElComprador, textoRiesgo, textoTolerancia } from '@/lib/incoterms';

export const dynamic = 'force-dynamic';

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });
/** «Harina, Soya y Maíz». */
const unir = (x: string[]) => (x.length <= 1 ? x.join('') : `${x.slice(0, -1).join(', ')} y ${x.at(-1)}`);
type Plantilla = { version: number; estado: 'borrador' | 'vigente' | 'reemplazada'; clausulas: { titulo: string; texto: string }[] };

/** V1b · contrato de una hoja desde la proforma (diseño «Contrato PDF - v1 una hoja») y la plantilla de cláusulas. */
export default async function PaginaContrato({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const datos = await cargarCotizacionImpresa(id);
  if (!datos) notFound();
  const { c, lineas, exportador: e } = datos;
  const supabase = await crearClienteServidor();
  const { data: plantillas } = await supabase.from('plantillas_contrato').select('version, estado, clausulas').neq('estado', 'reemplazada').order('version', { ascending: false });
  const lista = (plantillas ?? []) as Plantilla[];
  const plantilla = lista.find((p) => p.estado === 'vigente') ?? lista[0] ?? null;

  const estado = estadoVisible(c, hoyLaPaz());
  const codigo = codigoCotizacion(c, false);
  const numero = c.numero != null && c.anio != null ? `${String(c.numero).padStart(3, '0')}/${c.anio}` : null;
  const ton = datos.toneladas;
  const total = Math.round(datos.total * 100) / 100;
  const varios = lineas.length > 1;
  const simbolo = c.moneda === 'USD' ? 'US$' : 'Bs';
  const pago = textoPago(c);
  const producto = unir(lineas.map(nombreLinea));
  const nombreCorto = unir(lineas.map((l) => l.producto?.nombre ?? nombreLinea(l)));
  const recoge = recogeElComprador(c.incoterm);
  const filas = lineas.map((l) => {
    const envase = l.presentacion ?? l.producto?.presentacion ?? null;
    return { ...l, nombre: nombreLinea(l), envase, sacos: cantidadSacos(envase, l.toneladas) };
  });
  const anexos = fichasDeLineas(lineas);
  const sinFicha = lineas.filter((l) => !l.ficha);
  const textoFichas = anexos.length === 0 ? null
    : `${anexos.length === 1 ? 'ficha técnica adjunta' : 'fichas técnicas adjuntas'} ${anexos.map((a) => `${a.ficha.codigo}, versión ${a.ficha.version}`).join('; ')}`;
  const caracteristicas = (textoFichas ? `Según ${textoFichas}.` : 'Según especificación acordada entre las partes.')
    + (textoFichas && sinFicha.length ? ` ${unir(sinFicha.map(nombreLinea))}: según especificación acordada entre las partes.` : '');
  // En una línea por producto cuando son varios: «1. Harina: …».
  const porProducto = (f: (l: (typeof filas)[number]) => string) => (varios ? filas.map((l) => `${l.orden}. ${l.nombre}: ${f(l)}`).join(' · ') : f(filas[0]!));
  const valores: Record<string, string> = {
    recargo_pct_semana: c.recargo_pct_semana != null ? cifra(Number(c.recargo_pct_semana), 1) : '—',
    recargo_tope_pct: c.recargo_tope_pct != null ? cifra(Number(c.recargo_tope_pct), 1) : '—',
    producto, incoterm: c.incoterm, cliente: c.cliente?.razon_social ?? '',
  };
  // El recargo por retraso en el recojo solo corre cuando el comprador recoge (EXW, FCA): si no, se quita esa frase de la cláusula.
  const sinRecargo = (t: string) => (recoge ? t : t.split(/(?<=\.)\s+/).filter((f) => !f.includes('{recargo_')).join(' '));
  const llenar = (t: string) => sinRecargo(t).replace(/\{(\w+)\}/g, (m, k: string) => valores[k] ?? m);
  const lugar = lugarCompleto(c.lugar);
  const planta = lugarCarga(e);
  const clausulas = (plantilla?.clausulas ?? []).filter((x) => sinRecargo(x.texto).trim() !== '');
  const tieneClausula = (t: string) => clausulas.some((x) => x.titulo.toLowerCase() === t);
  const fecha = c.aprobada_en ?? new Date().toISOString();
  // Sin ficha cargada no se promete un anexo que no existe.
  const textoClausula = (x: { titulo: string; texto: string }) => {
    const t = llenar(x.texto);
    if (x.titulo.toLowerCase() !== 'características') return t;
    return t.replace(/Según ficha técnica adjunta\.?/, caracteristicas);
  };
  // La transferencia remite a la cuenta de la proforma; el seguro del comprador corre desde que asume el riesgo.
  const medio = c.medio_pago === 'transferencia'
    ? `${nombreMedio(c.medio_pago)} a la cuenta del vendedor${e.banco ? ` en ${e.banco}` : ''} indicada en la proforma N.º ${codigo}`
    : nombreMedio(c.medio_pago);
  const seguro = c.seguro === 'comprador' && !['CIP', 'CIF', 'DAP', 'DPU', 'DDP'].includes(c.incoterm.toUpperCase())
    ? `${nombreSeguro(c.seguro)}, desde que el riesgo pasa a él según el término de venta.`
    : nombreSeguro(c.seguro);

  if (!c.emitida_en) {
    return (
      <section className="pagina-documento carta">
        <p className="clave-aviso">El contrato se genera desde una proforma emitida. <Link href={`/pedidos/cotizaciones/${id}`}>Volver a la cotización</Link></p>
      </section>
    );
  }

  return (
    <section className="pagina-documento carta">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/pedidos/cotizaciones/${id}`}>‹ Volver a la cotización</Link>
        <div className="acciones-empaque">
          <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}#documentos`}>Subir contrato firmado</Link>
          <BotonImprimir principal texto="Descargar para firmar" />
        </div>
      </div>
      {estado !== 'aprobada' && <p className="clave-aviso no-imprimir">La proforma todavía no está aprobada por el cliente: revise los datos antes de enviarle el contrato.</p>}
      {plantilla?.estado === 'borrador' && (
        <p className="nota-estimado no-imprimir">Las cláusulas son la plantilla v{plantilla.version} en borrador (tomada del contrato modelo 420/2026), pendiente de la revisión del abogado.</p>
      )}
      {sinFicha.length > 0 && <p className="clave-aviso no-imprimir">{unir(sinFicha.map((l) => l.producto?.nombre ?? nombreLinea(l)))} {sinFicha.length === 1 ? 'no tiene' : 'no tienen'} ficha técnica vigente: el contrato dice «según especificación acordada». Cárguela en Cotizaciones → Configuración → Fichas técnicas para anexarla.</p>}
      {!c.cliente?.direccion && <p className="clave-aviso no-imprimir">El cliente no tiene dirección cargada: complétela en Catálogos → Clientes para que figure en el contrato.</p>}
      <p className="ayuda no-imprimir">Para revisar, imprimir y firmar. Luego suba el PDF firmado por ambas partes en Documentos de la cotización: se guarda con su huella.</p>

      <article className="hoja-documento hoja-contrato">
        <header className="cabeza-documento">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo.png" alt="Industrias Reynales" className="logo-documento" />
          <div className="numero-documento">
            <strong className="titulo-contrato">CONTRATO DE COMPRAVENTA INTERNACIONAL</strong>
            <strong className="titulo-contrato">DE {nombreCorto.toUpperCase()} N.º {numero}</strong>
            <span>{e.lugar_emision ? `${e.lugar_emision}, ` : ''}{fechaLarga(fecha)}</span>
          </div>
        </header>

        <div className="introduccion-contrato">
          <p>Señores: {[c.cliente?.razon_social, c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(' · ')}</p>
          <p>Conforme a nuestro cierre de negocio, confirmamos la venta de {producto} según factura proforma N.º {codigo}
            {c.version > 1 ? ` v${c.version}` : ''} de fecha {formatoFecha(c.emitida_en.slice(0, 10))}, conforme a Incoterms® 2020 y las siguientes condiciones:</p>
        </div>

        <dl className="clausulas-contrato">
          <div><dt>COMPRADOR</dt><dd>{[c.cliente?.razon_social, c.cliente?.nit_ruc && `${c.cliente.pais?.toUpperCase() === 'PE' ? 'RUC' : 'NIT/RUC'} ${c.cliente.nit_ruc}`, c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(' · ')}</dd></div>
          <div><dt>VENDEDOR</dt><dd>{[e.titular ? `${e.titular} (${e.razon_social})` : e.razon_social, e.nit && `NIT ${e.nit}`, e.ciudad, e.pais].filter(Boolean).join(' · ')}</dd></div>
          <div><dt>{varios ? 'PRODUCTOS' : 'PRODUCTO'}</dt><dd>{porProducto((l) => `${varios ? '' : `${l.nombre}, `}origen Bolivia${l.producto?.partida_arancelaria ? ` · Posición arancelaria ${nandina(l.producto.partida_arancelaria)}` : ''}`)}</dd></div>
          {!tieneClausula('características') && (
            <div><dt>CARACTERÍSTICAS</dt><dd>{caracteristicas}</dd></div>
          )}
          <div><dt>ENVASES</dt><dd>{porProducto((l) => `${l.envase ?? '—'}${l.sacos != null ? ` · ${l.sacos.toLocaleString('es-BO')} sacos` : ''}`)}</dd></div>
          <div><dt>CANTIDAD</dt><dd>{varios ? `${porProducto((l) => `${cifra(l.toneladas)} TM`)} · Total ${cifra(ton)} TM. ` : `${cifra(ton)} TM · `}{toleranciaLineas(lineas, textoTolerancia)}</dd></div>
          <div><dt>TÉRMINO DE VENTA</dt><dd>{c.incoterm} {lugar}, Incoterms® 2020. {textoRiesgo(c.incoterm, lugar, plantaCorta(e))}</dd></div>
          <div><dt>LUGAR DE CARGA</dt><dd>{planta}</dd></div>
          <div><dt>PLAZO DE DESPACHO</dt><dd>{c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}`}</dd></div>
          <div><dt>PRECIO Y VALOR</dt><dd>{porProducto((l) => `${simbolo} ${cifra(l.neto)} por TM${varios ? ` (${simbolo} ${cifra(Math.round(l.subtotal * 100) / 100)})` : ''}`)} · Valor total {simbolo} {cifra(total)} ({montoEnLetras(total, c.moneda)})</dd></div>
          <div><dt>FORMA Y CONDICIÓN DE PAGO</dt><dd>{medio} · {pago.principal}{pago.detalle ? ` · ${pago.detalle}` : ''}</dd></div>
          <div><dt>SEGURO</dt><dd>{seguro}</dd></div>
          {!tieneClausula('documentos que se entregan') && <div><dt>DOCUMENTOS QUE SE ENTREGAN</dt><dd>{e.documentos_entrega || DOCUMENTOS_ENTREGA_DEFECTO}</dd></div>}
          {clausulas.map((x, i) => (
            <div key={i}><dt>{x.titulo.toUpperCase()}</dt>
              <dd>{textoClausula(x)}</dd></div>
          ))}
        </dl>

        <p className="ayuda-doc">En señal de conformidad, las partes firman el presente contrato en dos ejemplares de igual valor.</p>
        <div className="firmas-doc">
          <div><strong>{e.firmante ?? e.titular}</strong><span>{(e.cargo ?? '').toUpperCase()} · EL VENDEDOR</span><span className="linea-dato-firma">C.I.: ____________________</span></div>
          <div><strong>{c.cliente?.razon_social}</strong><span>REPRESENTANTE LEGAL · EL COMPRADOR</span><span className="linea-dato-firma">Nombre: ____________________</span><span className="linea-dato-firma">DNI / C.I.: ____________________</span></div>
        </div>
        <footer className="pie-documento">
          <span>Generado desde la proforma N.º {codigo}{plantilla ? ` · plantilla v${plantilla.version}` : ''}</span>
          <span>{anexos.length ? `${anexos.length === 1 ? 'Anexo: ficha técnica' : 'Anexos: fichas técnicas'} ${anexos.map((a) => `${a.ficha.codigo} v${a.ficha.version}`).join(', ')}` : ''}</span>
        </footer>
      </article>
    </section>
  );
}
