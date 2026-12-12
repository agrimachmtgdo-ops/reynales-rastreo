/** Textos de la proforma y el contrato que dependen del Incoterm y del lugar (Incoterms® 2020). */

import { nombrePais } from './paises.ts';
const GENTILICIO: Record<string, string> = { BO: 'boliviano', PE: 'peruano', CL: 'chileno', AR: 'argentino', BR: 'brasileño', PY: 'paraguayo' };

export const DOCUMENTOS_ENTREGA_DEFECTO =
  'Factura comercial, certificado de origen, certificado fitosanitario, lista de empaque y certificado de análisis (COA) por lote.';

/**
 * I5 · Documentos que se entregan según la regla: sobre la lista base de la empresa, agrega el conocimiento de
 * embarque (B/L) en FAS, FOB, CFR y CIF, y la póliza o certificado de seguro en CIF y CIP. No repite lo que la
 * lista ya trae. «Factura comercial, certificado de origen y lista de empaque.» → «…, lista de empaque y
 * conocimiento de embarque (B/L).».
 */
export function documentosEntrega(base: string | null | undefined, incoterm: string): string {
  const lista = (base?.trim() || DOCUMENTOS_ENTREGA_DEFECTO).replace(/\.\s*$/, '');
  const r = incoterm.toUpperCase();
  const extra: string[] = [];
  if (['FAS', 'FOB', 'CFR', 'CIF'].includes(r) && !/conocimiento de embarque|\bB\/L\b|bill of lading/i.test(lista)) extra.push('conocimiento de embarque (B/L)');
  if (['CIF', 'CIP'].includes(r) && !/p[óo]liza|certificado de seguro/i.test(lista)) extra.push('póliza o certificado de seguro');
  if (!extra.length) return `${lista}.`;
  // La lista se escribe «a, b y c»: el «y» pasa al último documento agregado.
  const items = lista.split(/,\s*/);
  const ultimo = items.pop()!;
  const partes = items.length ? ultimo.split(/\s+y\s+/) : [ultimo];
  const todos = [...items, ...(partes.length === 2 && items.length ? partes : [ultimo]), ...extra];
  return `${todos.slice(0, -1).join(', ')} y ${todos[todos.length - 1]}.`;
}

/**
 * E4 · Documentos de exportación que el vendedor envía tras cada despacho, según la regla (cláusula «Entrega de
 * documentos» del contrato). Terrestres: CRT y MIC/DTA cuando el vendedor contrata el transporte (CPT, CIP, DAP, DPU,
 * DDP). Marítimas (FAS, FOB, CFR, CIF): los de la carretera hasta el puerto de embarque y el conocimiento de embarque
 * (B/L). En EXW el despacho de exportación (DEX) es del comprador; en FCA el transporte lo contrata el comprador.
 * CIP y CIF suman la póliza o el certificado de seguro.
 */
export function documentosExportacionVendedor(incoterm: string, puerto?: string | null): string {
  const r = incoterm.toUpperCase();
  const seguro = ['CIP', 'CIF'].includes(r) ? ', la póliza o el certificado de seguro' : '';
  if (r === 'EXW') return 'factura comercial y certificados (el despacho de exportación y el DEX corren por cuenta del comprador)';
  if (r === 'FCA') return 'factura comercial, certificados y DEX (el transporte principal lo contrata el comprador)';
  if (['FAS', 'FOB', 'CFR', 'CIF'].includes(r)) {
    return `factura comercial, certificados, DEX, CRT y MIC/DTA del tramo por carretera hasta ${puerto?.trim() || 'el puerto de embarque'}${seguro} y el conocimiento de embarque (B/L)`;
  }
  return `factura comercial, certificados, DEX${seguro}, CRT y MIC/DTA`;
}

/**
 * E4 · Cláusula «Entrega de documentos» de la plantilla con la lista de documentos de la regla. Solo cambia la lista
 * que sigue a «documentos de exportación a su cargo:» (hasta el punto); plazos y demás texto quedan como los escribió
 * la plantilla. Si la plantilla no tiene esa frase, el texto queda igual.
 */
