import { documentoConNumero } from '@/lib/paises';
import { nandina } from '@/componentes/HojaFicha';
import { formatoFecha } from '@/lib/pedidos';
import { condicionesPago, nombreMedio, nombreSeguro } from '@/lib/comercial';
import { codigoCotizacion, sumarDiasHabiles, validezCortada } from '@/lib/cotizaciones';
import { fechaLarga, fichasDeLineas, montoEnLetras, nombreLinea, nombrePais, toleranciaLineas, type cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { cantidadSacos, cargaCorta, detalleCortoIncoterm, documentosEntrega, esReglaMaritima, lugarCompleto, recogeElComprador, textoEmbarquesParciales, textoLugarCarga, textoSeguro, textoTolerancia } from '@/lib/incoterms';

/**
 * I8 · Contenido de la proforma en una sola hoja carta. Lo usan el PDF (lib/pdf/ProformaPdf.tsx) y la página
 * imprimible (/pedidos/cotizaciones/[id]/proforma), para que ambos muestren exactamente lo mismo.
 * Orden de la hoja: encabezado con logo y número, banda de datos clave, exportador e importador, productos,
 * condiciones de entrega y de pago en dos columnas, datos bancarios y firma. Las fichas técnicas van como anexo aparte.
 */

export type DatosProforma = NonNullable<Awaited<ReturnType<typeof cargarCotizacionImpresa>>>;

export interface Dato { titulo: string; texto: string; /** Parte inicial en negrita (por ejemplo «CFR Buenaventura, Colombia»). */ fuerte?: string }
/** Una fila de una tabla de condiciones: uno o dos datos (rejilla de dos columnas). */
export type FilaDatos = [Dato] | [Dato, Dato];
export interface DatoClave { titulo: string; valor: string; detalle: string | null; destacado?: boolean }
export interface Parte { titulo: string; nombre: string; lineas: string[]; nota: string | null }
export interface FilaProducto {
  id: string; orden: number; nandina: string; nombre: string; descuento: string | null;
  envase: string; sacos: string | null; toneladas: string; unitario: string; subtotal: string;
}

export interface ContenidoProforma {
  borrador: boolean;
  titulo: string;
  numero: string;
  /** Banda de datos clave: fecha de emisión, Incoterm con puerto de embarque, validez y total. */
  clave: DatoClave[];
  partes: [Parte, Parte];
  moneda: string;
  filas: FilaProducto[];
  totalProductos: string;
  totalToneladas: string;
  total: string;
  son: string;
  entrega: FilaDatos[];
  pago: FilaDatos[];
  /** F5 · Las condiciones de pago en una sola frase (contrato y WhatsApp usan la misma). */
  pagoTexto: string;
  /** Validez en palabras («Hasta el 16/12/2026», con «(fin del plazo de despacho)» si quedó cortada). */
  validez: string;
  /** Datos para el pago por transferencia (null si el medio no es transferencia o falta el banco). */
  banco: FilaDatos[] | null;
  firma: { nombre: string; cargo: string };
  pie: string;
  /** Código para el pie de las fichas anexas («143/26» o «143/26 v2»). */
  anexoDe: string | null;
}

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });

/** Arma los textos de la proforma. «hoy» solo se usa en borradores (todavía sin fecha de emisión). */
/** «del 18 al 23/12/2026», «del 28/12 al 05/01/2027» o «hasta el 23/12/2026» (banda de datos clave). */
export function plazoCorto(desde: string | null, hasta: string): string {
  const h = formatoFecha(hasta);
  if (!desde) return `hasta el ${h}`;
  const [ad, md, dd] = desde.slice(0, 10).split('-');
  const [ah, mh] = hasta.slice(0, 10).split('-');
  if (ad === ah && md === mh) return `del ${dd} al ${h}`;
  if (ad === ah) return `del ${dd}/${md} al ${h}`;
  return `del ${formatoFecha(desde)} al ${h}`;
}

const fechaEmision = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' });

