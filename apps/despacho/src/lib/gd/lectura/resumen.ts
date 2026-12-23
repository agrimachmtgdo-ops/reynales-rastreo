/**
 * Resumen de la prueba con facturas reales: solo estadísticas del conjunto. Lo de cada factura se queda en el equipo. Un grupo con menos de tres
 * facturas se junta con otros, y con menos de cinco en total no hay resumen, para que ninguna cifra describa a una sola.
 *
 * Es DEFINITIVO solo si no falta nada: la muestra completa, sin repetidas, todos los datos comparados y cada discrepancia del CUF resuelta. Si no,
 * es PARCIAL y dice qué falta. Nada de esto valida una factura: la validación fiscal es de la base (gd__cuf_contrastar) y no cambia.
 */
import { leerCuf } from './cuf.ts';

export type Marca = 'bien' | 'mal' | 'no figura' | 'sin revisar';
export type Formato = 'digital' | 'escaneada' | 'foto';
/** qr y texto: lo que leyó el programa. igual: cuál es idéntico al CUF impreso en el original, según la persona. resolvio: quién cerró la discrepancia. */
export interface Probada {
  formato: Formato; leida: boolean; parcial: boolean; aviso: boolean; qr_ajeno: boolean; segundos: number; qr: string; texto: string;
  igual: '' | 'qr' | 'texto' | 'ninguno'; resolvio: '' | 'contabilidad' | 'gerencia'; huella: string; marcas: Record<string, Marca>;
}
type Cuenta = Record<string, number>;
export interface Exactitud { bien: number; evaluadas: number }
export interface Resumen {
  definitivo: boolean; falta: string[]; muestra: number; revisadas: number; pendientes: number; repetidas: number; anulaciones: number; anulaciones_unidas: number; no_se_pudieron_leer: number; lecturas_parciales: number; formatos: Cuenta; clases: Cuenta; segundos: { mediana: number; maximo: number };
  cuf: { iguales: number; de: number; resto: Cuenta; discrepancias: number; sin_resolver: number; qr_de_otra_direccion: number; qr_completos: number; largo_final: Cuenta; confirmadas_a_mano: number; regla_de_15: 'confirmada' | 'no se cumple' | 'faltan facturas' };
  exactitud: Exactitud; por_formato: Record<string, Exactitud & { facturas: number; sin_aviso: number | null }>; campos: Record<string, Record<string, Exactitud & { no_figura: number; sin_revisar: number }>>; errores_sin_aviso: number | null;
}
export const MINIMO = 5; export const MUESTRA = 20; export const GRUPO = 3; const PARA_CONFIRMAR = 10;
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
/** El QR contradice al CUF impreso, porque lo leyó distinto el programa o porque lo vio la persona. Bloquea hasta que Contabilidad o Gerencia lo resuelva. */
export const discrepa = (x: Pick<Probada, 'qr' | 'texto' | 'marcas'>): boolean => !!x.qr && ((!!x.texto && x.qr !== x.texto) || x.marcas.cuf === 'mal');
export const resuelta = (x: Probada): boolean => !!x.igual && !!x.resolvio;
export const faltan = (x: Probada): number => Object.values(x.marcas).filter((m) => m === 'sin revisar').length + (discrepa(x) && !resuelta(x) ? 1 : 0);
export const revisada = (x: Probada): boolean => x.leida && faltan(x) === 0;
export const sectorDe = (x: Pick<Probada, 'qr' | 'texto'>): string => { const s = (leerCuf(x.qr) ?? leerCuf(x.texto))?.sector; return s === 1 ? 'nacionales' : s === 3 ? 'de exportación' : 'de otra clase o sin CUF'; };

/** Lo que identifica a una factura: su CUF sin el final, porque la misma con el final mal leído sigue siendo la misma. Trae el NIT, la sucursal y el número. */
export const raizCuf = (x: Pick<Probada, 'qr' | 'texto'>): string => { const v = leerCuf(x.qr) ? x.qr : x.texto; const k = leerCuf(v); return k ? v.slice(0, v.length - k.control.length) : ''; };
/**
 * La misma factura dos veces: el mismo archivo, o el mismo CUF en otro archivo (el original y su copia firmada). Devuelve, para cada una, cuál repite,
 * o -1. El número solo no alcanza: se repite entre sucursales con CUF distintos.
 */
export function repetidas(xs: Pick<Probada, 'huella' | 'qr' | 'texto'>[]): number[] {
  const claves = xs.map((x) => { const k = raizCuf(x); return [x.huella, k && `c${k}`].filter(Boolean); });
  return claves.map((c, i) => claves.findIndex((d, j) => j < i && c.some((k) => d.includes(k))));
}
/** Las que cuentan: cada factura una sola vez. */
export const unicas = <T extends Probada>(xs: T[]): T[] => { const r = repetidas(xs); return xs.filter((_, i) => r[i]! < 0); };

