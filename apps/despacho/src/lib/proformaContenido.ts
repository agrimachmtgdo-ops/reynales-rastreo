import { documentoConNumero } from '@/lib/paises';
import { nandina } from '@/componentes/HojaFicha';
import { formatoFecha } from '@/lib/pedidos';
import { nombreMedio, nombreSeguro, textoPago } from '@/lib/comercial';
import { codigoCotizacion } from '@/lib/cotizaciones';
import { fechaLarga, fichasDeLineas, montoEnLetras, nombreLinea, nombrePais, toleranciaLineas, type cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { cantidadSacos, cargaCorta, documentosEntrega, esReglaMaritima, lugarCompleto, recogeElComprador, textoEmbarquesParciales, textoLugarCarga, textoRiesgo, textoSeguro, textoTolerancia } from '@/lib/incoterms';

/**
 * I8 · Contenido de la proforma en una sola hoja carta. Lo usan el PDF (lib/pdf/ProformaPdf.tsx) y la página
 * imprimible (/pedidos/cotizaciones/[id]/proforma), para que ambos muestren exactamente lo mismo.
 * Orden de la hoja: encabezado con logo y número, banda de datos clave, exportador e importador, productos,
 * condiciones de entrega y de pago en dos columnas, datos bancarios y firma. Las fichas técnicas van como anexo aparte.
 */

export type DatosProforma = NonNullable<Awaited<ReturnType<typeof cargarCotizacionImpresa>>>;

export interface Dato { titulo: string; texto: string }
export interface DatoClave { titulo: string; valor: string; detalle: string | null; destacado?: boolean }
export interface Parte { titulo: string; nombre: string; lineas: string[] }
export interface FilaProducto {
  id: string; orden: number; nandina: string; nombre: string; descuento: string | null;
  envase: string; sacos: string | null; toneladas: string; unitario: string; subtotal: string;
}

export interface ContenidoProforma {
  borrador: boolean;
  titulo: string;
  nit: string | null;
  numero: string;
  /** Encabezado y banda: los datos clave de un vistazo (fecha, Incoterm con puerto de embarque, validez y total). */
  clave: DatoClave[];
  partes: [Parte, Parte];
  moneda: string;
  filas: FilaProducto[];
  totalProductos: string;
  totalToneladas: string;
  total: string;
  son: string;
  entrega: Dato[];
  pago: Dato[];
  /** Datos para el pago por transferencia (null si el medio no es transferencia o falta el banco). */
  banco: Dato[] | null;
  firma: { nombre: string; cargo: string };
  pie: { emision: string; adjunto: string };
  /** Código para el pie de las fichas anexas («143/26» o «143/26 v2»). */
  anexoDe: string | null;
}

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });

