/**
 * Corrección 3 · lugar que pidió el cliente frente al lugar que se cotiza, y país del prospecto.
 * Sin dependencias: se usa en la bandeja, en la cotización y en las pruebas.
 */

const sinTildes = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();

/**
 * Ciudades y lugares frecuentes de cada país (destinos que nombran los clientes).
 * Sin «Desaguadero» (hay un Desaguadero en Bolivia y otro en Perú) ni «Santiago» (también es nombre de persona):
 * solos no dicen el país.
 */
const LUGARES_PAIS: Record<string, string[]> = {
  PE: ['peru', 'puno', 'juliaca', 'arequipa', 'lima', 'cusco', 'cuzco', 'tacna', 'moquegua', 'ilo', 'trujillo', 'chiclayo', 'callao'],
  CL: ['chile', 'arica', 'iquique', 'antofagasta', 'valparaiso', 'calama'],
  BO: ['bolivia', 'yacuiba', 'el alto', 'la paz', 'santa cruz', 'cochabamba', 'oruro', 'sucre', 'potosi', 'tarija', 'warnes', 'monteagudo', 'patacamaya'],
  AR: ['argentina', 'salta', 'jujuy', 'buenos aires', 'tucuman'],
  PY: ['paraguay', 'asuncion'],
  BR: ['brasil', 'brazil', 'sao paulo', 'corumba'],
};
export const NOMBRE_PAIS: Record<string, string> = { PE: 'Perú', CL: 'Chile', BO: 'Bolivia', AR: 'Argentina', PY: 'Paraguay', BR: 'Brasil' };

/** País (código) que se deduce de un texto libre: «lo necesito en Perú», «Puno», «El Alto». */
export function paisDeTexto(texto: string | null | undefined): string | null {
  const t = ` ${sinTildes(texto ?? '').replace(/[^a-z ]+/g, ' ')} `;
  if (!t.trim()) return null;
  for (const [codigo, lugares] of Object.entries(LUGARES_PAIS)) {
    if (lugares.some((l) => t.includes(` ${l} `))) return codigo;
  }
  return null;
}

/**
 * País sugerido del prospecto: primero el que leyó el análisis (mira el texto y el número);
 * si no hay análisis, el del destino que dijo; si tampoco, el del código del número.
 */
export function paisSugerido(
  destino: string | null | undefined, paisTelefono: string | null, paisAnalisis?: string | null,
): { pais: string; por: 'analisis' | 'destino' | 'telefono' } | null {
  if ((paisAnalisis ?? '').trim()) return { pais: paisAnalisis!.trim(), por: 'analisis' };
  const porDestino = paisDeTexto(destino);
  if (porDestino) return { pais: NOMBRE_PAIS[porDestino]!, por: 'destino' };
  return paisTelefono ? { pais: paisTelefono, por: 'telefono' } : null;
}

/** País de un lugar del catálogo tal como lo arma la cotización («Desaguadero (Perú) · PE»). */
export function paisDeLugar(nombre: string | null | undefined): string | null {
  const m = (nombre ?? '').match(/·\s*([A-Z]{2})\s*$/);
  return m ? m[1]! : paisDeTexto(nombre);
}

/** Palabras con sentido de un lugar (sin «de», «la», «planta»…). */
function palabras(texto: string): string[] {
  const vacias = new Set(['de', 'del', 'la', 'el', 'en', 'a', 'lo', 'los', 'las', 'necesito', 'entrega', 'planta', 'puesto', 'almacen', 'paso', 'fronterizo', 'puerto']);
  return sinTildes(texto).replace(/[^a-z ]+/g, ' ').split(/\s+/).filter((p) => p.length > 2 && !vacias.has(p));
}

/**
 * ¿El lugar cotizado cumple lo que pidió el cliente?
 * Sí, si comparten una palabra de lugar («Puno» y «Puno · PE»), o si lo pedido es un país y el lugar está en él
 * («Perú» y «Desaguadero (Perú) · PE»). Sin pedido o sin lugar elegido no hay nada que comparar.
 */
export function lugarCumple(pedido: string | null | undefined, lugar: string | null | undefined): boolean {
  if (!(pedido ?? '').trim() || !(lugar ?? '').trim()) return true;
  const p = palabras(pedido!);
  const l = new Set(palabras(lugar!));
  if (p.some((x) => l.has(x))) return true;
  const paisPedido = paisDeTexto(pedido);
  if (!paisPedido) return false;
  // Si nombró una ciudad («Puno»), debe coincidir la ciudad; si solo nombró el país, basta el país del lugar.
  const nombrePais = sinTildes(NOMBRE_PAIS[paisPedido]!);
  const ciudades = p.filter((x) => x !== nombrePais && LUGARES_PAIS[paisPedido]!.some((c) => c.split(' ').includes(x)));
  return ciudades.length === 0 && paisDeLugar(lugar) === paisPedido;
}

export interface OpcionLugar { incoterm: string; lugar_id: string; nombre: string; precio: number | null }

/**
 * La opción a ofrecer en «Cambiar a …»: un lugar con precio de lista para el producto que cumpla lo pedido.
 * Prefiere CPT (precio con flete hasta el lugar), luego DAP, luego cualquiera.
 */
export function opcionParaLugar(
  pedido: string | null | undefined, productoId: string | null | undefined,
  precios: Record<string, { precio_lista: number | null; incoterm: string | null; lugar_id?: string | null }>,
  lugares: { id: string; nombre: string }[],
): OpcionLugar | null {
  if (!(pedido ?? '').trim()) return null;
  const orden = (i: string) => (i === 'CPT' ? 0 : i === 'DAP' ? 1 : 2);
  const candidatos: OpcionLugar[] = [];
  for (const [clave, r] of Object.entries(precios)) {
    const [prod, incoterm, lugarId] = clave.split('|');
    if (!incoterm || !lugarId || (productoId && prod !== productoId)) continue;
    const lugar = lugares.find((x) => x.id === lugarId);
    if (!lugar || !lugarCumple(pedido, lugar.nombre)) continue;
    candidatos.push({ incoterm, lugar_id: lugarId, nombre: lugar.nombre, precio: r.precio_lista });
  }
  candidatos.sort((a, b) => orden(a.incoterm) - orden(b.incoterm) || (a.precio == null ? 1 : 0) - (b.precio == null ? 1 : 0));
  return candidatos[0] ?? null;
}

/** «Desaguadero (Perú) · PE» → «Desaguadero (Perú)», para textos cortos. */
export const lugarCorto = (nombre: string) => nombre.replace(/\s*·\s*[A-Z]{2}\s*$/, '');