const COMPOSICION: [string, (x: Probada) => boolean][] = [['digitales', (x) => x.formato === 'digital'], ['escaneadas', (x) => x.formato === 'escaneada'], ['fotografías', (x) => x.formato === 'foto'], ['nacionales', (x) => sectorDe(x) === 'nacionales'], ['de exportación', (x) => sectorDe(x) === 'de exportación']];
/** Cuántas hay de cada clase. Hacen falta tres para mostrarlas por separado. */
export const composicion = (xs: Probada[]) => { const u = unicas(xs).filter((x) => x.leida); return COMPOSICION.map(([nombre, es]) => ({ nombre, hay: u.filter(es).length, faltan: Math.max(0, GRUPO - u.filter(es).length) })); };

const exactitud = (ms: Marca[]): Exactitud => ({ bien: ms.filter((m) => m === 'bien').length, evaluadas: ms.filter((m) => m === 'bien' || m === 'mal').length });
/** anulaciones: los respaldos de anulación que se leyeron. No son facturas: solo se dice cuántos hay y cuántos se unieron a la suya. */
export function resumir(todas: Probada[], anulaciones = { hay: 0, unidas: 0 }): Resumen | null {
  const xs = unicas(todas); if (xs.length < MINIMO) return null;
  const ok = xs.filter((x) => x.leida); const listas = ok.filter(revisada); const nombre = (f: Formato) => ({ digital: 'digitales', escaneada: 'escaneadas', foto: 'fotografías' })[f]; const g = agrupar(ok.map((x) => nombre(x.formato))); const seg = ok.map((x) => x.segundos).sort((a, b) => a - b);
  const campos: Resumen['campos'] = {}; const grupos = [...new Set(g)]; const de = (k: string) => ok.filter((_, i) => k === 'todas' || g[i] === k);
  for (const c of new Set(ok.flatMap((x) => Object.keys(x.marcas)))) { campos[c] = {}; for (const k of ['todas', ...(grupos.length > 1 ? grupos : [])]) { const ms = de(k).map((x) => x.marcas[c]!); campos[c]![k] = { ...exactitud(ms), no_figura: ms.filter((m) => m === 'no figura').length, sin_revisar: ms.filter((m) => m === 'sin revisar').length }; } }
  // «Sin aviso» solo se puede decir de una factura que alguien miró: si no hay ninguna, no es cero, es sin evaluar.
  const sinAviso = (ys: Probada[]) => { const r = ys.filter(revisada); return r.length ? r.filter((x) => !x.parcial && !x.aviso).reduce((s, x) => s + Object.values(x.marcas).filter((m) => m === 'mal').length, 0) : null; };
  // Confirma el largo un QR que se descifra y que una persona encontró idéntico al CUF impreso; con discrepancia, además resuelta.
  const deQr = ok.map((x) => ({ x, k: leerCuf(x.qr) })).filter((y) => y.k); const firmes = deQr.filter(({ x }) => (discrepa(x) ? resuelta(x) && x.igual === 'qr' : x.marcas.cuf === 'bien'));
  const regla = firmes.some(({ k }) => k!.control.length !== 15) ? 'no se cumple' : firmes.length >= PARA_CONFIRMAR ? 'confirmada' : 'faltan facturas';
  const resto = ok.map((x) => compararCuf(x.qr, x.texto)).filter((x) => x !== 'iguales'); const dis = ok.filter(discrepa); const sinResolver = dis.filter((x) => !resuelta(x)).length; const falta: string[] = [];
  if (xs.length < MUESTRA) falta.push(`${MUESTRA - xs.length} de las ${MUESTRA} facturas`);
  const c = composicion(todas).filter((x) => x.faltan); if (c.length) falta.push(`en la muestra: ${c.map((x) => `${x.faltan} ${x.nombre}`).join(', ')}`);
  if (ok.length > listas.length) falta.push(`terminar de revisar ${ok.length - listas.length}`); if (sinResolver) falta.push('resolver discrepancias del CUF');
  return {
    definitivo: !falta.length, falta, muestra: xs.length, revisadas: listas.length, pendientes: ok.length - listas.length, repetidas: todas.length - xs.length, anulaciones: anulaciones.hay, anulaciones_unidas: anulaciones.unidas, no_se_pudieron_leer: xs.length - ok.length, lecturas_parciales: ok.filter((x) => x.parcial).length,
    formatos: contar(g), clases: contar(agrupar(ok.map(sectorDe))), segundos: { mediana: seg[Math.floor(seg.length / 2)] ?? 0, maximo: seg.at(-1) ?? 0 },
    cuf: { iguales: ok.length - resto.length, de: ok.length, resto: resto.length < GRUPO ? {} : contar(agrupar(resto)), discrepancias: dis.length, sin_resolver: sinResolver, qr_de_otra_direccion: ok.filter((x) => x.qr_ajeno).length, qr_completos: deQr.length, largo_final: contar(deQr.map((y) => y.k!.control.length)), confirmadas_a_mano: firmes.length, regla_de_15: regla },
    exactitud: exactitud(ok.flatMap((x) => Object.values(x.marcas))), por_formato: Object.fromEntries(grupos.map((k) => [k, { facturas: de(k).length, ...exactitud(de(k).flatMap((x) => Object.values(x.marcas))), sin_aviso: sinAviso(de(k)) }])), campos, errores_sin_aviso: sinAviso(ok),
  };
}
/** Se corta, no se redondea: 99,96 % no puede leerse como 100 %. */
export const porcentaje = (e: Exactitud): string => (e.evaluadas ? `${(Math.floor((e.bien * 1000) / e.evaluadas) / 10).toLocaleString('es-BO')} % (${e.bien} de ${e.evaluadas})` : 'Sin evaluar');
const pocas = (n: number) => (n === 0 ? 'ninguna' : n < GRUPO ? `menos de ${GRUPO}` : String(n));
export function resumenEnTexto(r: Resumen, nombres: Record<string, string>, equipo: Record<string, string>): string {
  const c = (x: Cuenta) => Object.entries(x).map(([k, n]) => `${k}: ${n}`).join(', ') || 'nada'; const varios = Object.keys(r.por_formato).length > 1;
  const s = ['RESUMEN DE LA PRUEBA DE LECTURA DE FACTURAS', r.definitivo ? 'DEFINITIVO: muestra completa y revisada.' : `PARCIAL. NO ES DEFINITIVO. Falta: ${r.falta.join('; ')}.`, 'Solo estadísticas del conjunto. No lleva nombres de archivo, NIT, CUF, clientes, números de factura ni importes.', '', ...Object.entries(equipo).map(([k, v]) => `${k}: ${v}`), '',
    'AVANCE', `Facturas distintas: ${r.muestra} de ${MUESTRA}. Revisadas: ${r.revisadas}. Pendientes: ${r.pendientes}. No se pudieron leer: ${r.no_se_pudieron_leer}.`, `Repetidas que no se cuentan: ${r.repetidas}. Lecturas parciales: ${r.lecturas_parciales}.`, `Respaldos de anulación, que no se cuentan como ventas: ${pocas(r.anulaciones)}. Unidos a su factura por el CUF: ${r.anulaciones && r.anulaciones_unidas === r.anulaciones ? 'todos' : pocas(r.anulaciones_unidas)}.`, `Por formato: ${c(r.formatos)}`, `Por clase: ${c(r.clases)}`, `Segundos por factura: ${r.segundos.mediana} la del medio, ${r.segundos.maximo} la más lenta`, '',
    'EXACTITUD, DE LO QUE UNA PERSONA COMPARÓ CON EL ORIGINAL', `Todos los datos: ${porcentaje(r.exactitud)}`, ...(varios ? Object.entries(r.por_formato).map(([k, x]) => `   ${k}: ${porcentaje(x)}`) : []), `Datos mal leídos sin que el programa avisara: ${r.errores_sin_aviso ?? 'Sin evaluar'}`, ...(varios ? Object.entries(r.por_formato).map(([k, x]) => `   ${k}: ${x.sin_aviso ?? 'Sin evaluar'}`) : []), '', 'EXACTITUD POR CAMPO'];
  for (const [k, g] of Object.entries(r.campos)) {
    const t = g.todas!; s.push(`${nombres[k] ?? k}: ${!t.evaluadas && t.no_figura && !t.sin_revisar ? 'ninguna factura lo trae' : `${porcentaje(t)}${t.no_figura ? `. No figura en ${pocas(t.no_figura)}` : ''}`}`);
    if (t.evaluadas) for (const [n, x] of Object.entries(g)) if (n !== 'todas' && (x.evaluadas || x.sin_revisar)) s.push(`   ${n}: ${x.evaluadas && x.evaluadas < GRUPO ? `menos de ${GRUPO} evaluadas` : porcentaje(x)}`);
  }
  s.push('', 'CUF', `QR y CUF impreso leídos iguales por el programa: ${r.cuf.iguales} de ${r.cuf.de}${Object.keys(r.cuf.resto).length ? `. Las demás: ${c(r.cuf.resto)}` : ''}`, `Discrepancias: ${pocas(r.cuf.discrepancias)}. Sin resolver por Contabilidad o Gerencia: ${pocas(r.cuf.sin_resolver)}`, `Con un QR que no es del SIN: ${pocas(r.cuf.qr_de_otra_direccion)}`, `QR completos: ${r.cuf.qr_completos}. Largo de su final (largo: facturas): ${c(r.cuf.largo_final)}`, `QR iguales al CUF impreso, comparados por una persona: ${r.cuf.confirmadas_a_mano}`, `Regla de los 15 caracteres: ${r.cuf.regla_de_15}. Es una estadística: no valida ninguna factura`);
  return s.join('\n');
}