/** Arma los textos de la proforma. «hoy» solo se usa en borradores (todavía sin fecha de emisión). */
export function contenidoProforma(datos: DatosProforma, hoy: string = new Date().toISOString()): ContenidoProforma {
  const { c, lineas, exportador: e } = datos;
  const borrador = !c.emitida_en;
  const codigo = codigoCotizacion(c, false);
  const anexoDe = codigo ? `${codigo}${c.version > 1 ? ` v${c.version}` : ''}` : null;
  const moneda = c.moneda === 'USD' ? 'USD' : 'Bs';
  const total = Math.round(datos.total * 100) / 100;
  // F5 · Texto único de pago (el mismo del formulario, el contrato y WhatsApp).
  const pago = condicionesPago(c, { total, moneda: c.moneda, maritima: esReglaMaritima(c.incoterm) });
  const lugar = lugarCompleto(c.lugar);
  const maritima = esReglaMaritima(c.incoterm);
  const destino = ['CFR', 'CIF'].includes(c.incoterm.toUpperCase());
  const puerto = maritima ? lugarCompleto(c.puerto) : '';
  const emision = c.emitida_en ?? hoy;

  const filas = lineas.map((l): FilaProducto => {
    const envase = l.presentacion ?? l.producto?.presentacion ?? null;
    const sacos = cantidadSacos(envase, l.toneladas);
    return {
      id: l.id, orden: l.orden, nandina: nandina(l.producto?.partida_arancelaria) || '—', nombre: nombreLinea(l),
      descuento: l.descuentos.length > 0
        ? `Precio base ${moneda} ${cifra(l.precio_base)} · ${l.descuentos.map((d) => `${d.concepto} ${d.tipo === 'pct' ? `${cifra(d.valor, 1)} %` : `${moneda} ${cifra(d.valor)}/TM`}`).join(' · ')}`
        : null,
      envase: envase ?? '—', sacos: sacos != null ? `${sacos.toLocaleString('es-BO')} sacos` : null,
      toneladas: cifra(l.toneladas), unitario: cifra(l.neto), subtotal: cifra(Math.round(l.subtotal * 100) / 100),
    };
  });
  const sacosTodos = lineas.map((l) => cantidadSacos(l.presentacion ?? l.producto?.presentacion ?? null, l.toneladas));
  const sacos = sacosTodos.every((x) => x != null) ? sacosTodos.reduce<number>((t, x) => t + x!, 0) : null;
  const textoSacos = sacos != null ? ` · ${sacos.toLocaleString('es-BO')} sacos` : '';

  const anexos = fichasDeLineas(lineas);
  const sinFicha = lineas.filter((l) => !l.ficha);
  const calidad = anexos.length === 0 ? 'Según especificación acordada entre las partes.'
    : `Según ${anexos.length === 1 ? 'ficha técnica adjunta' : 'fichas técnicas adjuntas'} ${anexos.map((a) => `${a.ficha.codigo}, versión ${a.ficha.version}`).join('; ')}.`
      + (sinFicha.length > 0 ? ` ${sinFicha.map(nombreLinea).join(', ')}: según especificación acordada entre las partes.` : '');
  const plazo = c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}`;
  // O3 · Si el fin del plazo de despacho cortó la validez, se dice así (no «N días hábiles»).
  const cortada = validezCortada(c);
  // F5 · En el borrador también se muestra la fecha real: la de hoy más los días hábiles, sin pasar el fin del despacho.
  const venceBorrador = c.vence_el ? null : (() => {
    const v = sumarDiasHabiles(new Date(hoy).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' }), Number(c.validez_dias), new Set(datos.feriados ?? []));
    return c.despacho_hasta && c.despacho_hasta.slice(0, 10) < v ? c.despacho_hasta.slice(0, 10) : v;
  })();
  const cortadaBorrador = !!venceBorrador && !!c.despacho_hasta && venceBorrador === c.despacho_hasta.slice(0, 10);
  const validez = c.vence_el ? `Hasta el ${formatoFecha(c.vence_el)}${cortada ? ' (fin del plazo de despacho)' : ''}`
    : `Hasta el ${formatoFecha(venceBorrador!)}${cortadaBorrador ? ' (fin del plazo de despacho)' : ''}, si se emite hoy`;

  // Pares de datos cortos en una fila; los textos largos ocupan la fila entera (como la referencia 143/26).
  const pares = (datos: Dato[]): FilaDatos[] => {
    const filasPar: FilaDatos[] = [];
    for (let i = 0; i < datos.length; i += 2) filasPar.push(datos[i + 1] ? [datos[i]!, datos[i + 1]!] : [datos[i]!]);
    return filasPar;
  };
  const entrega: FilaDatos[] = [
    [{ titulo: 'Incoterms® 2020', fuerte: `${c.incoterm} ${lugar}`.trim(), texto: '· ' + detalleCortoIncoterm(c.incoterm, { lugar, carga: cargaCorta(c.carga, e), lugarEsPlanta: c.lugar?.tipo === 'fabrica', puertoEmbarque: puerto || null }) }],
    ...pares([
      { titulo: 'Lugar de carga', texto: textoLugarCarga(c.carga, e) },
      ...(maritima ? [{ titulo: 'Puerto de embarque', texto: puerto || '—' }] : []),
      ...(destino ? [{ titulo: 'Puerto de destino', texto: lugar || '—' }] : []),
      { titulo: 'Plazo de despacho', texto: plazo },
      { titulo: 'Cantidad', texto: toleranciaLineas(lineas, textoTolerancia) },
      { titulo: 'Embarques parciales', texto: textoEmbarquesParciales(c.embarques_parciales, c.embarques_parciales_detalle).replace(/^Embarques parciales:?\s*/, '').replace(/^./, (x) => x.toUpperCase()) },
    ]),
    [{ titulo: 'Calidad', texto: calidad }],
    [{ titulo: 'Seguro', texto: textoSeguro(c.incoterm, nombreSeguro(c.seguro), puerto || null) }],
    // Los documentos son parte de la entrega (Incoterms® 2020, A6 y A8 del vendedor).
    [{ titulo: 'Documentos', texto: documentosEntrega(e.documentos_entrega, c.incoterm) }],
  ];
  const pagoFilas: FilaDatos[] = [
    // F5 · Anticipo y saldo en filas separadas; los demás términos, en una sola fila «Términos de pago».
    // La validez (fecha real) ya va en la banda de datos clave: no se repite aquí, para que la proforma siga en una hoja.
    ...pago.partes.map((x) => [{ titulo: x.titulo, texto: x.texto }] as FilaDatos),
    ...(c.medio_pago === 'otro' ? [[{ titulo: 'Medio de pago', texto: nombreMedio(c.medio_pago) }] as FilaDatos] : []),
    ...(c.recargo_pct_semana != null && recogeElComprador(c.incoterm)
      ? [[{ titulo: 'Retraso en el recojo', texto: `Recargo de ${cifra(Number(c.recargo_pct_semana), 1)} % del valor por semana de retraso del comprador, hasta un máximo de ${cifra(Number(c.recargo_tope_pct ?? 0), 1)} %.` }] as FilaDatos]
      : []),
  ];
  // Datos bancarios (pedido de Ronald 2026-12-12): el código SWIFT/ABA va en su propia celda, debajo de la cuenta.
  const codigoIntermediario = [e.swift_intermediario && `SWIFT ${e.swift_intermediario}`, e.aba_intermediario && `ABA ${e.aba_intermediario}`].filter(Boolean).join(' · ');
  const banco: FilaDatos[] | null = c.medio_pago === 'transferencia' && e.banco ? [
    [{ titulo: 'Beneficiario', texto: e.titular ?? e.razon_social ?? '' },
      { titulo: 'Cuenta', texto: [e.tipo_cuenta, e.cuenta && `N.º ${e.cuenta}`].filter(Boolean).join(' ') }],
    [{ titulo: 'Banco', texto: `${e.banco}${e.banco_direccion ? ` · ${e.banco_direccion}` : ''}` },
      { titulo: 'Código SWIFT', fuerte: e.swift || '—', texto: '' }],
    ...(e.banco_intermediario
      ? [[{ titulo: 'Intermediario', texto: e.banco_intermediario },
          { titulo: 'SWIFT / ABA intermediario', fuerte: codigoIntermediario || '—', texto: '' }] as FilaDatos]
      : []),
  ] : null;

  return {
    borrador,
    titulo: borrador ? 'BORRADOR DE PROFORMA' : 'FACTURA PROFORMA',
    numero: `N.º ${codigo ?? '—'}${c.version > 1 ? ` v${c.version}` : ''}`,
    clave: [
      { titulo: 'Fecha de emisión', valor: fechaEmision(emision), detalle: [e.ciudad || e.lugar_emision, e.pais].filter(Boolean).join(', ') || null },
      { titulo: 'Incoterms® 2020', valor: `${c.incoterm} ${c.lugar?.nombre ?? ''}`.trim(), detalle: maritima ? `Embarque en ${puerto || '—'}` : null },
      { titulo: 'Oferta válida hasta', valor: formatoFecha(c.vence_el ?? venceBorrador!), detalle: cortada || cortadaBorrador ? 'Fin del plazo de despacho' : `Despacho ${plazoCorto(c.despacho_desde, c.despacho_hasta)}` },
      { titulo: 'Total a pagar', valor: `${moneda} ${cifra(total)}`, detalle: `${cifra(datos.toneladas)} TM${textoSacos}`, destacado: true },
    ],
    partes: [
      {
        titulo: 'Exportador · Vendedor',
        nombre: e.razon_social || e.titular || '',
        lineas: [
          [e.razon_social && e.titular ? e.titular : null, e.nit ? `NIT ${e.nit}${e.matricula && e.matricula !== e.nit ? ` · Matrícula ${e.matricula}` : ''}` : null].filter(Boolean).join(' · '),
          [e.direccion, e.ciudad, e.pais].filter(Boolean).join(', '),
        ].filter(Boolean),
        nota: [e.telefono && `Tel. ${e.telefono}`, e.correo].filter(Boolean).join(' · ') || null,
      },
      {
        titulo: 'Importador · Comprador',
        nombre: c.cliente?.razon_social ?? '',
        lineas: [
          c.cliente?.nit_ruc ? documentoConNumero(c.cliente.pais, c.cliente.nit_ruc) : '',
          [c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(', '),
        ].filter(Boolean),
        nota: c.contacto ? `Atención: ${c.contacto}` : null,
      },
    ],
    moneda,
    filas,
    totalProductos: `Total · ${lineas.length} ${lineas.length === 1 ? 'producto' : 'productos'}${textoSacos}`,
    totalToneladas: cifra(datos.toneladas),
    total: cifra(total),
    son: `${montoEnLetras(total, c.moneda)}.`,
    entrega,
    pago: pagoFilas,
    pagoTexto: pago.texto,
    validez,
    banco,
    firma: { nombre: e.firmante ?? e.titular ?? '', cargo: (e.cargo ?? '').toUpperCase() },
    pie: [
      e.razon_social, e.nit && `NIT ${e.nit}`, `Proforma ${codigo ? `N.º ${anexoDe}` : 'borrador'}`,
      borrador ? 'Borrador generado por el panel' : `Emitida el ${fechaLarga(c.emitida_en!)}`,
      anexos.length ? `Adjunto: ${anexos.length === 1 ? 'ficha técnica' : 'fichas técnicas'} ${anexos.map((a) => `${a.ficha.codigo} v${a.ficha.version}`).join(', ')}` : null,
    ].filter(Boolean).join(' · '),
    anexoDe,
  };
}

/**
 * D3 · Texto de entrega para el mensaje de WhatsApp, tomado de las mismas filas que imprime la proforma:
 * «Entrega: CFR Buenaventura, Colombia (Incoterms® 2020) · Puerto de embarque: Arica, Chile · Plazo de despacho: Del … al ….»
 */
export function textoEntregaMensaje(p: Pick<ContenidoProforma, 'entrega'>): string {
  const datos = p.entrega.flat();
  const regla = datos.find((d) => d.titulo === 'Incoterms® 2020');
  const partes: string[] = [];
  if (regla?.fuerte) partes.push(`Entrega: ${regla.fuerte} (Incoterms® 2020)`);
  for (const titulo of ['Puerto de embarque', 'Plazo de despacho']) {
    const d = datos.find((x) => x.titulo === titulo);
    if (d?.texto && d.texto !== '—') partes.push(`${titulo}: ${d.texto}`);
  }
  return partes.length ? `${partes.join(' · ')}.` : '';
}

/**
 * E9 · Detalle del mensaje de WhatsApp de la proforma, una idea por línea: productos con sus toneladas,
 * Incoterm y lugar, puerto de embarque (reglas marítimas) y plazo de despacho. El total y la validez van
 * en el saludo del mensaje («… por USD 1.000,00, válida hasta el …»). Une el texto de entrega de D3.
 */
export function detalleMensajeProforma(p: Pick<ContenidoProforma, 'filas' | 'entrega' | 'totalToneladas'> & Partial<Pick<ContenidoProforma, 'pagoTexto'>>): string[] {
  const lineas: string[] = [];
  if (p.filas.length === 1) {
    lineas.push(`Producto: ${p.filas[0]!.nombre}, ${p.filas[0]!.toneladas} TM`);
  } else if (p.filas.length > 1) {
    lineas.push(`Productos: ${p.filas.map((f) => `${f.nombre}, ${f.toneladas} TM`).join('; ')} (total ${p.totalToneladas} TM)`);
  }
  const datos = p.entrega.flat();
  const regla = datos.find((d) => d.titulo === 'Incoterms® 2020');
  if (regla?.fuerte) lineas.push(`Entrega: ${regla.fuerte} (Incoterms® 2020)`);
  for (const titulo of ['Puerto de embarque', 'Plazo de despacho']) {
    const d = datos.find((x) => x.titulo === titulo);
    if (d?.texto && d.texto !== '—') lineas.push(`${titulo}: ${d.texto.replace(/\.$/, '')}`);
  }
  // F5 · El pago con el mismo texto de la proforma.
  if (p.pagoTexto) lineas.push(`Pago: ${p.pagoTexto.replace(/\.$/, '')}`);
  return lineas;
}
