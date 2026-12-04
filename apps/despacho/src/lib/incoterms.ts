/** Textos de la proforma y el contrato que dependen del Incoterm y del lugar (Incoterms® 2020). */

const PAISES: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay' };
const GENTILICIO: Record<string, string> = { BO: 'boliviano', PE: 'peruano', CL: 'chileno', AR: 'argentino', BR: 'brasileño', PY: 'paraguayo' };

export const DOCUMENTOS_ENTREGA_DEFECTO =
  'Factura comercial, certificado de origen, certificado fitosanitario, lista de empaque y certificado de análisis (COA) por lote.';

/** Incoterms en los que el comprador recoge la carga (solo ahí aplica el recargo por retraso en el recojo). */
export const recogeElComprador = (incoterm: string) => ['EXW', 'FCA'].includes(incoterm.toUpperCase());

/**
 * Lugar sin ambigüedad: «Desaguadero, lado boliviano (Bolivia)» para un paso de frontera;
 * «Puno, Perú» para un destino. Toma el nombre, la ciudad, el país y el tipo de Ubicaciones.
 */
export function lugarCompleto(l: { nombre: string; ciudad: string | null; pais: string | null; tipo?: string | null } | null | undefined): string {
  if (!l) return '';
  const pais = (l.pais ?? '').toUpperCase();
  const nombrePais = PAISES[pais] ?? l.pais ?? '';
  if (l.tipo === 'frontera' && pais) {
    // «Paso fronterizo Desaguadero» → «Desaguadero»; el lado es el país donde está el punto.
    const base = l.ciudad?.trim() || l.nombre.replace(/^paso\s+fronteriz[oa]\s+/i, '').trim();
    if (/puerto/i.test(l.nombre)) return [l.nombre, nombrePais].filter(Boolean).join(', ');
    return `${base}, lado ${GENTILICIO[pais] ?? pais} (${nombrePais})`;
  }
  const ciudad = l.ciudad && !l.nombre.toLowerCase().includes(l.ciudad.toLowerCase()) ? l.ciudad : null;
  return [l.nombre, ciudad, nombrePais].filter(Boolean).join(', ');
}

/** Quién paga el flete y cuándo pasa el riesgo, en una frase para la proforma y el contrato. */
export function textoRiesgo(incoterm: string, lugar: string, planta: string): string {
  const l = lugar || 'el lugar convenido';
  switch (incoterm.toUpperCase()) {
    case 'EXW': return `El comprador retira la carga en ${planta}; el riesgo pasa al comprador cuando la carga queda a su disposición en planta.`;
    case 'FCA': return `El vendedor carga el camión del comprador en ${l}; el riesgo pasa al comprador al terminar la carga.`;
    case 'CPT': return `El vendedor contrata y paga el flete hasta ${l}; el riesgo pasa al comprador cuando la carga se entrega al transportista en ${planta}.`;
    case 'CIP': return `El vendedor contrata y paga el flete y el seguro hasta ${l}; el riesgo pasa al comprador cuando la carga se entrega al transportista en ${planta}.`;
    case 'FAS': return `El vendedor pone la carga al costado del buque en ${l}; ahí pasa el riesgo al comprador.`;
    case 'FOB': return `El vendedor entrega la carga a bordo del buque en ${l}; ahí pasa el riesgo al comprador.`;
    case 'CFR': return `El vendedor paga el flete marítimo hasta ${l}; el riesgo pasa al comprador cuando la carga está a bordo en el puerto de embarque.`;
    case 'CIF': return `El vendedor paga el flete y el seguro marítimo hasta ${l}; el riesgo pasa al comprador cuando la carga está a bordo en el puerto de embarque.`;
    case 'DAP': return `El vendedor lleva la carga hasta ${l} y asume el riesgo del viaje; el riesgo pasa al comprador al ponerla a su disposición, lista para descargar.`;
    case 'DPU': return `El vendedor lleva la carga hasta ${l} y la descarga; el riesgo pasa al comprador una vez descargada.`;
    case 'DDP': return `El vendedor lleva la carga hasta ${l}, con los trámites y derechos de importación pagados; el riesgo pasa al comprador al ponerla a su disposición.`;
    default: return '';
  }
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

/** «Planta Industrias Reynales, Yacuiba, Tarija, Bolivia». */
export function lugarCarga(e: Record<string, string>): string {
  return [`Planta ${e.razon_social || 'Industrias Reynales'}`, e.ciudad || e.lugar_emision, e.pais || 'Bolivia'].filter(Boolean).join(', ');
}

/** «la planta de Yacuiba», para la frase del riesgo. */
export function plantaCorta(e: Record<string, string>): string {
  return `la planta de ${(e.lugar_emision || e.ciudad?.split(',')[0] || 'Yacuiba').trim()}`;
}
