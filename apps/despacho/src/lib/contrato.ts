import { documentoConNumero } from '@/lib/paises';
import { nandina } from '@/componentes/HojaFicha';
import { formatoFecha } from '@/lib/pedidos';
import { condicionesPago, nombreMedio, nombreSeguro } from '@/lib/comercial';
import { codigoCotizacion } from '@/lib/cotizaciones';
import type { cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { fechaLarga, fichasDeLineas, montoEnLetras, nombreLinea, nombrePais, toleranciaLineas } from '@/lib/cotizacionesImpresion';
import {
  cantidadSacos, cargaCorta, documentosEntrega, entregaDocumentosPorRegla, esReglaMaritima, lugarCompleto, textoEmbarquesParciales, textoLugarCarga,
  recogeElComprador, textoRiesgo, textoTolerancia,
} from '@/lib/incoterms';

/**
 * W5a · Contenido del contrato de compraventa armado desde la proforma y la plantilla de cláusulas.
 * Al emitirlo se congela tal cual en la base (contratos.contenido) y su huella SHA-256 la calcula la base:
 * el PDF y la página imprimible se dibujan desde este contenido, así nunca cambian después de emitido.
 */

export type DatosContrato = NonNullable<Awaited<ReturnType<typeof cargarCotizacionImpresa>>>;
export type PlantillaContrato = { version: number; estado: 'borrador' | 'vigente' | 'reemplazada'; clausulas: { titulo: string; texto: string }[] };

export interface ContenidoContrato {
  formato: 1;
  titulo: [string, string];
  lugar_fecha: string;
  numero: string;
  proforma: string;
  partes: { vendedor: string; comprador: string };
  destinatario: string;
  introduccion: string;
  clausulas: { titulo: string; texto: string }[];
  cierre: string;
  firmas: {
    vendedor: { nombre: string; cargo: string };
    comprador: { nombre: string; cargo: string };
  };
  pie: [string, string];
  plantilla: number | null;
  plantilla_borrador: boolean;
  /**
   * E12 · Lo que se usó para redactar el contrato. emitir_contrato lo compara con la cotización antes de congelarlo
   * (Incoterm, lugar, moneda, toneladas y precio neto de cada línea, toneladas y valor total). Los contratos
   * anteriores no lo tienen.
   */
  datos?: DatosComparados;
}

export interface DatosComparados {
  moneda: string;
  incoterm: string;
  lugar_id: string | null;
  toneladas: number;
  total: number;
  lineas: { id: string; toneladas: number; precio: number }[];
}

/** Cláusula de firma (W5a). Se agrega si la plantilla no trae una propia; el abogado la revisa antes de W5b. */
export const CLAUSULA_FIRMA = {
  titulo: 'Firma',
  texto: 'Las partes aceptan firmar este contrato por medios electrónicos: el vendedor con su firma registrada y el comprador con su firma manuscrita en pantalla, desde el enlace de un solo uso enviado por WhatsApp a su número registrado, o firmando en papel y enviando la imagen por el mismo medio. Ambas formas tienen el mismo valor que la firma en papel. La huella SHA-256 y el código QR de este documento permiten verificar que su contenido no fue alterado.',
};

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });
/** «Harina, Soya y Maíz». */
export const unir = (x: string[]) => (x.length <= 1 ? x.join('') : `${x.slice(0, -1).join(', ')} y ${x.at(-1)}`);

