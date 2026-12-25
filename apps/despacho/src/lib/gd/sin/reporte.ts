/**
 * El reporte de ventas del SIN, ya convertido en filas y celdas. Dos usos, sin red ni pantalla:
 *   filasSin    las filas que se comparan con las facturas registradas (gd_sin_comparar)
 *   estructura  cómo es el archivo, SIN sus datos: títulos, tipos, formatos y conteos. Nunca un NIT, un CUF, un nombre, un número ni un importe
 * Las columnas se reconocen por su título. Si falta una, se dice; no se supone por su posición.
 */
import { leerCuf } from '../lectura/cuf.ts';
import { cifra, separador } from '../lectura/interpretar.ts';

export type Celda = string | number | boolean | Date | null | undefined;
type Clave = 'fecha' | 'numero' | 'autorizacion' | 'importe' | 'estado';
export interface FilaSin { fila: number; autorizacion: string; numero: string; fecha: string; importe: string; estado: string }

const llano = (t: Celda) => (typeof t === 'string' ? t : '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim();
const CLAVES: Record<Clave, { nombre: string; es: RegExp }> = {
  fecha: { nombre: 'Fecha de la factura', es: /^FECHA( DE)?( LA)?( FACTURA| EMISION)?$/ },
  numero: { nombre: 'N° de la factura', es: /^(N|NO|NRO|NUM|NUMERO)( DE)?( LA)? FACTURA$/ },
  autorizacion: { nombre: 'Código de autorización', es: /^((N|NO|NRO|NUMERO|COD|CODIGO)( DE)? AUTORIZACION|CUF)$/ },
  importe: { nombre: 'Importe total de la venta', es: /^IMPORTE TOTAL( DE)?( LA)?( VENTA)?$/ },
  estado: { nombre: 'Estado', es: /^ESTADO( DE LA)?( FACTURA)?$/ },
};
/** Las que además usa la conciliación local. Si falta una, su dato no se compara; no impide lo demás. */
type Otra = 'comprador_nit' | 'complemento' | 'comprador' | 'exportacion' | 'descuento';
const OTRAS: Record<Otra, RegExp> = { comprador_nit: /^NIT CI( CEX)?( DEL)? CLIENTE$/, complemento: /^COMPLEMENTO$/, comprador: /^NOMBRE O RAZON SOCIAL$/, exportacion: /^EXPORTACIONES Y OPERACIONES EXENTAS$/, descuento: /^DESCUENTOS BONIFICACIONES Y REBAJAS SUJETAS AL IVA$/ };
/** Las 24 columnas del Registro de Ventas Estándar, según la guía del SIN. */
const TITULOS = ['N', 'ESPECIFICACION', 'FECHA DE LA FACTURA', 'N DE LA FACTURA', 'CODIGO DE AUTORIZACION', 'NIT CI CLIENTE', 'COMPLEMENTO', 'NOMBRE O RAZON SOCIAL', 'IMPORTE TOTAL DE LA VENTA', 'IMPORTE ICE', 'IMPORTE IEHD', 'IMPORTE IPJ', 'TASAS', 'OTROS NO SUJETOS AL IVA', 'EXPORTACIONES Y OPERACIONES EXENTAS', 'VENTAS GRAVADAS A TASA CERO', 'SUBTOTAL', 'DESCUENTOS BONIFICACIONES Y REBAJAS SUJETAS AL IVA', 'IMPORTE GIFT CARD', 'IMPORTE BASE PARA DEBITO FISCAL', 'DEBITO FISCAL', 'ESTADO', 'CODIGO DE CONTROL', 'TIPO DE VENTA'];
/** Los mismos de gd_estados_fiscales en la base, que es la que decide. */
const ESTADOS: [string, RegExp][] = [['V', /^(V|VALID[AO])$/], ['A', /^(A|ANULAD[AO])$/], ['C', /^(C|(EMITIDA EN )?CONTINGENCIA)$/], ['L', /^(L|LIBRE CONSIGNACION)$/]];

/** Texto separado por punto y coma, coma, barra o tabulación, con comillas. */
export function separarTexto(t: string): { separador: string; filas: string[][] } {
  const s = t.replace(/^\ufeff/, ''); const linea = s.split(/\r?\n/).slice(0, 30).join('\n'); const cuenta = (c: string) => linea.split(c).length;
  const sep = [';', '|', '\t', ','].reduce((a, b) => (cuenta(b) > cuenta(a) ? b : a)); const filas: string[][] = []; let fila: string[] = []; let celda = ''; let dentro = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!;
    if (dentro) { if (c !== '"') celda += c; else if (s[i + 1] === '"') { celda += '"'; i++; } else dentro = false; }
    else if (c === '"' && !celda) dentro = true; else if (c === sep) { fila.push(celda); celda = ''; }
    else if (c === '\n') { fila.push(celda.replace(/\r$/, '')); filas.push(fila); fila = []; celda = ''; } else celda += c;
  }
  if (celda || fila.length) { fila.push(celda.replace(/\r$/, '')); filas.push(fila); }
  return { separador: { ';': 'punto y coma', '|': 'barra', '\t': 'tabulación', ',': 'coma' }[sep]!, filas };
}

