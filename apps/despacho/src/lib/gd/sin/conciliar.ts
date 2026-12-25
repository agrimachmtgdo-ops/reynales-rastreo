/**
 * Concilia en el propio equipo las facturas leídas con el archivo de ventas del SIN. Empareja solo por el CUF completo e idéntico; el número y la fecha
 * apenas sugieren. Un respaldo de anulación sin CUF se vincula por criterios auxiliares solo si señalan una única factura que el SIN ya tiene anulada. Lo que dice cada fuente se guarda por separado: ninguna corrige ni completa a la otra. No valida, no anula y no sale del equipo.
 */
import { leerCuf, limpiarCuf } from '../lectura/cuf.ts';
import { cufElegido, cufFirme, discrepa, enlaceCuf, resuelta } from '../lectura/resumen.ts';
import { cufDe, esAnulacion, mercadoDe, relacionar, type Documento } from '../lectura/verificacion.ts';
import { estadoFiscal, filasCompletas, reconocer, texto, type Celda, type FilaCompleta } from './reporte.ts';

export type Resultado = 'Coincide' | 'Equivalente' | 'No coincide' | 'Falta en el PDF' | 'Falta en el SIN' | 'No se puede comprobar';
export interface Comparado { dato: string; sin: string | number | null; pdf: string | number | null; resultado: Resultado; detalle: string }
export type Situacion = 'conciliada' | 'observacion' | 'diferencia' | 'falta_pdf' | 'falta_sin' | 'duplicada' | 'revisar' | 'anulada';
export const SITUACION: Record<Situacion, string> = { conciliada: 'Conciliada', observacion: 'Conciliada con observación', diferencia: 'Con diferencias', falta_pdf: 'Falta el PDF', falta_sin: 'No está en el SIN', duplicada: 'Duplicada', revisar: 'Por revisar', anulada: 'Anulada según el SIN' };
/** quincena: 1, 2 o 0 si no se puede ubicar. */
export interface Renglon { quincena: 0 | 1 | 2; situacion: Situacion; fila: FilaCompleta | null; doc: Documento | null; campos: Comparado[]; notas: string[]; diferencia: number | null; /** Los respaldos de su anulación, con el CUF completo e idéntico, y los que quizá sean suyos. */ respaldos: Documento[]; quiza: Documento[]; /** Vinculados sin el CUF: por criterios auxiliares sin ambigüedad, o por una persona. */ auxiliares: { doc: Documento; por: string }[] }
export interface Conciliacion { mes: string; renglones: Renglon[]; otros_meses: number; pdf_de_otros_meses: Documento[]; titulos: string[]; avisos: string[]; facturas: Documento[]; /** Los respaldos de anulación distintos. */ respaldos: Documento[] }

const plano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase();
const pegado = (t: string) => plano(t).replace(/[^A-Z0-9]/g, '');
const numero = (t: string) => t.trim().replace(/^0+(?=\d)/, ''); const centavos = (n: number) => Math.round(n * 100);
const SOCIEDADES: [RegExp, string][] = [[/SOCIEDADANONIMACERRADA$/, 'SAC'], [/SOCIEDADPORACCIONESSIMPLIFICADA$/, 'SAS'], [/SOCIEDADDERESPONSABILIDADLIMITADA$/, 'SRL'], [/EMPRESAINDIVIDUALDERESPONSABILIDADLIMITADA$/, 'EIRL'], [/SOCIEDADANONIMA$/, 'SA'], [/LIMITADA$/, 'LTDA']];
const palabras = (t: string) => plano(t).replace(/\b([A-Z])\.(?=[A-Z]\b)/g, '$1').replace(/[^A-Z0-9]+/g, ' ').trim();
/** El nombre como se compara: sin acentos, puntuación ni espacios repetidos, y con la sigla de la sociedad. El que está escrito en cada fuente se conserva aparte. */
export const nombreComparable = (t: string): string => { const p = palabras(t); for (const [re, sigla] of [[/ SOCIEDAD ANONIMA CERRADA$/, ' SAC'], [/ SOCIEDAD POR ACCIONES SIMPLIFICADA$/, ' SAS'], [/ SOCIEDAD DE RESPONSABILIDAD LIMITADA$/, ' SRL'], [/ EMPRESA INDIVIDUAL DE RESPONSABILIDAD LIMITADA$/, ' EIRL'], [/ SOCIEDAD ANONIMA$/, ' SA'], [/ (COMPANIA|CIA) LIMITADA$/, ' CIA LTDA'], [/ LIMITADA$/, ' LTDA']] as [RegExp, string][]) if (re.test(p)) return p.replace(re, sigla); return p; };
const abreviada = (t: string) => { const p = pegado(t); const s = SOCIEDADES.find(([re]) => re.test(p)); return s ? p.replace(s[0], s[1]) : p; };

