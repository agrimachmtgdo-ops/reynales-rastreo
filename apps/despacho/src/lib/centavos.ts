/**
 * Importes en centavos enteros. Sumar o comparar decimales de punto flotante pierde o inventa un centavo
 * (100,01 − 100 da 0,0100000000000051); con enteros, un centavo de diferencia siempre se ve.
 */

/** Importe con dos decimales (número o texto con punto, como lo entrega la base) → centavos. El tercer decimal redondea hacia afuera, igual que la base. */
export function centavos(v: number | string | null | undefined): number {
  const m = /^(-?)(\d*)(?:\.(\d*))?$/.exec(typeof v === 'number' ? v.toFixed(3) : String(v ?? 0).trim());
  if (!m || (!m[2] && !m[3])) throw new Error('Importe no válido.');
  const dec = (m[3] ?? '').padEnd(3, '0');
  const c = Number(m[2] || '0') * 100 + Number(dec.slice(0, 2)) + (Number(dec[2]) >= 5 ? 1 : 0);
  if (!Number.isSafeInteger(c)) throw new Error('Importe fuera de rango.');
  return m[1] && c !== 0 ? -c : c;
}
export const deCentavos = (c: number) => c / 100;
export const mismoImporte = (a: number | string, b: number | string) => centavos(a) === centavos(b);

/** Importe escrito por una persona o copiado de Excel: «1.300,50», «1,300.50», «1300.5», «Bs 1 300,50». Null si no se entiende. */
export function leerCentavos(texto: string): number | null {
  const t = texto.replace(/^(bs\.?|bob|usd|us\$|\$us|\$)\s*/i, '').replace(/\s*(bs\.?|bob|usd|us\$|\$us)$/i, '').replace(/[\s\u00a0\u202f']/g, '');
  if (!/^-?[\d.,]*\d[\d.,]*$/.test(t)) return null;
  const signo = t.startsWith('-') ? '-' : ''; const n = t.replace('-', '');
  const coma = n.lastIndexOf(','); const punto = n.lastIndexOf('.');
  const miles = (entero: string, sep: string) => { const g = entero.split(sep); return g.length > 1 && /^\d{1,3}$/.test(g[0]!) && g.slice(1).every((x) => /^\d{3}$/.test(x)) ? g.join('') : g.length === 1 && /^\d*$/.test(entero) ? entero : null; };
  let entero: string | null; let dec = '';
  if (coma >= 0 && punto >= 0) {
    const p = Math.max(coma, punto);
    entero = miles(n.slice(0, p), coma > punto ? '.' : ','); dec = n.slice(p + 1);
  } else if (coma >= 0 || punto >= 0) {
    const sep = coma >= 0 ? ',' : '.'; const partes = n.split(sep);
    // Un solo separador con tres cifras detrás es de miles («1.300»), salvo que delante haya un cero o más de tres cifras.
    if (partes.length > 2 || (partes[1]!.length === 3 && /^[1-9]\d{0,2}$/.test(partes[0]!))) entero = miles(n, sep);
    else { entero = partes[0]!; dec = partes[1]!; }
  } else entero = n;
  if (entero === null || !/^\d*$/.test(dec)) return null;
  try { return centavos(`${signo}${entero || '0'}.${dec}`); } catch { return null; }
}