const vacia = (c: Celda) => c === null || c === undefined || (typeof c === 'string' && !c.trim());
export interface Tabla { titulos: number; columnas: Partial<Record<Clave, number>>; faltan: string[]; repetidas: string[]; cuerpo: { n: number; c: Celda[] }[] }
/** Busca el renglón de los títulos entre los primeros treinta: el que tenga más títulos conocidos, y al menos tres. */
export function reconocer(filas: Celda[][]): Tabla | null {
  let mejor = -1; let puntos = 2;
  filas.slice(0, 30).forEach((f, i) => { const p = f.filter((c) => { const t = llano(c); return t && (TITULOS.includes(t) || Object.values(CLAVES).some((k) => k.es.test(t))); }).length; if (p > puntos) { puntos = p; mejor = i; } });
  if (mejor < 0) return null;
  const columnas: Tabla['columnas'] = {}; const faltan: string[] = []; const repetidas: string[] = [];
  for (const [k, { nombre, es }] of Object.entries(CLAVES) as [Clave, { nombre: string; es: RegExp }][]) { const d = filas[mejor]!.flatMap((c, i) => (es.test(llano(c)) ? [i] : [])); if (d.length === 1) columnas[k] = d[0]!; else (d.length ? repetidas : faltan).push(nombre); }
  return { titulos: mejor, columnas, faltan, repetidas, cuerpo: filas.slice(mejor + 1).map((c, i) => ({ n: mejor + 2 + i, c })).filter((x) => x.c.some((y) => !vacia(y))) };
}

/** «14/08/2026», una fecha de Excel o su número de serie. El día va primero; al revés no se adivina: se devuelve como vino y la base la observa. */
export function fechaSin(c: Celda): string {
  if (c instanceof Date) return Number.isNaN(c.getTime()) ? '' : c.toISOString().slice(0, 10);
  if (typeof c === 'number') return c > 40000 && c < 80000 ? new Date(Date.UTC(1899, 11, 30) + Math.floor(c) * 864e5).toISOString().slice(0, 10) : String(c);
  const t = typeof c === 'string' ? c.trim() : ''; const d = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})(?:[ T].*)?$/.exec(t); const i = /^(\d{4})[/-](\d{1,2})[/-](\d{1,2})(?:[ T].*)?$/.exec(t);
  const [a, m, dia] = d ? [d[3]!, d[2]!, d[1]!] : i ? [i[1]!, i[2]!, i[3]!] : ['', '', '']; if (!a || Number(m) > 12) return t;
  return `${a}-${m.padStart(2, '0')}-${dia.padStart(2, '0')}`;
}
/** Una celda como texto, tal como vino. */
export const texto = (c: Celda) => (c === null || c === undefined ? '' : c instanceof Date ? fechaSin(c) : String(c).trim());

