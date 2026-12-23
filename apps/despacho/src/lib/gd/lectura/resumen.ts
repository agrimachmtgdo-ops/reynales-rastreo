/**
 * Resumen de la prueba con facturas reales: solo estadísticas del conjunto. Lo de cada factura se queda en el equipo. Un grupo con menos de tres
 * facturas se junta con otros, y con menos de cinco en total no hay resumen, para que ninguna cifra describa a una sola.
 */
export type Marca = 'bien' | 'mal' | 'no figura' | 'sin revisar';
export interface Probada { formato: 'digital' | 'escaneada' | 'foto' | 'mixta'; leida: boolean; parcial: boolean; aviso: boolean; qr_ajeno?: boolean; segundos: number; sector: number | null; qr: string; texto: string; final: number | null; base: number | null; marcas: Record<string, Marca> }
type Cuenta = Record<string, number>;
export interface Resumen { facturas: number; no_se_pudieron_leer: number; lecturas_parciales: number; grupos: Cuenta; clases: Cuenta; segundos: { mediana: number; maximo: number }; cuf: { comparacion: Cuenta; qr_de_otra_direccion: number; largo_primera_parte: Cuenta; largo_final: Cuenta; largo_final_con_dos_lecturas: Cuenta; regla_de_15: 'confirmada' | 'no se cumple' | 'faltan facturas' }; campos: Record<string, Record<string, Cuenta>>; errores_sin_aviso: number }
export const MINIMO = 5; const GRUPO = 3; const PARA_CONFIRMAR = 10;
const contar = (xs: (string | number)[]): Cuenta => { const r: Cuenta = {}; for (const x of xs) r[x] = (r[x] ?? 0) + 1; return r; };
/** Los grupos chicos pasan a «otras»; si «otras» también queda chico, se junta con el menor de los demás. */
function agrupar(xs: string[]): string[] {
  const n = contar(xs); const r = xs.map((x) => (n[x]! < GRUPO ? 'otras' : x)); const m = contar(r); if (!m.otras || m.otras >= GRUPO) return r;
  const menor = Object.entries(m).filter(([k]) => k !== 'otras').sort((a, b) => a[1] - b[1])[0]?.[0]; return menor ? r.map((x) => (x === menor || x === 'otras' ? `${menor} y otras` : x)) : r;
}
export function compararCuf(qr: string, texto: string): string {
  if (!qr && !texto) return 'ninguna lectura'; if (!texto) return 'solo el QR'; if (!qr) return 'solo el texto'; if (qr === texto) return 'iguales';
  return qr.startsWith(texto) ? 'el texto está recortado' : texto.startsWith(qr) ? 'el QR está recortado' : 'distintas';
}
export function resumir(xs: Probada[]): Resumen | null {
  if (xs.length < MINIMO) return null;
  const ok = xs.filter((x) => x.leida); const g = agrupar(ok.map((x) => x.formato)); const seg = ok.map((x) => x.segundos).sort((a, b) => a - b); const campos: Resumen['campos'] = {};
  ok.forEach((x, i) => { for (const [k, m] of Object.entries(x.marcas)) for (const grupo of ['todas', g[i]!]) { const c = ((campos[k] ??= {})[grupo] ??= {}); c[m] = (c[m] ?? 0) + 1; } });
  // Solo confirma el largo una factura con dos lecturas idénticas y que la persona comparó con el original.
  const firmes = ok.filter((x) => x.final !== null && x.qr && x.qr === x.texto && x.marcas.cuf === 'bien');
  const regla = firmes.some((x) => x.final !== 15) ? 'no se cumple' : firmes.length >= PARA_CONFIRMAR ? 'confirmada' : 'faltan facturas';
  return {
    facturas: xs.length, no_se_pudieron_leer: xs.length - ok.length, lecturas_parciales: ok.filter((x) => x.parcial).length, grupos: contar(g), segundos: { mediana: seg[Math.floor(seg.length / 2)] ?? 0, maximo: seg.at(-1) ?? 0 },
    clases: contar(agrupar(ok.map((x) => (x.sector === 1 ? 'nacionales' : x.sector === 3 ? 'de exportación' : 'de otra clase o sin CUF')))),
    cuf: { comparacion: contar(ok.map((x) => compararCuf(x.qr, x.texto))), qr_de_otra_direccion: ok.filter((x) => x.qr_ajeno).length, largo_primera_parte: contar(ok.flatMap((x) => (x.base === null ? [] : [x.base]))), largo_final: contar(ok.flatMap((x) => (x.final === null ? [] : [x.final]))), largo_final_con_dos_lecturas: contar(firmes.map((x) => x.final!)), regla_de_15: regla },
    campos, errores_sin_aviso: ok.filter((x) => !x.parcial && !x.aviso).reduce((s, x) => s + Object.values(x.marcas).filter((m) => m === 'mal').length, 0),
  };
}
export function resumenEnTexto(r: Resumen, nombres: Record<string, string>, equipo: Record<string, string>): string {
  const c = (x: Cuenta) => Object.entries(x).map(([k, n]) => `${k}: ${n}`).join(', ') || 'nada';
  const s = ['RESUMEN DE LA PRUEBA DE LECTURA DE FACTURAS', 'Solo estadísticas del conjunto. No lleva nombres de archivo, NIT, CUF, clientes, números de factura ni importes.', '', ...Object.entries(equipo).map(([k, v]) => `${k}: ${v}`), '',
    `Facturas: ${r.facturas}. No se pudieron leer: ${r.no_se_pudieron_leer}. Lecturas parciales: ${r.lecturas_parciales}.`, `Por formato: ${c(r.grupos)}`, `Por clase: ${c(r.clases)}`, `Segundos por factura: ${r.segundos.mediana} la del medio, ${r.segundos.maximo} la más lenta`, '',
    'CUF', `QR contra texto: ${c(r.cuf.comparacion)}`, `Con un QR que no se reconoce como del SIN: ${r.cuf.qr_de_otra_direccion}`, `Largo de la primera parte (largo: facturas): ${c(r.cuf.largo_primera_parte)}`, `Largo del final (largo: facturas): ${c(r.cuf.largo_final)}`, `Largo del final con dos lecturas iguales y revisado: ${c(r.cuf.largo_final_con_dos_lecturas)}`, `Regla de los 15 caracteres: ${r.cuf.regla_de_15}`, '', 'DATOS COMPARADOS CON EL ORIGINAL'];
  for (const [k, g] of Object.entries(r.campos)) { s.push(`${nombres[k] ?? k}: ${c(g.todas!)}`); if (Object.keys(r.grupos).length > 1) for (const [n, x] of Object.entries(g)) if (n !== 'todas') s.push(`   ${n}: ${c(x)}`); }
  s.push('', `Datos mal leídos sin que el programa avisara: ${r.errores_sin_aviso}`); return s.join('\n');
}