export function entregaDocumentosPorRegla(texto: string, incoterm: string, puerto?: string | null): string {
  return texto.replace(/(documentos de exportación a su cargo:\s*)[^.]*\./i, (_m, ini: string) => `${ini}${documentosExportacionVendedor(incoterm, puerto)}.`);
}

/** Incoterms en los que el comprador recoge la carga (solo ahí aplica el recargo por retraso en el recojo). */
export const recogeElComprador = (incoterm: string) => ['EXW', 'FCA'].includes(incoterm.toUpperCase());

/**
 * Lugar sin ambigüedad: «Desaguadero, lado boliviano (Bolivia)» para un paso de frontera;
 * «Puno, Perú» para un destino. Toma el nombre, la ciudad, el país y el tipo de Ubicaciones.
 */
/** Sin tildes ni mayúsculas, para comparar nombres. */
const plano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim();

/**
 * D2 · Quita el país del final del nombre si ya lo trae («Buenaventura - Colombia», «Arica, Chile», «Puno (Perú)»),
 * para no repetirlo: el país se agrega una sola vez al final.
 */
export function sinPaisAlFinal(nombre: string, pais: string): string {
  if (!pais) return nombre.trim();
  const p = plano(pais);
  const m = nombre.match(/^(.*?)[\s]*(?:[-–—,·/]\s*|\(\s*)([^-–—,·/()]+?)\s*\)?\s*$/);
  if (m && plano(m[2]!) === p && m[1]!.trim()) return m[1]!.trim();
  return nombre.trim();
}

export function lugarCompleto(l: { nombre: string; ciudad: string | null; pais: string | null; tipo?: string | null } | null | undefined): string {
  if (!l) return '';
  const pais = (l.pais ?? '').toUpperCase();
  const nombreDelPais = nombrePais(pais) || l.pais || '';
  const nombre = sinPaisAlFinal(l.nombre, nombreDelPais);
  if (l.tipo === 'frontera' && pais) {
    // «Paso fronterizo Desaguadero» → «Desaguadero»; el lado es el país donde está el punto.
    const base = l.ciudad?.trim() || nombre.replace(/^paso\s+fronteriz[oa]\s+/i, '').trim();
    if (/puerto/i.test(l.nombre)) return [nombre, nombreDelPais].filter(Boolean).join(', ');
    return `${base}, lado ${GENTILICIO[pais] ?? pais} (${nombreDelPais})`;
  }
  const ciudad = l.ciudad && !plano(nombre).includes(plano(l.ciudad)) && plano(l.ciudad) !== plano(nombreDelPais) ? l.ciudad : null;
  return [nombre, ciudad, nombreDelPais].filter(Boolean).join(', ');
}

/** Las 11 reglas Incoterms® 2020. */
export const REGLAS_INCOTERMS = ['EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF'] as const;

/** Reglas solo para transporte marítimo o fluvial: se nombra el puerto de embarque. */
export const REGLAS_MARITIMAS = ['FAS', 'FOB', 'CFR', 'CIF'];
export const esReglaMaritima = (incoterm: string) => REGLAS_MARITIMAS.includes(incoterm.toUpperCase());

/** Datos de la frase de entrega y riesgo. */
export interface DatosRiesgo {
  /** Lugar nombrado tras el Incoterm («Buenaventura, Colombia»). */
  lugar: string;
  /** Dónde carga el vendedor («la planta de Yacuiba»): entrega al primer transportista en CPT y CIP, retiro en EXW. */
  carga: string;
  /** Puerto de embarque («Arica, Chile»). En FAS y FOB, si falta, es el mismo lugar nombrado. */
  puertoEmbarque?: string | null;
  /** FCA: el lugar nombrado es una planta del vendedor (carga el transporte del comprador). */
  lugarEsPlanta?: boolean;
}