export function filasSin(t: Tabla): { filas: FilaSin[]; sin_datos: number } {
  const { fecha, numero, autorizacion, importe, estado } = t.columnas as Record<Clave, number>; const decimal = separador(t.cuerpo.map((x) => (typeof x.c[importe] === 'string' ? (x.c[importe] as string).trim() : '')));
  // Un renglón sin fecha, número ni autorización es un total o un pie: no es una factura, pero se cuenta.
  const son = t.cuerpo.filter((x) => ![fecha, numero, autorizacion].every((k) => vacia(x.c[k])));
  return { sin_datos: t.cuerpo.length - son.length, filas: son.map(({ n, c }) => { const v = c[importe]; const i = typeof v === 'number' ? v : cifra(texto(v), decimal); return { fila: n, autorizacion: texto(c[autorizacion]), numero: texto(c[numero]), fecha: fechaSin(c[fecha]), importe: i === null ? texto(v) : i.toFixed(8).replace(/\.?0+$/, ''), estado: texto(c[estado]) }; }) };
}

/** Una fila con todo lo que se compara y, en `celdas`, lo que vino en el archivo sin tocar. */
export interface FilaCompleta extends FilaSin { comprador_nit: string; complemento: string; comprador: string; exportacion: number | null; descuento: number | null; celdas: Celda[]; /** Tiene más celdas que títulos: sus columnas están corridas. */ corrida: boolean }
export function filasCompletas(filas: Celda[][], t: Tabla): FilaCompleta[] {
  const titulos = filas[t.titulos]!; const de = (re: RegExp) => { const d = titulos.flatMap((c, i) => (re.test(llano(c)) ? [i] : [])); return d.length === 1 ? d[0]! : -1; }; const o = Object.fromEntries(Object.entries(OTRAS).map(([k, re]) => [k, de(re)])) as Record<Otra, number>;
  const decimal = separador(t.cuerpo.flatMap((x) => [t.columnas.importe!, o.exportacion, o.descuento].map((k) => texto(x.c[k])))); const n = (c: Celda) => (typeof c === 'number' ? c : cifra(texto(c), decimal));
  const celdas = new Map(t.cuerpo.map((x) => [x.n, x.c])); return filasSin(t).filas.map((f) => { const c = celdas.get(f.fila)!; return { ...f, comprador_nit: texto(c[o.comprador_nit]), complemento: texto(c[o.complemento]), comprador: texto(c[o.comprador]), exportacion: n(c[o.exportacion]), descuento: n(c[o.descuento]), celdas: c, corrida: c.slice(titulos.length).some((x) => !vacia(x)) }; });
}
/** V, A, C, L o vacío si no se reconoce. */
export const estadoFiscal = (t: string): string => ESTADOS.find(([, re]) => re.test(llano(t)))?.[0] ?? '';

type Cuenta = Record<string, number>;
const contar = (xs: (string | number)[]): Cuenta => { const r: Cuenta = {}; for (const x of xs) r[x] = (r[x] ?? 0) + 1; return r; };
const tipo = (c: Celda) => (vacia(c) ? 'vacías' : c instanceof Date ? 'fecha de Excel' : typeof c === 'number' ? 'número' : typeof c === 'boolean' ? 'sí o no' : 'texto');
/** La forma de una fecha o una cifra escrita como texto, sin sus dígitos. Un texto con letras no se describe: solo se dice que lo es. */
function forma(c: Celda): string | null {
  if (typeof c === 'number') return Number.isInteger(c) ? 'entero' : `con ${String(c).split('.')[1]?.length ?? 0} decimales`;
  const t = typeof c === 'string' ? c.trim() : ''; if (!t) return null;
  if (/^\d{1,2}([/.-])\d{1,2}\1\d{4}$/.test(t)) return `99${/\D/.exec(t)![0]}99${/\D/.exec(t)![0]}9999`; if (/^\d{4}([/-])\d{1,2}\1\d{1,2}$/.test(t)) return `9999${t[4]}99${t[4]}99`; if (/^\d{1,4}[/-]\d{1,2}[/-]\d{1,4}[ T]\d/.test(t)) return 'fecha con hora';
  if (/^-?\d+$/.test(t)) return 'solo dígitos'; const m = /^-?\d[\d.,\s]*([.,])(\d+)$/.exec(t); if (m) return `${m[2]!.length} dígitos después de ${m[1] === ',' ? 'la última coma' : 'el último punto'}`; if (/^[0-9A-F]+$/i.test(t) && t.length > 12) return 'código de letras y dígitos'; return 'texto libre';
}
export interface Estructura {
  archivo: Record<string, string | number>; reconocido: boolean; mes?: { mes: string; filas: number; de_otros_meses: number }; renglones_antes_de_los_titulos: number; filas: number; filas_sin_datos: number; faltan: string[]; repetidas: string[];
  columnas: { n: number; titulo: string; en_la_guia: boolean; tipos: Cuenta; formatos: Cuenta }[];
  facturas?: { periodo: Cuenta; estados: Cuenta; cuf: { se_descifran: number; no_se_descifran: number; largo_del_final: Cuenta; numero_igual: number; fecha_igual: number; emisores_distintos: number; repetidos: number }; importes: Cuenta };
}
/**
 * Todo lo que sale de aquí son títulos, tipos, formas y conteos. Lo comprueba una prueba con datos ficticios. Con `mes` («2026-11», el que autorizó
 * Gerencia), lo que tiene fecha de otro mes no se analiza: solo se cuenta. Una fecha que no se entiende sí se analiza, porque interesa saberlo.
 */
