/**
 * WhatsApp A3 (reducido) · «Cotizar con estos datos»: arma la cotización de hoy con lo que la IA ya leyó del chat.
 * Sin dependencias: se usa en la página y en las pruebas. La base de datos tiene la misma regla de volumen
 * (wa_volumen_t) para el resumen de la mañana.
 */

export const TONELADAS_POR_CAMION_WA = 29;
export const INCOTERMS = ['EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF'] as const;

export type DatosChat = Partial<Record<'producto' | 'volumen' | 'destino' | 'incoterm' | 'presentacion', string>>;

/** «3 camiones» → 87 t (29 t por camión), «60 t», «2,5 toneladas», «30 qq» (46 kg). Sin unidad clara: null. */
export function volumenToneladas(texto: string | null | undefined): { toneladas: number; camiones: number | null } | null {
  const t = (texto ?? '').trim().toLowerCase();
  const m = t.match(/([0-9]+(?:[.,][0-9]+)?)/);
  if (!m) return null;
  const n = Number(m[1]!.replace(',', '.'));
  if (!Number.isFinite(n) || n <= 0) return null;
  const redondo = (x: number) => Math.round(x * 100) / 100;
  if (/(cami|cupo|carga|viaje)/.test(t)) return { toneladas: redondo(n * TONELADAS_POR_CAMION_WA), camiones: n };
  if (/(qq|quintal)/.test(t)) return { toneladas: redondo(n * 0.046), camiones: null };
  if (/(kg|kilo)/.test(t) && !/(saco|bolsa)/.test(t)) return { toneladas: redondo(n / 1000), camiones: null };
  if (/(^|[0-9 ])(t|tn|ton|tm)([^a-z]|$)/.test(t) || /tonelada/.test(t)) return { toneladas: n, camiones: null };
  return null;
}

/** «sacos de 50», «bolsas de 50 kg» → «Sacos de 50 kg»; «a granel» → «Granel»; lo demás, como lo dijo. */
export function presentacionNormal(texto: string | null | undefined): string | null {
  const t = (texto ?? '').trim();
  if (!t) return null;
  if (/granel/i.test(t)) return 'Granel';
  if (/(saco|bolsa)/i.test(t) && /50/.test(t)) return 'Sacos de 50 kg';
  return t.slice(0, 60);
}

const sinTildes = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();

/** Producto del catálogo por nombre: igual, contenido en lo que dijo («harina integral de soya» → Harina Integral) o al revés. */
export function productoPorNombre<P extends { id: string; nombre: string }>(texto: string | null | undefined, productos: P[]): P | null {
  const t = sinTildes(texto ?? '');
  if (t.length < 3) return null;
  const igual = productos.find((p) => sinTildes(p.nombre) === t);
  if (igual) return igual;
  const contenidos = productos.filter((p) => t.includes(sinTildes(p.nombre))).sort((a, b) => b.nombre.length - a.nombre.length);
  if (contenidos[0]) return contenidos[0];
  if (t.length < 4) return null;
  return productos.filter((p) => sinTildes(p.nombre).includes(t)).sort((a, b) => a.nombre.length - b.nombre.length)[0] ?? null;
}

/** Junta los datos de los últimos análisis (del más nuevo al más viejo): cada dato, el más reciente que exista. */
export function juntarDatos(analisis: { datos: DatosChat | null }[]): DatosChat {
  const salida: DatosChat = {};
  for (const a of analisis) {
    for (const [k, v] of Object.entries(a.datos ?? {}) as [keyof DatosChat, string][]) {
      if (!salida[k] && typeof v === 'string' && v.trim()) salida[k] = v.trim();
    }
  }
  return salida;
}

/** Incoterm dicho («cpt», «CPT Desaguadero») si es uno válido. */
export function incotermDe(texto: string | null | undefined): (typeof INCOTERMS)[number] | null {
  const palabra = (texto ?? '').toUpperCase().match(/\b(EXW|FCA|CPT|CIP|DAP|DPU|DDP|FAS|FOB|CFR|CIF)\b/);
  return (palabra?.[1] as (typeof INCOTERMS)[number] | undefined) ?? null;
}

/** ¿El lugar que pidió el cliente es el lugar de entrega de la cotización? (por la primera palabra: «Puno», «Desaguadero»). */
export function mismoLugar(pedido: string | null | undefined, lugar: string | null | undefined): boolean {
  const p = sinTildes(pedido ?? '').split(/[\s,(]+/)[0] ?? '';
  return !p || sinTildes(lugar ?? '').includes(p);
}