function comparar(dato: string, sin: string | number | null, pdf: string | number | null, igual: () => [Resultado, string]): Comparado {
  const vacio = (x: string | number | null) => x === null || x === ''; const [resultado, detalle]: [Resultado, string] = vacio(sin) && vacio(pdf) ? ['No se puede comprobar', 'No figura en ninguno'] : vacio(sin) ? ['Falta en el SIN', ''] : vacio(pdf) ? ['Falta en el PDF', ''] : igual(); return { dato, sin, pdf, resultado, detalle };
}
export function razonesSociales(sin: string, pdf: string): [Resultado, string] {
  const [a, b] = [pegado(sin), pegado(pdf)]; if (a === b) return ['Coincide', sin.trim() === pdf.trim() ? '' : palabras(sin) === palabras(pdf) ? 'Cambian las mayúsculas, los acentos o la puntuación' : 'Cambia dónde van los espacios: una palabra está partida o dos están juntas']; if (abreviada(sin) === abreviada(pdf)) return ['Equivalente', 'Cambia la forma de escribir el tipo de sociedad'];
  const [x, y] = [nombreComparable(sin), nombreComparable(pdf)]; if (x === y) return ['Equivalente', 'Cambia la forma de escribir el tipo de sociedad'];
  return ['No coincide', a.startsWith(b) ? 'El PDF tiene solo el comienzo del nombre del SIN' : b.startsWith(a) ? 'El SIN tiene solo el comienzo del nombre del PDF' : 'Son nombres distintos'];
}
/** Los datos de una factura en las dos fuentes. El importe se compara en bolivianos y al centavo. */
function campos(f: FilaCompleta, x: Documento, respaldada: boolean): Comparado[] {
  const d = x.datos!; const k = leerCuf(cufDe(x)); const e = estadoFiscal(f.estado); const exporta = f.exportacion === null ? null : f.exportacion > 0; const mercado = mercadoDe(x); const importe = /^-?\d+(\.\d+)?$/.test(f.importe) ? Number(f.importe) : null;
  const conCuf = (igual: boolean, delCuf: boolean): [Resultado, string] => [igual && delCuf ? 'Coincide' : 'No coincide', delCuf ? '' : 'El CUF dice otra cosa'];
  const id = (t: string) => pegado(t).replace(/^0+(?=.)/, '');
  return [
    comparar('Número', f.numero, d.numero, () => conCuf(numero(f.numero) === numero(d.numero), numero(f.numero) === k?.numero)),
    comparar('Fecha', f.fecha, d.fecha_emision, () => conCuf(f.fecha === d.fecha_emision, f.fecha === k?.fecha)),
    comparar('Identificación del comprador', [f.comprador_nit, f.complemento].filter(Boolean).join('-'), d.comprador_nit, () => (id(f.comprador_nit + f.complemento) === id(d.comprador_nit) ? ['Coincide', ''] : f.complemento && id(f.comprador_nit) === id(d.comprador_nit) ? ['Equivalente', 'El PDF no trae el complemento'] : ['No coincide', ''])),
    comparar('Razón social', f.comprador, d.comprador, () => razonesSociales(f.comprador, d.comprador)),
    comparar('Mercado', exporta === null ? '' : exporta ? 'Exportación o exenta' : 'Nacional', mercado, () => (/^Otra/.test(mercado) ? ['No se puede comprobar', 'El CUF es de otra clase de factura'] : [/^Exportación/.test(mercado) === exporta ? 'Coincide' : 'No coincide', ''])),
    comparar('Importe en Bs', importe, d.total_bob, () => { const dif = centavos(d.total_bob!) - centavos(importe!); return dif === 0 ? ['Coincide', ''] : ['No coincide', f.descuento && -dif === centavos(f.descuento) ? 'La diferencia es igual al descuento que informa el SIN' : '']; }),
    comparar('Estado fiscal', e ? { V: 'Válida', A: 'Anulada', C: 'En contingencia', L: 'Libre consignación' }[e]! : f.estado, d.anulada || respaldada ? 'Anulada' : 'Sin señal de anulación', () => (e === 'V' ? [d.anulada || respaldada ? 'No coincide' : 'Coincide', d.anulada || respaldada ? 'Aquí figura anulada y en el SIN, válida' : ''] : e === 'A' ? [d.anulada || respaldada ? 'Coincide' : 'No coincide', d.anulada || respaldada ? '' : 'El SIN la anuló y el PDF no lo dice'] : ['No se puede comprobar', 'Contabilidad decide qué efecto tiene ese estado'])),
  ];
}
/**
 * Un respaldo sin CUF completo contra una factura anulada del SIN. Hace falta el número y otros dos datos iguales, y ninguno que contradiga. Que haya una
 * sola posible, de los dos lados, lo mira quien llama.
 */