export function estructura(filas: Celda[][], archivo: Estructura['archivo'], mes?: string): Estructura {
  const t = reconocer(filas); let delMes: Estructura['mes'];
  if (t && mes && t.columnas.fecha !== undefined) {
    const k = t.columnas.fecha; const fecha = (c: Celda[]) => { const x = fechaSin(c[k]); return /^\d{4}-\d{2}-\d{2}$/.test(x) ? x.slice(0, 7) : null; }; const antes = t.cuerpo.length;
    delMes = { mes, filas: t.cuerpo.filter((x) => fecha(x.c) === mes).length, de_otros_meses: 0 }; t.cuerpo = t.cuerpo.filter((x) => (fecha(x.c) ?? mes) === mes); delMes.de_otros_meses = antes - t.cuerpo.length;
  } const cuerpo = t?.cuerpo ?? filas.map((c, i) => ({ n: i + 1, c })).filter((x) => x.c.some((y) => !vacia(y))); const ancho = Math.max(0, ...cuerpo.map((x) => x.c.length), t ? filas[t.titulos]!.length : 0);
  const columnas = Array.from({ length: ancho }, (_, i) => {
    const titulo = t ? texto(filas[t.titulos]![i]) : ''; const l = llano(titulo); const guia = TITULOS.includes(l) || Object.values(CLAVES).some((k) => k.es.test(l)); const v = cuerpo.map((x) => x.c[i]);
    // Sin renglón de títulos, lo que hay arriba pueden ser datos: no se copia. Un título con muchos dígitos o muy largo, tampoco.
    return { n: i + 1, titulo: !titulo ? '(sin título)' : guia || (!/\d{3}/.test(titulo) && titulo.length <= 60) ? titulo : '(título no copiado: parece un dato)', en_la_guia: guia, tipos: contar(v.map(tipo)), formatos: contar(v.map(forma).filter((x): x is string => x !== null)) };
  });
  const r: Estructura = { archivo, reconocido: !!t, renglones_antes_de_los_titulos: t?.titulos ?? 0, filas: cuerpo.length, filas_sin_datos: 0, faltan: t?.faltan ?? Object.values(CLAVES).map((k) => k.nombre), repetidas: t?.repetidas ?? [], columnas };
  if (delMes) r.mes = delMes; if (!t || t.faltan.length || t.repetidas.length) return r;
  const { filas: f, sin_datos } = filasSin(t); const c = f.map((x) => ({ x, k: leerCuf(x.autorizacion) })); const bien = c.filter((y) => y.k); r.filas_sin_datos = sin_datos;
  const dia = (s: string) => (/^\d{4}-\d{2}-\d{2}$/.test(s) ? Number(s.slice(8)) : null); const meses = new Set(f.filter((x) => dia(x.fecha)).map((x) => x.fecha.slice(0, 7)));
  r.facturas = {
    periodo: { meses_distintos: meses.size, primera_quincena: f.filter((x) => (dia(x.fecha) ?? 99) <= 15).length, segunda_quincena: f.filter((x) => (dia(x.fecha) ?? 0) > 15).length, fechas_ilegibles: f.filter((x) => dia(x.fecha) === null).length },
    estados: contar(f.map((x) => (x.estado ? (ESTADOS.find(([, re]) => re.test(llano(x.estado)))?.[0] ?? (/^[A-Z]{1,3}$/.test(x.estado) ? `no reconocido «${x.estado}»` : 'no reconocido')) : 'vacío'))),
    cuf: { se_descifran: bien.length, no_se_descifran: c.length - bien.length, largo_del_final: contar(bien.map((y) => y.k!.control.length)), numero_igual: bien.filter((y) => y.x.numero.replace(/^0+(?=\d)/, '') === y.k!.numero).length, fecha_igual: bien.filter((y) => y.x.fecha === y.k!.fecha).length, emisores_distintos: new Set(bien.map((y) => y.k!.nit)).size, repetidos: c.length - new Set(c.map((y) => y.x.autorizacion.toUpperCase())).size },
    importes: contar(f.map((x) => (/^-?\d+(\.\d+)?$/.test(x.importe) ? (Number(x.importe) === 0 ? 'cero' : Number(x.importe) < 0 ? 'negativo' : 'positivo') : 'ilegible'))),
  };
  return r;
}
export const nombreMes = (m: string) => new Date(`${m}-15T00:00:00Z`).toLocaleDateString('es', { month: 'long', year: 'numeric', timeZone: 'UTC' });
/** El mismo contenido, para leerlo antes de entregarlo. */
export function estructuraEnTexto(e: Estructura): string {
  const c = (x: Cuenta) => Object.entries(x).map(([k, n]) => `${k.replaceAll('_', ' ')}: ${n}`).join(', ') || 'nada'; const s = ['ESTRUCTURA DEL ARCHIVO DE VENTAS DEL SIN', 'Solo títulos, tipos, formatos y conteos. No lleva NIT, CUF, nombres, números de factura ni importes.', ''];
  s.push(`Archivo: ${Object.entries(e.archivo).map(([k, v]) => `${k} ${v}`).join(', ')}`, `Renglones antes de los títulos: ${e.renglones_antes_de_los_titulos}`, `Filas: ${e.filas}, de las cuales ${e.filas_sin_datos} son totales o pies`, `Títulos reconocidos: ${e.reconocido ? 'sí' : 'no'}`); if (e.mes) s.push(`Filas con fecha de ${nombreMes(e.mes.mes)}: ${e.mes.filas}. De otros meses, que no se analizaron: ${e.mes.de_otros_meses}`);
  if (e.faltan.length) s.push(`Columnas que faltan: ${e.faltan.join(', ')}`); if (e.repetidas.length) s.push(`Columnas repetidas: ${e.repetidas.join(', ')}`);
  s.push('', 'COLUMNAS'); for (const x of e.columnas) s.push(`${x.n}. ${x.titulo}${x.en_la_guia ? '' : ' [no está en la guía del SIN]'}`, `   Tipos: ${c(x.tipos)}`, `   Formatos: ${c(x.formatos)}`);
  const f = e.facturas; if (f) s.push('', 'FACTURAS', `Período: ${c(f.periodo)}`, `Estados: ${c(f.estados)}`, `Importes: ${c(f.importes)}`, `CUF que se descifran: ${f.cuf.se_descifran}; que no: ${f.cuf.no_se_descifran}`, `Largo del final del CUF (largo: facturas): ${c(f.cuf.largo_del_final)}`, `Número igual al de su CUF: ${f.cuf.numero_igual}; fecha igual: ${f.cuf.fecha_igual}`, `Emisores distintos: ${f.cuf.emisores_distintos}; CUF repetidos: ${f.cuf.repetidos}`);
  return s.join('\n');
}
