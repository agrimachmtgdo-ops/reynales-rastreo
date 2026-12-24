/**
 * CUF en el navegador, con el algoritmo público del SIN; la que decide es la base (gd__cuf_leer), que lo vuelve a comprobar.
 *
 * El dígito verificador solo cubre la primera parte. El final es el código de control del SIN: si se pierde o cambia un carácter ahí, el CUF se
 * descifra igual. Por eso «descifrado» no es «íntegro»: `habitual` dice si el final tiene los 15 caracteres vistos hasta ahora. No es una
 * regla: con otro largo no se descarta, se pide que dos fuentes digan lo mismo. Que sean los correctos solo lo prueba otra lectura independiente igual.
 */
export interface Cuf { nit: string; fecha: string; sucursal: number; puntoVenta: number; numero: string; tipoFactura: number; sector: number; control: string; habitual: boolean }

const CONTROL = 15;

export const limpiarCuf = (t: string | null | undefined): string => (t ?? '').toUpperCase().replace(/[^0-9A-Z]/g, '');

const yaLeidos = new Map<string, Cuf | null>();
/** Descifrar cuesta, y comparar todas las facturas de un mes entre sí lo pide miles de veces: cada CUF se descifra una sola vez. */
export function leerCuf(texto: string | null | undefined): Cuf | null {
  const v = limpiarCuf(texto); const ya = yaLeidos.get(v); if (ya !== undefined) return ya; if (yaLeidos.size > 5000) yaLeidos.clear(); const k = descifrar(v); yaLeidos.set(v, k); return k;
}
function descifrar(v: string): Cuf | null {
  if (!/^[0-9A-F]{37,80}$/.test(v)) return null;
  let hallado: Cuf | null = null;
  for (let l = 36; l <= Math.min(v.length - 1, 45); l++) {
    const n = BigInt(`0x${v.slice(0, l)}`).toString();
    if (n.length > 54) break;
    const d = n.padStart(54, '0');
    let s = 0;
    for (let i = 1; i <= 53; i++) s += Number(d[53 - i]) * (2 + ((i - 1) % 8));
    const m = s % 11 === 10 ? 1 : s % 11;
    if (m !== Number(d[53])) continue;
    const fecha = `${d.slice(13, 17)}-${d.slice(17, 19)}-${d.slice(19, 21)}`; const dia = new Date(`${fecha}T00:00:00Z`);
    if (Number.isNaN(dia.getTime()) || dia.toISOString().slice(0, 10) !== fecha || fecha < '2018' || fecha >= '2100') continue;
    if (d.slice(21, 23) > '23' || d.slice(23, 25) > '59' || d.slice(25, 27) > '59') continue;
    const nit = d.slice(0, 13).replace(/^0+/, '');
    if (nit.length < 5 || [34, 35, 36].some((k) => d[k] === '0') || !Number(d.slice(39, 49))) continue;
    if (hallado) return null; // dos lecturas posibles: no se elige
    hallado = { nit, fecha, sucursal: Number(d.slice(30, 34)), tipoFactura: Number(d[36]), sector: Number(d.slice(37, 39)), numero: String(Number(d.slice(39, 49))), puntoVenta: Number(d.slice(49, 53)), control: v.slice(l), habitual: v.length - l === CONTROL };
  }
  return hallado;
}

/** El QR del SIN es la dirección de consulta con nit, cuf y numero. Solo se leen sus datos: la dirección nunca se abre. */
export function leerQrSin(texto: string): { nit: string; cuf: string; numero: string } | null {
  let u: URL;
  try { u = new URL(texto.trim()); } catch { return null; }
  if (!/^https?:$/.test(u.protocol) || !/(^|\.)impuestos\.gob\.bo$/i.test(u.hostname)) return null;
  const cuf = limpiarCuf(u.searchParams.get('cuf'));
  return cuf ? { cuf, nit: (u.searchParams.get('nit') ?? '').replace(/\D/g, ''), numero: (u.searchParams.get('numero') ?? '').trim() } : null;
}