/** Quién contrata y paga el transporte principal, quién hace cada despacho y el seguro, según Incoterms® 2020 (ICC). */
export function resumenIncoterm(incoterm: string): { flete: 'vendedor' | 'comprador'; exportacion: 'vendedor' | 'comprador'; importacion: 'vendedor' | 'comprador'; seguro: string | null } | null {
  const r = incoterm.toUpperCase();
  if (!(REGLAS_INCOTERMS as readonly string[]).includes(r)) return null;
  return {
    flete: ['CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF'].includes(r) ? 'vendedor' : 'comprador',
    exportacion: r === 'EXW' ? 'comprador' : 'vendedor',
    importacion: r === 'DDP' ? 'vendedor' : 'comprador',
    seguro: r === 'CIF' ? SEGURO_CIF : r === 'CIP' ? SEGURO_CIP : null,
  };
}

/** I3 · En CIF y CIP el seguro es del vendedor (fijo); en las demás reglas se elige y se propone «comprador». */
export const seguroFijo = (incoterm: string): 'vendedor' | null => (['CIF', 'CIP'].includes(incoterm.toUpperCase()) ? 'vendedor' : null);

/**
 * I3 · Texto del seguro en la proforma. CIF y CIP: del vendedor, con la cobertura que exige la regla.
 * CFR y FOB: agrega hasta dónde asume el riesgo el vendedor (a bordo en el puerto de embarque).
 * `nombre` es el texto del valor elegido («Por cuenta del comprador»).
 */
export function textoSeguro(incoterm: string, nombre: string, puertoEmbarque?: string | null): string {
  const r = incoterm.toUpperCase();
  if (r === 'CIF') return `Por cuenta del vendedor: seguro a favor del comprador con ${SEGURO_CIF}.`;
  if (r === 'CIP') return `Por cuenta del vendedor: seguro a favor del comprador con ${SEGURO_CIP}.`;
  if (r === 'CFR' || r === 'FOB') return `${nombre}. El vendedor asume el riesgo hasta que la mercadería queda a bordo en ${puertoEmbarque || 'el puerto de embarque'}.`;
  return nombre;
}

/** Cobertura mínima de seguro que exige Incoterms® 2020 al vendedor. */
export const SEGURO_CIF = 'cobertura mínima de las Cláusulas C del Instituto (Institute Cargo Clauses), por el 110 % del valor del contrato';
export const SEGURO_CIP = 'cobertura de las Cláusulas A del Instituto (Institute Cargo Clauses), por el 110 % del valor del contrato';

const ADUANA: Record<string, string> = {
  EXW: 'El comprador hace el despacho de exportación y el de importación.',
  DDP: 'El vendedor hace el despacho de exportación y el de importación.',
};
const aduana = (r: string) => ADUANA[r] ?? 'El vendedor hace el despacho de exportación y el comprador el de importación.';

/**
 * Entrega, transporte principal, paso del riesgo y despachos de aduana, en frases para la proforma y el
 * contrato (Incoterms® 2020 de la ICC). En FAS, FOB, CFR y CIF nombra el puerto de embarque.
 */