/** Arma los textos de la proforma. «hoy» solo se usa en borradores (todavía sin fecha de emisión). */
export function contenidoProforma(datos: DatosProforma, hoy: string = new Date().toISOString()): ContenidoProforma {
  const { c, lineas, exportador: e } = datos;
  const borrador = !c.emitida_en;
  const codigo = codigoCotizacion(c, false);
  const anexoDe = codigo ? `${codigo}${c.version > 1 ? ` v${c.version}` : ''}` : null;
  const moneda = c.moneda === 'USD' ? 'USD' : 'Bs';
  const total = Math.round(datos.total * 100) / 100;
  const pago = textoPago(c);
  const lugar = lugarCompleto(c.lugar);
  const maritima = esReglaMaritima(c.incoterm);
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

  const anexos = fichasDeLineas(lineas);
  const sinFicha = lineas.filter((l) => !l.ficha);
  const calidad = anexos.length === 0 ? 'Según especificación acordada entre las partes.'
    : `Según ${anexos.length === 1 ? 'ficha técnica adjunta' : 'fichas técnicas adjuntas'} ${anexos.map((a) => `${a.ficha.codigo}, versión ${a.ficha.version}`).join('; ')}.`
      + (sinFicha.length > 0 ? ` ${sinFicha.map(nombreLinea).join(', ')}: según especificación acordada entre las partes.` : '');

  const entrega: Dato[] = [
    { titulo: 'Condiciones de venta', texto: `${c.incoterm} ${lugar} — Incoterms® 2020. ${textoRiesgo(c.incoterm, { lugar, carga: cargaCorta(c.carga, e), lugarEsPlanta: c.lugar?.tipo === 'fabrica', puertoEmbarque: puerto || null })}` },
    { titulo: 'Lugar de carga', texto: textoLugarCarga(c.carga, e) },
    ...(maritima ? [{ titulo: 'Puerto de embarque', texto: puerto || '—' }] : []),
    { titulo: 'Plazo de despacho', texto: `${c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}`}. ${textoEmbarquesParciales(c.embarques_parciales, c.embarques_parciales_detalle)}` },
    { titulo: 'Cantidad', texto: toleranciaLineas(lineas, textoTolerancia) },
    { titulo: 'Seguro', texto: textoSeguro(c.incoterm, nombreSeguro(c.seguro), puerto || null) },
    // Los documentos son parte de la entrega (Incoterms® 2020, A6 y A8 del vendedor).
    { titulo: 'Documentos que se entregan', texto: documentosEntrega(e.documentos_entrega, c.incoterm) },
  ];
  const pagoDatos: Dato[] = [
    { titulo: 'Términos de pago', texto: `${pago.principal}${pago.detalle ? ` · ${pago.detalle}` : ''}` },
    { titulo: 'Medio de pago', texto: nombreMedio(c.medio_pago) },
    ...(c.recargo_pct_semana != null && recogeElComprador(c.incoterm)
      ? [{ titulo: 'Retraso en el recojo', texto: `Recargo de ${cifra(Number(c.recargo_pct_semana), 1)} % del valor por semana de retraso del comprador, hasta un máximo de ${cifra(Number(c.recargo_tope_pct ?? 0), 1)} %.` }]
      : []),
    { titulo: 'Calidad', texto: calidad },
  ];
  const banco: Dato[] | null = c.medio_pago === 'transferencia' && e.banco ? [
    { titulo: 'Beneficiario', texto: e.titular ?? e.razon_social ?? '' },
    { titulo: 'Banco', texto: `${e.banco}${e.banco_direccion ? ` · ${e.banco_direccion}` : ''}` },
    { titulo: 'Cuenta', texto: `${[e.tipo_cuenta, e.cuenta && `N.º ${e.cuenta}`].filter(Boolean).join(' ')}${e.swift ? ` · SWIFT ${e.swift}` : ''}` },
    ...(e.banco_intermediario
      ? [{ titulo: 'Banco intermediario', texto: `${e.banco_intermediario}${e.swift_intermediario ? ` · SWIFT ${e.swift_intermediario}` : ''}${e.aba_intermediario ? ` · ABA ${e.aba_intermediario}` : ''}` }]
      : []),
  ] : null;

  return {
    borrador,
    titulo: borrador ? 'BORRADOR DE PROFORMA' : 'FACTURA PROFORMA',
    nit: e.nit || null,
    numero: `N.º ${codigo ?? '—'}${c.version > 1 ? ` v${c.version}` : ''}`,
    clave: [
      { titulo: 'Fecha', valor: fechaLarga(emision), detalle: e.lugar_emision || null },
      { titulo: 'Incoterms® 2020', valor: `${c.incoterm} ${lugar}`.trim(), detalle: maritima ? `Embarque: ${puerto || '—'}` : null },
      { titulo: 'Validez', valor: `${c.validez_dias} ${c.validez_dias === 1 ? 'día hábil' : 'días hábiles'}`, detalle: c.vence_el ? `Hasta el ${formatoFecha(c.vence_el)}` : 'Desde su emisión' },
      { titulo: 'Total', valor: `${moneda} ${cifra(total)}`, detalle: `${cifra(datos.toneladas)} TM`, destacado: true },
    ],
    partes: [
      {
        titulo: 'Exportador',
        nombre: [e.titular, e.razon_social].filter(Boolean).join(' · '),
        lineas: [
          e.nit ? `NIT ${e.nit}${e.matricula && e.matricula !== e.nit ? ` · Matrícula ${e.matricula}` : ''}` : '',
          [e.direccion, e.ciudad, e.pais].filter(Boolean).join(', '),
          [e.telefono && `Tel. ${e.telefono}`, e.correo].filter(Boolean).join(' · '),
        ].filter(Boolean),
      },
      {
        titulo: 'Importador',
        nombre: c.cliente?.razon_social ?? '',
        lineas: [
          c.cliente?.nit_ruc ? documentoConNumero(c.cliente.pais, c.cliente.nit_ruc) : '',
          [c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(', '),
          c.contacto ? `Atención: ${c.contacto}` : '',
        ].filter(Boolean),
      },
    ],
    moneda,
    filas,
    totalProductos: `Total · ${lineas.length} ${lineas.length === 1 ? 'producto' : 'productos'}${sacos != null ? ` · ${sacos.toLocaleString('es-BO')} sacos` : ''}`,
    totalToneladas: `TM ${cifra(datos.toneladas)}`,
    total: `TOTAL ${moneda} ${cifra(total)}`,
    son: `Son: ${montoEnLetras(total, c.moneda)}.`,
    entrega,
    pago: pagoDatos,
    banco,
    firma: { nombre: e.firmante ?? e.titular ?? '', cargo: (e.cargo ?? '').toUpperCase() },
    pie: {
      emision: borrador ? 'Borrador generado por el panel' : `Emitida el ${fechaLarga(c.emitida_en!)}`,
      adjunto: anexos.length ? `Adjunto: ${anexos.length === 1 ? 'Ficha técnica' : 'Fichas técnicas'} ${anexos.map((a) => `${a.ficha.codigo} v${a.ficha.version}`).join(', ')}` : '',
    },
    anexoDe,
  };
}