export function criteriosAuxiliares(f: FilaCompleta, a: Documento): { iguales: string[]; contra: string[] } {
  const d = a.datos!; const k = leerCuf(f.autorizacion); const propio = leerCuf(cufDe(a)); const iguales: string[] = []; const contra: string[] = []; const mira = (dato: string, x: string | number | undefined | null, y: string | number | undefined | null, igual = x === y) => { if (x === undefined || x === null || x === '' || y === undefined || y === null || y === '') return; (igual ? iguales : contra).push(dato); }; const id = (t: string) => pegado(t).replace(/^0+(?=.)/, '');
  if (propio && enlaceCuf({ qr: '', texto: limpiarCuf(f.autorizacion), huella: '', igual: '', resolvio: '', marcas: {} }, a) === 'distinto') contra.push('CUF'); mira('número', numero(f.numero), d.numero && numero(d.numero)); mira('fecha de emisión', f.fecha, d.fecha_emision); mira('sucursal', k && String(k.sucursal), d.sucursal); mira('punto de venta', k && String(k.puntoVenta), d.punto_venta); mira('emisor', k?.nit, d.emisor_nit);
  mira('identificación del comprador', id(f.comprador_nit + f.complemento), id(d.comprador_nit), [id(f.comprador_nit + f.complemento), id(f.comprador_nit)].includes(id(d.comprador_nit))); if (d.comprador) mira('razón social', f.comprador, d.comprador, razonesSociales(f.comprador, d.comprador)[0] !== 'No coincide'); if (/^-?\d+(\.\d+)?$/.test(f.importe)) mira('importe', centavos(Number(f.importe)), d.total_bob === null ? null : centavos(d.total_bob));
  if (d.fecha_anulacion && f.fecha && d.fecha_anulacion < f.fecha) contra.push('fecha de anulación'); return { iguales, contra };
}
/** Los que de verdad distinguen una factura: el emisor es siempre el mismo, y la sucursal y el punto de venta valen juntos como uno solo. */
const peso = (xs: string[]) => xs.filter((x) => !['número', 'emisor', 'sucursal', 'punto de venta'].includes(x)).length + (xs.includes('sucursal') && xs.includes('punto de venta') ? 1 : 0);
const FISCALES = ['Número', 'Fecha', 'Identificación del comprador', 'Mercado', 'Importe en Bs', 'Estado fiscal'];
export const quincenaDe = (fecha: string): 0 | 1 | 2 => (!/^\d{4}-\d\d-\d\d$/.test(fecha) ? 0 : Number(fecha.slice(8)) <= 15 ? 1 : 2);