export function textoRiesgo(incoterm: string, datos: DatosRiesgo): string {
  const r = incoterm.toUpperCase();
  const l = datos.lugar || 'el lugar convenido';
  const carga = datos.carga || 'el lugar de carga';
  const puerto = datos.puertoEmbarque || (['FAS', 'FOB'].includes(r) ? datos.lugar : '') || 'el puerto de embarque';
  let t: string;
  switch (r) {
    case 'EXW': t = `El vendedor pone la mercadería a disposición del comprador en ${carga}, sin cargarla en el vehículo que la recoge. El comprador contrata y paga todo el transporte. El riesgo pasa al comprador cuando la mercadería queda a su disposición en ${carga}.`; break;
    case 'FCA': t = datos.lugarEsPlanta
      ? `El vendedor entrega la mercadería cargada en el medio de transporte del comprador en ${l}. El comprador contrata y paga el transporte principal. El riesgo pasa al comprador cuando termina la carga en ${l}.`
      : `El vendedor lleva la mercadería en su propio vehículo hasta ${l} y la pone a disposición del transportista designado por el comprador, lista para descargar. El comprador contrata y paga el transporte principal desde ${l}. El riesgo pasa al comprador en ese momento.`; break;
    case 'CPT': t = `El vendedor contrata y paga el transporte hasta ${l}. El riesgo pasa al comprador cuando el vendedor entrega la mercadería al primer transportista en ${carga}.`; break;
    case 'CIP': t = `El vendedor contrata y paga el transporte hasta ${l} y un seguro a favor del comprador con ${SEGURO_CIP}. El riesgo pasa al comprador cuando el vendedor entrega la mercadería al primer transportista en ${carga}.`; break;
    case 'DAP': t = `El vendedor contrata y paga el transporte hasta ${l}. El riesgo pasa al comprador cuando la mercadería queda a su disposición en ${l}, sobre el medio de transporte de llegada y lista para descargar; la descarga es del comprador.`; break;
    case 'DPU': t = `El vendedor contrata y paga el transporte hasta ${l} y descarga allí la mercadería. El riesgo pasa al comprador cuando la mercadería, ya descargada, queda a su disposición en ${l}.`; break;
    case 'DDP': t = `El vendedor contrata y paga el transporte hasta ${l} y paga los derechos e impuestos de importación. El riesgo pasa al comprador cuando la mercadería queda a su disposición en ${l}, sobre el medio de transporte de llegada y lista para descargar; la descarga es del comprador.`; break;
    case 'FAS': t = `El vendedor entrega la mercadería al costado del buque designado por el comprador en ${puerto}. El comprador contrata y paga el flete marítimo. El riesgo pasa al comprador cuando la mercadería queda al costado del buque en ${puerto}.`; break;
    case 'FOB': t = `El vendedor entrega la mercadería a bordo del buque designado por el comprador en ${puerto}. El comprador contrata y paga el flete marítimo. El riesgo pasa al comprador cuando la mercadería queda a bordo en ${puerto}.`; break;
    case 'CFR': t = `El vendedor entrega la mercadería a bordo del buque en ${puerto}, y contrata y paga el flete marítimo hasta ${l}. El riesgo pasa al comprador cuando la mercadería queda a bordo en ${puerto}.`; break;
    case 'CIF': t = `El vendedor entrega la mercadería a bordo del buque en ${puerto}, y contrata y paga el flete marítimo hasta ${l} y un seguro a favor del comprador con ${SEGURO_CIF}. El riesgo pasa al comprador cuando la mercadería queda a bordo en ${puerto}.`; break;
    default: return '';
  }
  return `${t} ${aduana(r)}`;
}

/**
 * Proforma con menos texto (pedido de Ronald 2026-12-12): la regla y un detalle corto (nombre de la regla y dónde pasa
 * el riesgo). El texto completo (textoRiesgo) sigue en el contrato.
 */
export function detalleCortoIncoterm(incoterm: string, datos: DatosRiesgo): string {
  const r = incoterm.toUpperCase();
  const l = datos.lugar || 'el lugar convenido';
  const carga = datos.carga || 'el lugar de carga';
  const puerto = datos.puertoEmbarque || (['FAS', 'FOB'].includes(r) ? datos.lugar : '') || 'el puerto de embarque';
  switch (r) {
    case 'EXW': return `En fábrica. El riesgo pasa al comprador en ${carga}.`;
    case 'FCA': return `Franco transportista. El riesgo pasa al comprador al entregar en ${l}.`;
    case 'CPT': return `Transporte pagado hasta ${l}. El riesgo pasa al comprador al entregar al primer transportista.`;
    case 'CIP': return `Transporte y seguro pagados hasta ${l}. El riesgo pasa al comprador al entregar al primer transportista.`;
    case 'DAP': return `Entregada en ${l}, lista para descargar.`;
    case 'DPU': return `Entregada y descargada en ${l}.`;
    case 'DDP': return `Entregada en ${l}, con derechos de importación pagados.`;
    case 'FAS': return `Libre al costado del buque en ${puerto}.`;
    case 'FOB': return `Libre a bordo en ${puerto}.`;
    case 'CFR': return `Costo y flete. El riesgo pasa al comprador a bordo en ${puerto}.`;
    case 'CIF': return `Costo, seguro y flete. El riesgo pasa al comprador a bordo en ${puerto}.`;
    default: return '';
  }
}