/** Arma el contrato completo (texto final de cada cláusula). Requiere una proforma emitida. */
export function armarContrato(datos: DatosContrato, plantilla: PlantillaContrato | null): ContenidoContrato {
  const { c, lineas, exportador: e } = datos;
  const codigo = codigoCotizacion(c, false) ?? '';
  const numero = c.numero != null && c.anio != null ? `${String(c.numero).padStart(3, '0')}/${String(c.anio % 100).padStart(2, '0')}` : '';
  const ton = datos.toneladas;
  const total = Math.round(datos.total * 100) / 100;
  const varios = lineas.length > 1;
  const simbolo = c.moneda === 'USD' ? 'US$' : 'Bs';
  // F5 · Texto único de pago (el mismo de la proforma).
  const pago = condicionesPago(c, { total, moneda: c.moneda, maritima: esReglaMaritima(c.incoterm) });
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
  const porProducto = (f: (l: (typeof filas)[number]) => string) => (varios ? filas.map((l) => `${l.orden}. ${l.nombre}: ${f(l)}`).join(' · ') : f(filas[0]!));
  const valores: Record<string, string> = {
    recargo_pct_semana: c.recargo_pct_semana != null ? cifra(Number(c.recargo_pct_semana), 1) : '—',
    recargo_tope_pct: c.recargo_tope_pct != null ? cifra(Number(c.recargo_tope_pct), 1) : '—',
    producto, incoterm: c.incoterm, cliente: c.cliente?.razon_social ?? '',
  };
  // El recargo por retraso en el recojo solo corre cuando el comprador recoge (EXW, FCA): si no, se quita esa frase.
  const sinRecargo = (t: string) => (recoge ? t : t.split(/(?<=\.)\s+/).filter((f) => !f.includes('{recargo_')).join(' '));
  const llenar = (t: string) => sinRecargo(t).replace(/\{(\w+)\}/g, (m, k: string) => valores[k] ?? m);
  const lugar = lugarCompleto(c.lugar);
  const puerto = esReglaMaritima(c.incoterm) ? lugarCompleto(c.puerto) : '';
  const deLaPlantilla = (plantilla?.clausulas ?? []).filter((x) => sinRecargo(x.texto).trim() !== '');
  const tiene = (t: string) => deLaPlantilla.some((x) => x.titulo.toLowerCase() === t);
  // E4 · Embarques parciales como en la proforma (I7): la frase fija de la plantilla toma el dato de la cotización.
  const embarques = textoEmbarquesParciales(c.embarques_parciales, c.embarques_parciales_detalle);
  const conEmbarques = (t: string) => t.replace(/Embarques parciales permitidos\./i, embarques);
  const plantillaNombraEmbarques = deLaPlantilla.some((x) => /embarques parciales/i.test(x.texto));
  const textoClausula = (x: { titulo: string; texto: string }) => {
    const t = conEmbarques(llenar(x.texto));
    const titulo = x.titulo.toLowerCase();
    if (titulo === 'características') return t.replace(/Según ficha técnica adjunta\.?/, caracteristicas);
    // E4 · «Entrega de documentos» según la regla: marítima con B/L; terrestre con CRT y MIC/DTA.
    if (titulo === 'entrega de documentos') return entregaDocumentosPorRegla(t, c.incoterm, puerto || null);
    return t;
  };
  // F5 · Si algo se paga por transferencia, se dice a qué cuenta (la de la proforma).
  const conTransferencia = [c.medio_pago, c.anticipo_medio, c.saldo_medio].includes('transferencia');
  const cuenta = conTransferencia ? ` Las transferencias van a la cuenta del vendedor${e.banco ? ` en ${e.banco}` : ''} indicada en la proforma N.º ${codigo}.` : '';
  const otroMedio = c.medio_pago === 'otro' ? ` Medio de pago: ${nombreMedio(c.medio_pago).toLowerCase()}.` : '';
  const seguro = c.seguro === 'comprador' && !['CIP', 'CIF', 'DAP', 'DPU', 'DDP'].includes(c.incoterm.toUpperCase())
    ? `${nombreSeguro(c.seguro)}, desde que el riesgo pasa a él según el término de venta.`
    : nombreSeguro(c.seguro);
  const fecha = c.aprobada_en ?? new Date().toISOString();
  const comprador = c.cliente?.razon_social ?? '';
  // La razón social del exportador es obligatoria en Configuración comercial (fijar_config_comercial).
  const vendedor = e.razon_social || '';

  const clausulas: { titulo: string; texto: string }[] = [
    { titulo: 'Comprador', texto: [comprador, documentoConNumero(c.cliente?.pais, c.cliente?.nit_ruc), c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(' · ') },
    { titulo: 'Vendedor', texto: [e.titular ? `${e.titular} (${vendedor})` : vendedor, e.nit && `NIT ${e.nit}`, e.ciudad, e.pais].filter(Boolean).join(' · ') },
    { titulo: varios ? 'Productos' : 'Producto', texto: porProducto((l) => `${varios ? '' : `${l.nombre}, `}origen Bolivia${l.producto?.partida_arancelaria ? ` · Posición arancelaria ${nandina(l.producto.partida_arancelaria)}` : ''}`) },
    ...(tiene('características') ? [] : [{ titulo: 'Características', texto: caracteristicas }]),
    { titulo: 'Envases', texto: porProducto((l) => `${l.envase ?? '—'}${l.sacos != null ? ` · ${l.sacos.toLocaleString('es-BO')} sacos` : ''}`) },
    { titulo: 'Cantidad', texto: `${varios ? `${porProducto((l) => `${cifra(l.toneladas)} TM`)} · Total ${cifra(ton)} TM. ` : `${cifra(ton)} TM · `}${toleranciaLineas(lineas, textoTolerancia)}` },
    { titulo: 'Término de venta', texto: `${c.incoterm} ${lugar}, Incoterms® 2020. ${textoRiesgo(c.incoterm, { lugar, carga: cargaCorta(c.carga, e), lugarEsPlanta: c.lugar?.tipo === 'fabrica', puertoEmbarque: puerto || null })}` },
    { titulo: 'Lugar de carga', texto: textoLugarCarga(c.carga, e) },
    ...(puerto ? [{ titulo: 'Puerto de embarque', texto: puerto }] : []),
    { titulo: 'Plazo de despacho', texto: c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}` },
    ...(plantillaNombraEmbarques ? [] : [{ titulo: 'Embarques parciales', texto: embarques.replace(/^Embarques parciales:?\s*/, '').replace(/^./, (x) => x.toUpperCase()) }]),
    { titulo: 'Precio y valor', texto: `${porProducto((l) => `${simbolo} ${cifra(l.neto)} por TM${varios ? ` (${simbolo} ${cifra(Math.round(l.subtotal * 100) / 100)})` : ''}`)} · Valor total ${simbolo} ${cifra(total)} (${montoEnLetras(total, c.moneda)})` },
    { titulo: 'Forma y condición de pago', texto: `${pago.texto}${otroMedio}${cuenta}` },
    { titulo: 'Seguro', texto: seguro },
    ...(tiene('documentos que se entregan') ? [] : [{ titulo: 'Documentos que se entregan', texto: documentosEntrega(e.documentos_entrega, c.incoterm) }]),
    ...deLaPlantilla.map((x) => ({ titulo: x.titulo, texto: textoClausula(x) })),
    ...(tiene('firma') ? [] : [CLAUSULA_FIRMA]),
  ];

  return {
    formato: 1,
    titulo: ['CONTRATO DE COMPRAVENTA INTERNACIONAL', `DE ${nombreCorto.toUpperCase()} N.º ${numero}`],
    lugar_fecha: `${e.lugar_emision ? `${e.lugar_emision}, ` : ''}${fechaLarga(fecha)}`,
    numero,
    proforma: `${codigo}${c.version > 1 ? ` v${c.version}` : ''}`,
    partes: { vendedor, comprador },
    destinatario: `Señores: ${[comprador, c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(' · ')}`,
    introduccion: `Conforme a nuestro cierre de negocio, confirmamos la venta de ${producto} según factura proforma N.º ${codigo}${c.version > 1 ? ` v${c.version}` : ''} de fecha ${c.emitida_en ? formatoFecha(c.emitida_en.slice(0, 10)) : ''}, conforme a Incoterms® 2020 y las siguientes condiciones:`,
    clausulas,
    cierre: 'En señal de conformidad, las partes firman el presente contrato.',
    firmas: {
      vendedor: { nombre: e.firmante ?? e.titular ?? vendedor, cargo: `${(e.cargo ?? '').toUpperCase()}${e.cargo ? ' · ' : ''}EL VENDEDOR` },
      comprador: { nombre: comprador, cargo: 'REPRESENTANTE LEGAL · EL COMPRADOR' },
    },
    pie: [
      `Generado desde la proforma N.º ${codigo}${plantilla ? ` · plantilla v${plantilla.version}` : ''}`,
      anexos.length ? `${anexos.length === 1 ? 'Anexo: ficha técnica' : 'Anexos: fichas técnicas'} ${anexos.map((a) => `${a.ficha.codigo} v${a.ficha.version}`).join(', ')}` : '',
    ],
    plantilla: plantilla?.version ?? null,
    plantilla_borrador: plantilla?.estado === 'borrador',
    datos: datosComparados(datos),
  };
}

/** E12 · Bloque «datos» del contrato: los mismos números con que se redactan las cláusulas. */
export function datosComparados(datos: DatosContrato): DatosComparados {
  const { c, lineas } = datos;
  return {
    moneda: c.moneda,
    incoterm: c.incoterm,
    lugar_id: c.lugar_id ?? null,
    toneladas: datos.toneladas,
    total: Math.round(datos.total * 100) / 100,
    lineas: lineas.map((l) => ({ id: l.id, toneladas: Number(l.toneladas), precio: l.neto })),
  };
}

/** Contrato emitido (tal como lo devuelve la base). */
export interface Contrato {
  id: string;
  cotizacion_id: string;
  numero: string;
  contenido: ContenidoContrato;
  huella: string;
  codigo: string;
  estado: 'generado' | 'firmado_reynales' | 'firmado' | 'anulado';
  firma_reynales_nombre: string | null;
  firma_reynales_cargo: string | null;
  firma_reynales_en: string | null;
  firma_reynales_modo: 'automatica' | 'pin' | null;
  /** W5b · firma del comprador (celular o papel). */
  firma_cliente_en?: string | null;
  firma_cliente_nombre?: string | null;
  firma_cliente_cargo?: string | null;
  firma_cliente_modo?: 'celular' | 'papel' | null;
  pdf_ruta: string | null;
  pdf_estado: string | null;
  pdf_bytes: number | null;
  generado_en: string;
}
export const COLUMNAS_CONTRATO = 'id, cotizacion_id, numero, contenido, huella, codigo, estado, firma_reynales_nombre, firma_reynales_cargo, firma_reynales_en, firma_reynales_modo, pdf_ruta, pdf_estado, pdf_bytes, generado_en';
/** Con W5b aplicada (la lectura cae a COLUMNAS_CONTRATO si todavía no está). */
export const COLUMNAS_CONTRATO_W5B = `${COLUMNAS_CONTRATO}, firma_cliente_en, firma_cliente_nombre, firma_cliente_cargo, firma_cliente_modo`;

export interface EventoContrato { id: number; tipo: string; detalle: Record<string, unknown>; en: string }

export { firmanteComprador, huellaCorta, lineaFirmante, nombreArchivoContrato } from './contratoArchivo';