/** Los meses que trae el archivo, el que más filas tiene primero. */
export function mesesDe(filas: Celda[][]): string[] {
  const t = reconocer(filas); if (!t || t.faltan.length || t.repetidas.length) return []; const n: Record<string, number> = {}; for (const f of filasCompletas(filas, t)) if (quincenaDe(f.fecha)) n[f.fecha.slice(0, 7)] = (n[f.fecha.slice(0, 7)] ?? 0) + 1; return Object.keys(n).sort((a, b) => n[b]! - n[a]! || a.localeCompare(b));
}
export function conciliar(xs: Documento[], filas: Celda[][], mes: string): Conciliacion {
  const t = reconocer(filas); if (!t) throw new Error('No se encontró el renglón de los títulos del Registro de Ventas del SIN.'); if (t.faltan.length || t.repetidas.length) throw new Error(`${t.faltan.length ? `Faltan columnas: ${t.faltan.join(', ')}. ` : ''}${t.repetidas.length ? `Columnas repetidas: ${t.repetidas.join(', ')}. ` : ''}No se supone cuál es cada una.`);
  const todas = filasCompletas(filas, t); const delMes = todas.filter((f) => !quincenaDe(f.fecha) || f.fecha.startsWith(mes)); const rel = relacionar(xs); const facturas = xs.filter((x) => !esAnulacion(x)); const unicas = facturas.filter((x) => x.leida && !rel.get(x)!.repite); const respaldos = xs.filter((x) => esAnulacion(x) && !rel.get(x)!.repite);
  const comoDoc = (f: FilaCompleta) => ({ qr: '', texto: limpiarCuf(f.autorizacion), huella: '', igual: '' as const, resolvio: '' as const, marcas: {} });
  // El CUF del SIN es otra fuente: si es idéntico de punta a punta, vale con el largo que tenga.
  const mismo = (cuf: string, y: Documento) => !!leerCuf(cuf) && cufElegido(y) === cuf; const usados = new Set<Documento>(); const r: Renglon[] = []; const vistos = new Map<string, number>(); const nombre = (x: Documento) => `la factura ${x.n} (${x.archivo})`;
  // Primero se emparejan todas: así, lo que apenas se parece no se confunde con lo que ya tiene su par.
  const pares = new Map<FilaCompleta, Documento>(); for (const f of delMes) { const c = limpiarCuf(f.autorizacion); const x = unicas.find((y) => !usados.has(y) && mismo(c, y)); if (x) { pares.set(f, x); usados.add(x); } if (c && !vistos.has(c)) vistos.set(c, f.fila); }
  // Los respaldos sin CUF completo: primero lo que vinculó una persona; después, los criterios auxiliares, si señalan una sola factura anulada y un solo respaldo.
  const anuladas = delMes.filter((f) => !f.corrida && estadoFiscal(f.estado) === 'A' && vistos.get(limpiarCuf(f.autorizacion)) === f.fila); const aux = new Map<FilaCompleta, { doc: Documento; por: string }[]>(); const pide = respaldos.filter((a) => a.datos && !leerCuf(cufElegido(a))?.habitual); const pon = (f: FilaCompleta, doc: Documento, por: string) => aux.set(f, [...(aux.get(f) ?? []), { doc, por }]);
  const sinRespaldo = (f: FilaCompleta) => !respaldos.some((a) => mismo(limpiarCuf(f.autorizacion), a)); const manual = new Set<Documento>(); for (const a of respaldos) if (a.vinculo) { const f = anuladas.find((x) => limpiarCuf(x.autorizacion) === a.vinculo!.cuf); if (f && !mismo(a.vinculo.cuf, a)) { pon(f, a, `Vinculada por ${a.vinculo.quien}, que comparó los dos documentos`); manual.add(a); } }
  const candidatas = new Map(pide.filter((a) => !manual.has(a)).map((a) => [a, anuladas.filter((f) => sinRespaldo(f) && !aux.has(f)).flatMap((f) => { const k = criteriosAuxiliares(f, a); return k.iguales.includes('número') && !k.contra.length && peso(k.iguales) >= 2 ? [{ f, k }] : []; })]));
  for (const [a, cs] of candidatas) if (cs.length === 1 && [...candidatas].filter(([, y]) => y.some((z) => z.f === cs[0]!.f)).length === 1) pon(cs[0]!.f, a, `Vinculada por criterios auxiliares: coinciden ${cs[0]!.k.iguales.join(', ')}`);
  for (const f of delMes) {
    const cuf = comoDoc(f); const e = estadoFiscal(f.estado); const x = pares.get(f) ?? null; const notas: string[] = []; const primera = vistos.get(cuf.texto); const k = leerCuf(cuf.texto); const quincena = quincenaDe(f.fecha);
    const suyos = respaldos.filter((a) => mismo(cuf.texto, a)); const auxiliares = aux.get(f) ?? []; const yaVinculado = (a: Documento) => [...aux.values()].some((xs) => xs.some((x) => x.doc === a)); const quiza = respaldos.filter((a) => !suyos.includes(a) && !yaVinculado(a) && (enlaceCuf(cuf, a) === 'posible' || (!cufDe(a) && !!a.datos?.numero && numero(a.datos.numero) === numero(f.numero)))); const sinLeer = respaldos.filter((a) => !cufDe(a) && !a.datos?.numero && !yaVinculado(a));
    const pone = (situacion: Situacion, cs: Comparado[] = [], diferencia: number | null = null) => { r.push({ quincena, situacion, fila: f, doc: x, campos: cs, notas, diferencia, respaldos: suyos, quiza, auxiliares }); };
    if (f.corrida) { notas.push('La fila trae más celdas que títulos: sus columnas están corridas y no se compara'); pone('revisar'); continue; }
    if (cuf.texto && primera !== f.fila) { notas.push(`Mismo CUF que la fila ${primera} del archivo del SIN`); pone('duplicada'); continue; }
    if (!quincena) notas.push('La fecha del SIN no se entiende'); if (!k?.habitual) notas.push(k ? `El final del CUF tiene ${k.control.length} caracteres y no los 15 habituales. ${x ? 'Es idéntico en el SIN y en el PDF' : 'No se descarta por eso'}` : 'El CUF del SIN no se descifra');
    if (e === 'A') notas.push(suyos.length ? `Respaldo de anulación comprobado: documento ${suyos.map((a) => a.n).join(', ')}` : auxiliares.length ? auxiliares.map((a) => `${a.por}: documento ${a.doc.n}`).join('. ') : quiza.length ? `Respaldo de anulación por comprobar: puede ser el documento ${quiza.map((a) => a.n).join(', ')}` : sinLeer.length ? `Respaldo de anulación por comprobar: ${sinLeer.length === 1 ? 'hay uno' : `hay ${sinLeer.length}`} sin número ni CUF legibles` : 'Sin respaldo de anulación entre los documentos');
    if (!x) {
      const posibles = unicas.filter((y) => !usados.has(y) && (enlaceCuf(cuf, y) === 'posible' || (!!y.datos?.numero && numero(y.datos.numero) === numero(f.numero) && y.datos.fecha_emision === f.fecha))); if (posibles.length) notas.push(`Puede ser ${posibles.map(nombre).join(' o ')}, pero el CUF no es completo e idéntico: compárelas`); if (e === 'A') notas.push('No hay PDF de la factura');
      if (!['V', 'A'].includes(e)) notas.push(e ? 'Contabilidad decide qué efecto tiene ese estado' : 'Estado vacío o desconocido'); pone(e === 'A' ? 'anulada' : posibles.length || !['V', 'A'].includes(e) ? 'revisar' : 'falta_pdf'); continue;
    }
    const cs = campos(f, x, suyos.length + auxiliares.length > 0); const importe = cs.find((c) => c.dato === 'Importe en Bs')!; const diferencia = typeof importe.sin === 'number' && typeof importe.pdf === 'number' ? (centavos(importe.pdf) - centavos(importe.sin)) / 100 : null;
    const mal = cs.some((c) => FISCALES.includes(c.dato) && c.resultado === 'No coincide'); const falta = cs.some((c) => FISCALES.includes(c.dato) && c.resultado === 'Falta en el PDF'); if (falta) notas.push('Al PDF le falta un dato fiscal: no se da por conciliada'); const duda = cs.some((c) => !['Coincide', 'Equivalente'].includes(c.resultado)); if (x.parcial) notas.push('Hay páginas del PDF que no se pudieron leer'); if (!e) notas.push('Estado vacío o desconocido');
    pone(e === 'A' ? 'anulada' : e !== 'V' || !quincena ? 'revisar' : mal ? 'diferencia' : falta ? 'revisar' : duda || x.parcial ? 'observacion' : 'conciliada', cs, diferencia);
  }
  const lejos: Documento[] = [];
  for (const x of facturas) {
    if (usados.has(x)) continue; const rep = rel.get(x)!.repite; const fecha = x.datos?.fecha_emision || leerCuf(cufDe(x))?.fecha || ''; const q = quincenaDe(fecha); if (x.leida && q && !fecha.startsWith(mes)) { lejos.push(x); continue; }
    const notas = !x.leida ? ['No se pudo leer el archivo'] : rep ? [`Es la misma que ${nombre(rep)}`] : !cufDe(x) ? ['No se leyó su CUF: no se puede buscar en el SIN'] : discrepa(x) && !resuelta(x) ? ['El QR y el CUF impreso no dicen lo mismo: resuélvalo antes de conciliar'] : !cufFirme(x) ? [`El final de su CUF tiene ${leerCuf(cufDe(x))!.control.length} caracteres y no está en el SIN: puede estar recortado`] : []; const casi = notas.length ? undefined : delMes.find((f) => !pares.has(f) && enlaceCuf(comoDoc(f), x) === 'posible'); if (casi) notas.push(`Su CUF empieza igual que el de la fila ${casi.fila} del SIN y no es idéntico: compárelos`); const otra = notas.length ? undefined : todas.find((f) => !delMes.includes(f) && mismo(limpiarCuf(f.autorizacion), x));
    r.push({ quincena: q, situacion: rep ? 'duplicada' : notas.length ? 'revisar' : 'falta_sin', fila: null, doc: x, campos: [], notas: otra ? [`El SIN la tiene con otra fecha: ${otra.fecha.split('-').reverse().join('/')}, fila ${otra.fila}`] : notas, diferencia: null, respaldos: rel.get(x)!.anulaciones, quiza: rel.get(x)!.posibles, auxiliares: [] });
  }
  const emisores = new Set(delMes.flatMap((f) => leerCuf(f.autorizacion)?.nit ?? [])); const ajenas = unicas.filter((x) => { const k = leerCuf(cufDe(x)); return k && emisores.size && !emisores.has(k.nit); });
  return { mes, renglones: r, otros_meses: todas.length - delMes.length, pdf_de_otros_meses: lejos, titulos: filas[t.titulos]!.map((c) => texto(c)), facturas, respaldos, avisos: [...(emisores.size > 1 ? ['El archivo del SIN trae facturas de más de un emisor.'] : []), ...(ajenas.length ? [`Son de otro emisor: ${ajenas.map(nombre).join(', ')}.`] : [])] };
}