/**
 * I7 · Embarques parciales: «Embarques parciales: permitidos (hasta 3 embarques).» o «…: no permitidos.».
 * Sin dato (cotizaciones anteriores a I7) dice lo que decía la proforma: «Embarques parciales permitidos.».
 */
export function textoEmbarquesParciales(permitidos: boolean | null | undefined, detalle?: string | null): string {
  if (permitidos == null) return 'Embarques parciales permitidos.';
  const d = detalle?.trim();
  return `Embarques parciales: ${permitidos ? 'permitidos' : 'no permitidos'}${d ? ` (${d})` : ''}.`;
}

/** «Cantidad exacta, sin tolerancia» o «± 5 % sobre la cantidad, a precio de contrato». */
export function textoTolerancia(tol: number | null): string {
  if (tol == null || tol === 0) return 'Cantidad exacta, sin tolerancia.';
  return `± ${tol.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} % sobre la cantidad, a precio de contrato.`;
}

/** Sacos según el envase («Sacos de 50 kg» y 290 TM → 5.800); null si el envase no dice kg. */
export function cantidadSacos(presentacion: string | null | undefined, toneladas: number): number | null {
  const kg = presentacion?.match(/(\d+(?:[.,]\d+)?)\s*kg/i)?.[1];
  if (!kg) return null;
  const n = Number(kg.replace(',', '.'));
  return n > 0 ? Math.round((toneladas * 1000) / n) : null;
}

/** «Planta <razón social del exportador>, Yacuiba, Tarija, Bolivia». */
export function lugarCarga(e: Record<string, string>): string {
  return [e.razon_social ? `Planta ${e.razon_social}` : 'Planta', e.ciudad || e.lugar_emision, e.pais || 'Bolivia'].filter(Boolean).join(', ');
}

/** Ubicación tal como la traen la proforma y el contrato. */
type Ubicacion = { nombre: string; ciudad: string | null; pais: string | null; tipo?: string | null } | null | undefined;

/**
 * I6 · Lugar de carga de la cotización para la proforma y el contrato. Planta: «Planta <razón social>, Yacuiba,
 * Bolivia»; otro lugar: «Almacén Santa Cruz, Santa Cruz de la Sierra, Bolivia». Sin lugar (cotizaciones anteriores), el de Configuración.
 */
export function textoLugarCarga(l: Ubicacion, e: Record<string, string>): string {
  if (!l) return lugarCarga(e);
  if (l.tipo !== 'fabrica') return lugarCompleto(l);
  const pais = (l.pais ?? '').toUpperCase();
  return [e.razon_social ? `Planta ${e.razon_social}` : 'Planta', l.ciudad?.trim() || l.nombre.replace(/^planta\s+/i, '').trim(), nombrePais(pais) || l.pais]
    .filter(Boolean).join(', ');
}

/** I6 · Lugar de carga para la frase del riesgo: «la planta de Monteagudo» o el lugar completo; sin lugar, el de Configuración. */
export function cargaCorta(l: Ubicacion, e: Record<string, string>): string {
  if (!l) return plantaCorta(e);
  if (l.tipo === 'fabrica') return `la planta de ${(l.ciudad?.split(',')[0] || l.nombre.replace(/^planta\s+/i, '')).trim()}`;
  return lugarCompleto(l);
}

/** «la planta de Yacuiba», para la frase del riesgo. */
export function plantaCorta(e: Record<string, string>): string {
  return `la planta de ${(e.lugar_emision || e.ciudad?.split(',')[0] || 'Yacuiba').trim()}`;
}