export type EstadoConciliacion = 'conciliado' | 'observaciones' | 'pendiente';
export const ESTADO_CONCILIACION: Record<EstadoConciliacion, string> = { conciliado: 'CONCILIADO', observaciones: 'CONCILIADO CON OBSERVACIONES', pendiente: 'PENDIENTE DE RESOLVER' };
export interface Cuentas { total: number; situaciones: Record<Situacion, number>; validas: number; sin_bs: number; pdf_bs: number; diferencia_bs: number; campos: Record<string, { bien: number; de: number }> }
export type Mercado = 'Nacional' | 'Exportación' | 'Por clasificar';
/** El mercado, si el SIN y el CUF no se contradicen. Lo exento que no es de exportación queda por clasificar. */
export function mercadoDeRenglon(x: Renglon): Mercado {
  const cuf = leerCuf(x.fila?.autorizacion) ?? (x.doc ? leerCuf(cufDe(x.doc)) : null); const delCuf = cuf?.sector === 3 ? 'Exportación' : cuf?.sector === 1 ? 'Nacional' : ''; const e = x.fila?.exportacion ?? null; const delSin = e === null ? delCuf : e > 0 ? 'Exportación' : 'Nacional'; return delCuf && delCuf === delSin ? delCuf : 'Por clasificar';
}
/** Las ventas vigentes: lo que el SIN tiene como válido, una vez cada CUF. Una anulada, una duplicada o un estado por decidir no entra en ningún total. */
export const vigente = (x: Renglon): boolean => !!x.fila && !x.fila.corrida && x.situacion !== 'duplicada' && estadoFiscal(x.fila.estado) === 'V';
/** quincena: 1, 2, 0 (sin ubicar) o null para el mes entero. mercado: null para todos. */
export function cuentas(c: Conciliacion, quincena: 0 | 1 | 2 | null, mercado: Mercado | null = null): Cuentas {
  const rs = c.renglones.filter((x) => (quincena === null || x.quincena === quincena) && (mercado === null || mercadoDeRenglon(x) === mercado)); const vale = rs.filter(vigente); const suma = (ns: (number | null | undefined)[]) => ns.reduce<number>((s, n) => s + centavos(n ?? 0), 0) / 100; const bs = (x: Renglon) => (Number.isFinite(Number(x.fila!.importe)) ? Number(x.fila!.importe) : 0);
  const situaciones = Object.fromEntries(Object.keys(SITUACION).map((k) => [k, rs.filter((x) => x.situacion === k).length])) as Record<Situacion, number>; const campos: Cuentas['campos'] = {}; for (const x of rs) if (x.situacion !== 'anulada') for (const k of x.campos) { const v = (campos[k.dato] ??= { bien: 0, de: 0 }); v.de++; if (k.resultado === 'Coincide' || k.resultado === 'Equivalente') v.bien++; }
  return { total: rs.length, situaciones, validas: vale.length, sin_bs: suma(vale.map(bs)), pdf_bs: suma(vale.map((x) => x.doc?.datos?.total_bob)), diferencia_bs: suma(vale.map((x) => (x.doc?.datos?.total_bob ?? 0) - bs(x))), campos };
}
export function estadoDe(c: Conciliacion): EstadoConciliacion {
  const s = cuentas(c, null).situaciones; if (!c.renglones.length || s.diferencia || s.falta_pdf || s.falta_sin || s.revisar || c.renglones.some((x) => x.situacion === 'duplicada' && x.fila)) return 'pendiente';
  return s.observacion || s.duplicada || c.avisos.length || c.renglones.some((x) => x.situacion === 'anulada' && !x.respaldos.length && !x.auxiliares.length) ? 'observaciones' : 'conciliado';
}
