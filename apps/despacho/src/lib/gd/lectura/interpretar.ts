/**
 * De palabras con su posición a los datos de la factura. Sirve igual para el texto del PDF y para lo que entrega el OCR. No adivina: lo que
 * no encuentra queda vacío y lo completa la persona. Es una función pura: se prueba sin navegador ni red.
 */
import { leerCuf, limpiarCuf } from './cuf.ts';
import { detalle, type Columna } from './detalle.ts';
import { cifra, decimalesDe, llano, renglones, separador, type Celda, type LineaLeida, type Pagina, type Renglon } from './texto.ts';

export { cifra, renglones, separador } from './texto.ts';
export type { LineaLeida, Pagina, Palabra } from './texto.ts';
export interface DatosLeidos {
  cuf: string; cufs: { n: number; cuf: string }[]; emisor_nit: string; numero: string; fecha_emision: string; comprador: string; comprador_nit: string; moneda: 'BOB' | 'USD' | ''; tipo_cambio: number | null; incoterm: string;
  mercaderia: number | null; flete_nacional: number | null; flete_internacional: number | null; otros_gastos: number | null; descuento: number | null; total: number | null; total_bob: number | null; lineas: LineaLeida[];
  /** Un respaldo de anulación no es una factura: no se registra ni se cuenta como venta. anulada: es la factura, con «ANULADA» escrito encima. */
  documento: 'factura' | 'anulacion'; anulada: boolean; fecha_anulacion: string; motivo_anulacion: string; /** En un respaldo sin CUF o sin número: cómo está hecho, sin sus datos. */ rotulos?: string[];
  /** Solo se leen en un respaldo de anulación: sirven para reconocer su factura si no trae el CUF. */ sucursal?: string; punto_venta?: string;
  /** Lo que está impreso, tal cual, y de dónde salió cada gasto y subtotal: para comparar, no para calcular. */
  exportacion: boolean; moneda_impresa: string; tipo_cambio_impreso: string; subtotal: number | null; gastos: { rotulo: string; valor: number; campo: string }[]; notas: string[];
}
/** Un CUF más largo que los vistos hasta ahora seguiría en el renglón de abajo: en su misma columna, sin rótulo y después de un renglón lleno. */
function colaDe(rs: Renglon[], k: number, rotulo: { x0: number }, junto: string): string {
  const hexa = (t: string) => /^[0-9A-F ]+$/.test(llano(t)); const ultimo = rs[k]!.celdas.filter((z) => hexa(z.t) && z.x1 > rotulo.x0 - 20).at(-1); const x = rs[k + 1]; if (!ultimo || !x || x.y - rs[k]!.y > rs[k]!.h * 1.8) return '';
  const suyas = x.celdas.filter((z) => z.x1 > rotulo.x0 - 20); const sigue = suyas.length === 1 && hexa(suyas[0]!.t) && Math.abs(suyas[0]!.x0 - ultimo.x0) < 3 ? limpiarCuf(suyas[0]!.t) : ''; const largo = limpiarCuf(ultimo.t).length; return sigue && sigue.length <= largo && junto.length % largo === 0 && leerCuf(junto + sigue) ? sigue : '';
}
/** Busca el CUF junto a su rótulo. Suele venir partido en varias líneas: se unen hasta que se descifra. */
function buscarCuf(rs: Renglon[]): string {
  for (let i = 0; i < rs.length; i++) {
    const c = rs[i]!.celdas.find((x) => /AUTORIZACI|\bCUF\b/.test(llano(x.t))); if (!c) continue;
    const trozos: string[] = []; const mismo = llano(c.t).replace(/^.*?(AUTORIZACION|\bCUF\b)\s*[:.]?\s*/, '');
    if (/^[0-9A-F ]{4,}$/.test(mismo)) trozos.push(limpiarCuf(mismo));
    for (const x of rs[i]!.celdas) if (x.x0 > c.x0 && x !== c && /^[0-9A-F ]{4,}$/.test(llano(x.t))) trozos.push(limpiarCuf(x.t));
    for (let k = i; k <= Math.min(i + 6, rs.length - 1); k++) {
      if (k > i) { const x = rs[k]!.celdas.filter((z) => /^[0-9A-F ]{3,}$/.test(llano(z.t)) && z.x1 > c.x0 - 20).map((z) => limpiarCuf(z.t)); if (x.length) trozos.push(...x); else if (trozos.length) break; }
      const junto = trozos.join(''); if (junto.length >= 50 && leerCuf(junto)?.habitual) return junto + colaDe(rs, k, c, junto);
    }
    const junto = trozos.join(''); if (junto.length >= 30) return junto.slice(0, 80);
  }
  return '';
}

const MONEDAS: [string, RegExp][] = [['USD', /\bUSD\b|\bUS ?\$|\$ ?US\b|DOLAR(ES)?\b(?! *(CANAD|AUSTRAL))/], ['BOB', /\bBOB\b|BOLIVIANO|\bBS\b/], ['EUR', /\bEUR(OS?)?\b/], ['PEN', /\bPEN\b|\bSOL(ES)?\b/], ['BRL', /\bBRL\b|\bREAL(ES)?\b/], ['ARS', /\bARS\b|PESOS? ARGENTINO/], ['CLP', /\bCLP\b|PESOS? CHILENO/], ['COP', /\bCOP\b|PESOS? COLOMBIANO/]];
export const monedaDe = (t: string): string => MONEDAS.find(([, re]) => re.test(llano(t)))?.[0] ?? '';

/** El tipo de cambio impreso puede usar otro separador que el resto. Con tres decimales, «11.674» se puede leer de dos maneras: se devuelven ambas. */
function tasas(t: string, decimal: ',' | '.'): number[] {
  const x = t.replace(/[.,]+$/, ''); const m = /^(\d+)([.,])(\d+)$/.exec(x); if (!m) { const n = cifra(x, decimal); return n === null ? [] : [n]; }
  const conDecimales = Number(`${m[1]}.${m[3]}`); return m[3]!.length !== 3 ? [conDecimales] : m[2] === decimal ? [conDecimales, Number(m[1]! + m[3]!)] : [Number(m[1]! + m[3]!), conDecimales];
}
/** El que resulta de dividir los dos totales impresos. Sirve para contrastar el leído; nunca lo reemplaza. */
export const cambioImplicito = (d: Pick<DatosLeidos, 'total' | 'total_bob'>): number | null => (d.total && d.total_bob ? d.total_bob / d.total : null);
/** ¿Ese tipo de cambio explica el total en bolivianos, contando que puede estar impreso con pocos decimales? */
export const cambioCuadra = (tasa: number, total: number, bob: number, decimales: number): boolean => Math.abs(total * tasa - bob) <= 0.0101 + total * 0.5 * 10 ** -Math.max(2, decimales);

/** Busca el valor de un rótulo: a su derecha, en la misma celda o en la siguiente, o apenas arriba o abajo. Nunca salta a otro rótulo del renglón. */
function valorDe(rs: Renglon[], rotulo: RegExp, sirve: (t: string) => string): string {
  for (let i = 0; i < rs.length; i++) for (const [k, c] of rs[i]!.celdas.entries()) {
    const m = rotulo.exec(llano(c.t)); if (!m) continue; const junto = sirve(c.t.slice(m.index + m[0].length)); if (junto) return junto; const al = rs[i]!.celdas[k + 1]; const v = al ? sirve(al.t) : ''; if (v) return v;
    for (const z of [rs[i + 1], rs[i - 1], rs[i + 2]]) if (z && Math.abs(z.y - rs[i]!.y) < rs[i]!.h * 2.8) for (const w of z.celdas) if (w.x0 >= c.x0 - 4 && w.x0 < (al && al.x0 > c.x1 ? al.x0 : c.x1 + rs[i]!.h * 14)) { const q = sirve(w.t); if (q) return q; }
  }
  return '';
}

const COMPRADOR = /^(NOMBRE ?\/ ?RAZON SOCIAL|RAZON SOCIAL|SENOR(ES)?|NOMBRE|CLIENTE|COMPRADOR|IMPORTADOR)(\s*\([^)]*\))?\s*:?\s*/;
/** Otro rótulo del encabezado: ahí termina el nombre, a su derecha o hacia abajo. */
const OTRO_ROTULO = /^[^:]{2,45}:|^(NIT|CI|CEX|COD|CODIGO|FECHA|LUGAR|DIRECCION|DOMICILIO|INCOTERM|MONEDA|TIPO DE CAMBIO|PUERTO|PAIS|TELEFONO|NANDINA|CANTIDAD|DESCRIPCION|DETALLE)\b/;
const DOMICILIO = /^(AV|AVDA|AVENIDA|CALLE|CLL|CRA|CARRERA|JR|JIRON|PJ|PASAJE|KM|CARRETERA|URB|MZA?|PARQUE INDUSTRIAL)\b[. ]/;
/**
 * La razón social completa. Una larga se parte en varios renglones, y su rótulo puede quedar arriba, al medio o llevar debajo su traducción entre
 * paréntesis. Se junta lo que sigue en la misma columna hasta el próximo rótulo. No se completa con nada que no esté impreso ahí.
 */
function razonSocial(rs: Renglon[]): string {
  for (const [i, r] of rs.entries()) for (const c of r.celdas) {
    const m = COMPRADOR.exec(llano(c.t)); if (!m) continue;
    const pegado = c.t.slice(m[0].length).trim(); const esRotulo = (z: Celda) => OTRO_ROTULO.test(llano(z.t)); const cerca = [rs[i - 1], r, rs[i + 1]].filter((x): x is Renglon => !!x && Math.abs(x.y - r.y) < r.h * 1.3);
    // En la columna del valor, lo que hay antes del próximo rótulo o de un hueco grande. A la izquierda: si hay un rótulo, ese renglón ya es de otro dato.
    const lado = (x: Renglon, desde: number) => {
      const zs = x.celdas.filter((z) => z.x0 >= desde); const mio: Celda[] = []; for (const z of zs) { if (esRotulo(z) || (mio.length && z.x0 - mio.at(-1)!.x1 > x.h * 4)) break; mio.push(z); }
      return { y: x.y, h: x.h, mio, rotulo: x.celdas.some((z) => z.x0 < desde && z.x1 > c.x0 - r.h && !/^\(|\)$/.test(z.t)) };
    };
    const propio = pegado ? '' : lado(r, c.x1).mio.map((z) => z.t).join(' '); const inicio = pegado ? c.x0 + ((c.x1 - c.x0) * m[0].length) / Math.max(1, c.t.length) : Math.min(Infinity, ...cerca.flatMap((x) => lado(x, c.x1).mio.slice(0, 1).map((z) => z.x0))); if (inicio === Infinity) continue;
    const sigue = (paso: 1 | -1) => {
      const ls: { y: number; h: number; t: string }[] = []; let previo = { y: r.y, h: r.h };
      for (let k = i + paso; rs[k] && ls.length < 7; k += paso) {
        const l = lado(rs[k]!, inicio - r.h * 0.7); const salto = Math.abs(l.y - previo.y); if (l.rotulo || salto > Math.max(previo.h, r.h) * 2.2) break; if (!l.mio.length || l.mio[0]!.x0 > inicio + r.h * 1.5) continue;
        const t = l.mio.map((z) => z.t).join(' '); if (/^\(/.test(t) || (DOMICILIO.test(llano(t)) && /\d|S\/N/i.test(t)) || !/\p{L}/u.test(t)) break; ls.push({ y: l.y, h: l.h, t }); previo = l;
      } return ls;
    };
    const abajo = sigue(1); let arriba = pegado ? [] : sigue(-1);
    // Lo de arriba solo es suyo si el rótulo está al medio: sin nada en su renglón, o con tantos renglones arriba como abajo.
    if ((pegado || propio) && arriba.length !== abajo.length) arriba = [];
    // Un salto más grande que el de sus propios renglones separa un dato del siguiente.
    const saltos = abajo.map((l, k) => l.y - (k ? abajo[k - 1]!.y : pegado || propio ? r.y : arriba[0]?.y ?? r.y)); const corte = saltos.findIndex((x, k) => k > 0 && x > Math.min(...saltos.slice(0, k)) * 1.25);
    const t = [...arriba.reverse().map((l) => l.t), pegado || propio, ...(corte < 0 ? abajo : abajo.slice(0, corte)).map((l) => l.t)].filter(Boolean).join(' ').replace(/\s+/g, ' ').replace(/(\p{L})- (?=\p{L}{2})/gu, '$1-').trim(); if (t) return t.slice(0, 200);
  }
  return '';
}

const EMPIEZA = /^(SUB ?-?TOTAL|TOTAL|DESCUENTO|MONTO|IMPORTE|FLETE|TRANSPORTE|SEGURO|GASTO|COSTO|OTROS|PRECIO|VALOR)/;
/** Renglones con su importe a la derecha. Un rótulo largo se parte en dos o tres renglones y la cifra queda en uno solo: aquí se vuelve a juntar. */
function partidas(rs: Renglon[], decimal: ',' | '.'): { rotulo: string; valor: number | null }[] {
  const r: { rotulo: string; valor: number | null }[] = []; let previos: Renglon[] = [];
  const cola = (x: Renglon) => { const u = x.celdas.at(-1)!; const v = cifra(u.t, decimal); if (v !== null) return { v, resto: x.celdas.slice(0, -1) }; const m = /^(.*?[^\d.,])\s*(\d[\d.,]*)$/.exec(u.t); const w = m ? cifra(m[2], decimal) : null; return w === null || /[/-]\s*$/.test(m![1]!) ? null : { v: w, resto: [...x.celdas.slice(0, -1), { ...u, t: m![1]!.trim() }] }; };
  const suyo = (cs: { t: string }[]) => { const i = cs.findIndex((c) => EMPIEZA.test(llano(c.t))); return (i >= 0 ? cs.slice(i) : cs.filter((c) => !/^SON\b/.test(llano(c.t)))).map((c) => c.t).join(' ').trim(); };
  const abre = (t: string) => (t.match(/\(/g)?.length ?? 0) - (t.match(/\)/g)?.length ?? 0);
  rs.forEach((x, i) => {
    const c = cola(x); if (!c) { r.push({ rotulo: x.t, valor: null }); previos.push(x); return; }
    let t = suyo(c.resto); const pegado = (a: Renglon | undefined, b: Renglon) => !!a && Math.abs(a.y - b.y) < b.h * 1.75;
    // Le falta el comienzo: es la continuación del renglón de arriba.
    for (let k = previos.length - 1; k >= 0 && (!EMPIEZA.test(llano(t)) || abre(t) < 0); k--) { const a = previos[k]!; const b = previos[k + 1] ?? x; const u = suyo(a.celdas); if (!pegado(a, b) || /DESGLOSE|EXPENSES/.test(llano(u)) || (!EMPIEZA.test(llano(u)) && k === 0 && t)) break; t = `${u} ${t}`.trim(); }
    // Le falta el final: sigue en el de abajo.
    for (let k = i + 1; k < Math.min(i + 3, rs.length) && abre(t) > 0; k++) { const a = rs[k]!; if (cola(a) || !pegado(a, rs[k - 1]!)) break; t = `${t} ${a.t}`; }
    r.push({ rotulo: t, valor: c.v }); previos = [];
  });
  return r;
}

const suma = (...xs: (number | null)[]) => Math.round(xs.reduce<number>((s, x) => s + (x ?? 0), 0) * 100) / 100;
/** En un respaldo de anulación el CUF puede estar en cualquier lugar y sin su rótulo: vale solo si se descifra y está completo. */
function cufSuelto(rs: Renglon[]): string {
  const ts = rs.flatMap((r) => r.t.split(/[^0-9A-Fa-f]+/)).filter((x) => x.length >= 8); for (let i = 0; i < ts.length; i++) { let j = ''; for (let k = i; k < Math.min(i + 5, ts.length); k++) { j += ts[k]!; if (leerCuf(j)?.habitual) return limpiarCuf(j); } } return '';
}

const ROTULOS = new Set('A AL ANULACION ANULADA ANULADO ANULAR AUTORIZACION BS CI CEX CLIENTE COD CODIGO COMPLEMENTO CONSTANCIA CONTROL CUF CUFD DE DEL DIGITAL DOCUMENTO EL ELECTRONICA EMISION EMISOR EN ESTADO FACTURA FACTURACION FECHA FISCAL HORA IDENTIFICACION IMPORTE IMPUESTOS LA LINEA MODALIDAD MONTO MOTIVO N NACIONALES NIT NO NOMBRE NRO NUMERO O PUNTO RAZON RECEPCION REGISTRO REPORTE RESPUESTA SECTOR SERVICIO SIAT SIN SISTEMA SOCIAL SOLICITUD SUCURSAL TIPO TOTAL TRANSACCION USUARIO VALIDA VENTA VERIFICACION Y'.split(' '));
/** Cómo está hecho un documento, sin copiar sus datos: quedan solo palabras de esta lista, que son de formulario; lo demás se dice qué es. */
export function sinDatos(rs: Renglon[]): string[] {
  const forma = (t: string) => { const x = llano(t).replace(/^[^A-Z0-9]+|[^A-Z0-9:]+$/g, ''); if (!x) return ''; const p = x.replace(/:$/, ''); return ROTULOS.has(p) ? x : /^\d+$/.test(p) ? `[${p.length} dígitos]` : /^\d{1,4}[/-]\d{1,2}[/-]\d{1,4}$/.test(p) ? '[fecha]' : /^\d{1,2}:\d\d(:\d\d)?$/.test(p) ? '[hora]' : /^[\d.,]+$/.test(p) ? '[cifra]' : /^[0-9A-F]{10,}$/.test(p) ? `[código de ${p.length}]` : '[texto]'; };
  return rs.map((r) => r.celdas.map((c) => c.t.split(/\s+|(?<=\p{L}:)|(?<=\p{L})\/(?=\p{L})/u).map(forma).filter(Boolean).join(' ').replace(/\[texto\]( \[texto\])+/g, '[texto]')).filter(Boolean).join(' | ')).filter(Boolean).slice(0, 80);
}

export function interpretar(paginas: Pagina[]): DatosLeidos {
  const d: DatosLeidos = {
    cuf: '', cufs: [], emisor_nit: '', numero: '', fecha_emision: '', comprador: '', comprador_nit: '', moneda: '', tipo_cambio: null, incoterm: '', mercaderia: null, flete_nacional: null, flete_internacional: null, otros_gastos: null, descuento: null, total: null, total_bob: null, lineas: [],
    documento: 'factura', anulada: false, fecha_anulacion: '', motivo_anulacion: '', exportacion: false, moneda_impresa: '', tipo_cambio_impreso: '', subtotal: null, gastos: [], notas: [],
  };
  const todo = paginas.map((p) => ({ n: p.n, rs: renglones(p), palabras: p.palabras })); const decimal = separador(todo.flatMap((p) => p.rs.flatMap((r) => r.celdas.map((c) => c.t.replace(/[^\d.,]/g, '')))));
  d.exportacion = todo.some((p) => p.rs.some((r) => /COMERCIAL DE EXPORTACION/.test(llano(r.t)))); const monedas = { campo: '', total: '', detalle: '' }; let cols: Columna[] | null = null; let deducido = false; let lecturasCambio: number[] = []; let hojaDeFactura = false; let hojaDeAnulacion = false;
  for (const { n, rs, palabras } of todo) {
    const todoTexto = rs.map((r) => llano(r.t)).join('\n'); const dice = /\bANULAD[AO]\b|\bANULACION\b/.test(todoTexto);
    const k = buscarCuf(rs) || (dice ? cufSuelto(rs) : ''); if (k && !d.cufs.some((x) => x.cuf === k)) d.cufs.push({ n, cuf: k }); // el de cada página: un archivo puede traer más de una factura
    const t = detalle(rs, decimal, cols); if (t) { d.lineas.push(...t.lineas); cols = t.cols; deducido ||= t.deducido; }
    // La hoja que habla de una anulación y no es una factura es su respaldo. En la factura misma, «ANULADA» es un sello o su estado, solo en su renglón.
    const esFactura = /DERECHO A CREDITO FISCAL/.test(todoTexto) || !!t; if (esFactura) hojaDeFactura = true; if (dice && !esFactura) hojaDeAnulacion = true; if (esFactura && [...palabras, ...rs.flatMap((r) => r.celdas)].some((c) => /^(FACTURA |ESTADO ?:? ?)?ANULAD[AO]$/.test(llano(c.t).trim()))) d.anulada = true;
    d.comprador ||= razonSocial(rs); d.motivo_anulacion ||= valorDe(rs, /MOTIVO( (DE )?(LA )?ANULACION)?\s*:?/, (x) => x.replace(/^[\s:]+/, '').trim()).slice(0, 200);
    const cambio = valorDe(rs, /TIPO DE CAMBIO[^\d:=]*:?/, (x) => { const m = /^[^\d]*?(?:1\s*[^\d=]{1,12}=\s*[^\d]{0,6})?(\d[\d.,]*)/.exec(x); return m && !/[A-Z]{3,}[^=]*$/.test(llano(x.slice(0, x.indexOf(m[1]!))).replace(/OFICIAL|USD|BOB|DOLAR|EXCHANGE|RATE/g, '')) ? m[1]! : ''; });
    if (cambio && !d.tipo_cambio_impreso) { d.tipo_cambio_impreso = cambio; lecturasCambio = tasas(cambio, decimal); }
    const campo = valorDe(rs, /^(TIPO DE )?MONEDA[^:]*:?/, (x) => (monedaDe(x) ? x.replace(/^[\s:]+/, '').trim() : '')); if (campo && !monedas.campo) { monedas.campo = monedaDe(campo); d.moneda_impresa = campo.slice(0, 60); }
    rs.forEach((r, i) => {
      if (t && i >= t.desde && i < t.hasta) return;
      const l = llano(r.t); const uno = (re: RegExp) => re.exec(l)?.[1]?.trim() ?? '';
      if (!d.emisor_nit) d.emisor_nit = uno(/(?:^|\s)NIT\s*:?\s+(\d{5,13})\b/);
      if (!d.numero) d.numero = uno(/(?:FACTURA|\bNRO|\bNUMERO)[^\d]{0,14}?N?\s*[°º.O]*\s*:?\s+(\d{1,10})\b/);
      const f = /FECHA[^\d]{0,25}(\d{1,2})[/-](\d{1,2})[/-](\d{4})/.exec(l); if (f) { const v = `${f[3]}-${f[2]!.padStart(2, '0')}-${f[1]!.padStart(2, '0')}`; if (/ANULACION|SOLICITUD/.test(f[0])) d.fecha_anulacion ||= v; else d.fecha_emision ||= v; }
      r.celdas.forEach((c, k) => {
        const u = llano(c.t); const resto = (re: RegExp) => { const m = re.exec(u); if (!m) return null; const x = c.t.slice(m[0].length).trim(); return x || r.celdas[k + 1]?.t || ''; };
        if (!d.comprador_nit) d.comprador_nit = (resto(/^(NIT ?\/ ?CI ?\/ ?CEX|NIT ?\/ ?CI|NRO\.? ?DOCUMENTO|DOCUMENTO)\s*:?\s*/) ?? '').slice(0, 30);
      });
      if (!d.incoterm) d.incoterm = uno(/INCOTERM[^:]*:?\s+([A-Z]{3})\b/);
    });
    let zona: 'nacional' | 'internacional' | '' = '';
    for (const { rotulo, valor: v } of partidas(t ? rs.slice(t.hasta) : rs, decimal)) {
      const l = llano(rotulo); if (/(COSTOS|GASTOS)[^\d]*INTERNACIONALES/.test(l) && !v) zona = 'internacional'; else if (/(COSTOS|GASTOS)[^\d]*NACIONALES/.test(l) && !v) zona = 'nacional'; if (v === null) continue;
      const pone = (campo: string) => { if (v) d.gastos.push({ rotulo: rotulo.slice(0, 120), valor: v, campo }); }; const m = monedaDe(rotulo);
      if (/TOTAL DETALLE/.test(l)) { d.mercaderia = v; monedas.detalle ||= m === 'BOB' ? '' : m; }
      else if (/^SUB ?-?TOTAL/.test(l)) { if (!/FOB|GASTOS|COSTOS/.test(l)) { d.subtotal = v; monedas.detalle ||= m === 'BOB' ? '' : m; } pone('subtotal'); zona = ''; }
      else if (/TOTAL GENERAL|^TOTAL\b|MONTO TOTAL/.test(l) && !/FOB|GASTOS|COSTOS/.test(l)) { if (m === 'BOB') d.total_bob = v; else { d.total ??= v; monedas.total ||= m; } zona = ''; }
      else if (/TOTAL/.test(l)) { pone('subtotal'); zona = ''; }
      else if (/^DESCUENTO/.test(l)) d.descuento = v || d.descuento;
      else if (zona && v) {
        // Un acumulado no es un gasto, aunque su rótulo no diga «total»: lo delata que sea exactamente la suma de lo anterior, o que nombre un valor y no un servicio.
        const gasto = /FLETE|TRANSPORTE|SEGURO|MANIPUL|ADUAN|COMISION|DESPACHO|ALMACEN|INSPEC|CERTIFIC|GASTO|COSTO/.test(l); const previo = suma(d.mercaderia, d.flete_nacional, d.flete_internacional, d.otros_gastos); const acumula = !!previo && centavos(previo, v) === 0;
        if (!gasto && (acumula || /\b(VALOR|PRECIO|FOB|CIF|CFR|CPT|CIP|FCA|DAP)\b/.test(l))) { pone('subtotal'); d.notas.push(`«${rotulo.slice(0, 60)}» ${acumula ? 'repite la suma de lo anterior' : 'es un valor acumulado'}: no se tomó como gasto.`); }
        else if (!/\p{L}{3}/u.test(rotulo)) { pone('sin rótulo'); d.notas.push(`Hay un importe sin rótulo entre los gastos: ${v}. No se sumó.`); }
        else { const c = /FLETE|TRANSPORTE/.test(l) ? (zona === 'nacional' ? 'flete_nacional' : 'flete_internacional') : 'otros_gastos'; d[c] = suma(d[c], v); pone(c); }
      }
    }
  }
  d.cuf = d.cufs[0]?.cuf ?? ''; if (deducido) d.notas.push('No se leyeron los títulos de la tabla: los renglones se reconocieron porque cantidad por precio da el importe. Compárelos con el original.');
  if (hojaDeAnulacion) { if (hojaDeFactura) d.anulada = true; else { d.documento = 'anulacion'; if (!d.cuf || !d.numero) d.rotulos = todo.flatMap((p) => sinDatos(p.rs));
    const de = (re: RegExp) => { for (const { rs } of todo) { const v = valorDe(rs, re, (x) => /^[\s:N°ºO.]*(CASA MATRIZ|\d{1,4})\b/.exec(llano(x))?.[1] ?? ''); if (v) return v === 'CASA MATRIZ' ? '0' : String(Number(v)); } return ''; }; d.sucursal = de(/^(CODIGO (DE )?)?SUCURSAL\b/) || (todo.some(({ rs }) => rs.some((r) => /^CASA MATRIZ\b/.test(llano(r.t)))) ? '0' : ''); d.punto_venta = de(/PUNTO (DE )?VENTA\b/);
    if (d.total === null && d.total_bob === null) for (const { rs } of todo) { const v = valorDe(rs, /^(IMPORTE|MONTO)( TOTAL)?( DE LA FACTURA)?( ?\(?(BS\.?|BOB|BOLIVIANOS)\)?)?\s*:?/, (x) => (cifra(x.replace(/^[\s:]+/, ''), decimal) === null ? '' : x.replace(/^[\s:]+/, ''))); if (v) { d.total_bob = cifra(v, decimal); break; } } } }
  // Moneda de origen: la que dicen los rótulos. Si se contradicen, no se elige.
  const dichas = [...new Set([monedas.campo, monedas.total, monedas.detalle].filter(Boolean))]; const una = dichas.length === 1 ? dichas[0]! : ''; if (dichas.length > 1) d.notas.push(`La moneda figura de más de una manera: ${dichas.join(' y ')}.`);
  if (una && !d.moneda_impresa) d.moneda_impresa = una; if (una === 'USD' || una === 'BOB') d.moneda = una; else if (una) d.notas.push(`La factura está en ${d.moneda_impresa}: el sistema solo registra dólares y bolivianos.`);
  if (!d.exportacion && !una && d.total_bob !== null) d.moneda = 'BOB'; if (d.moneda === 'BOB') { d.total ??= d.total_bob; d.total_bob ??= d.total; } // en una exportación, el total en bolivianos nunca pasa por el total en divisa
  // Tipo de cambio: lo impreso. Si se puede leer de dos maneras, la que explica los dos totales; si ninguna los explica, la usual del documento.
  if (lecturasCambio.length) { const bien = d.total && d.total_bob ? lecturasCambio.filter((x) => cambioCuadra(x, d.total!, d.total_bob!, x === Math.trunc(x) ? 0 : 3)) : []; d.tipo_cambio = lecturasCambio.length > 1 && bien.length === 1 ? bien[0]! : lecturasCambio[0]!; if (lecturasCambio.length > 1 && bien.length !== 1) d.notas.push(`El tipo de cambio impreso, ${d.tipo_cambio_impreso}, se puede leer como ${lecturasCambio.map((x) => x.toLocaleString('es-BO', { maximumFractionDigits: 5, useGrouping: false })).join(' o como ')}: compárelo con el original.`); }
  if (d.exportacion && d.mercaderia === null && d.lineas.length && d.lineas.every((x) => x.importe !== null)) d.mercaderia = suma(...d.lineas.map((x) => x.importe));
  return d;
}

const centavos = (a: number, b: number) => Math.round(Math.abs(a - b) * 100);
const quiza = (a: number, b: number) => (centavos(a, b) === 1 ? ' Un centavo puede ser redondeo.' : '');
const f2 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
type Cuentas = Pick<DatosLeidos, 'total' | 'flete_nacional' | 'flete_internacional' | 'otros_gastos' | 'descuento' | 'lineas'>;
/** Lo que deberían sumar los renglones, los gastos y el descuento. */
export const totalEsperado = (d: Cuentas): number => suma(...d.lineas.map((x) => x.importe), d.flete_nacional, d.flete_internacional, d.otros_gastos, -(d.descuento ?? 0));
export const importeEsperado = (x: LineaLeida): number | null => (x.cantidad === null || x.precio === null ? null : Math.round((x.cantidad * x.precio - x.descuento) * 100) / 100);
/** Aviso inmediato en pantalla, desde un centavo; la base repite estas cuentas al guardar y es la que cuenta. */
export function noCuadra(d: Cuentas): string[] {
  const r: string[] = [];
  d.lineas.forEach((x, i) => { const debe = importeEsperado(x); if (debe !== null && x.importe !== null && centavos(debe, x.importe)) r.push(`Renglón ${i + 1}: cantidad por precio da ${f2(debe)} y dice ${f2(x.importe)}.${quiza(debe, x.importe)}`); });
  if (d.total !== null && d.lineas.length) { const e = totalEsperado(d); if (centavos(e, d.total)) r.push(`Los renglones, con gastos y descuento, suman ${f2(e)} y el total dice ${f2(d.total)}.${quiza(e, d.total)}`); }
  return r;
}
/** Lo que falta o no concuerda en una factura, dicho para la persona. No corrige nada. */
export function observar(d: DatosLeidos): string[] {
  if (d.documento === 'anulacion') return []; const r = [...d.notas]; if (d.anulada) r.push('Dice «ANULADA»: no debe contarse como venta.');
  d.lineas.forEach((l, i) => { const falta = [l.cantidad === null ? 'la cantidad' : '', l.precio === null ? 'el precio' : ''].filter(Boolean); if (falta.length) r.push(`Renglón ${i + 1}: no se leyó ${falta.join(' ni ')}. Complételo con el original.${l.cantidad === null && l.precio && l.importe !== null ? ` El importe entre el precio da ${((l.importe + l.descuento) / l.precio).toLocaleString('es-BO', { maximumFractionDigits: 5 })}.` : ''}`); });
  if (!d.lineas.length) r.push('No se leyó ningún renglón de productos: compárelo con el original.'); if (d.exportacion && !d.moneda && !d.notas.some((x) => /moneda|está en/.test(x))) r.push('No se identificó la moneda de origen.');
  if (d.exportacion && d.total === null) r.push(d.total_bob === null ? 'No se identificó el total.' : 'No se identificó el total en la moneda de origen: solo el total en bolivianos.');
  const i = cambioImplicito(d); if (d.moneda !== 'BOB' && i !== null) { const n = (x: number) => x.toLocaleString('es-BO', { maximumFractionDigits: 5, useGrouping: false }); if (d.tipo_cambio === null) r.push(`No se leyó el tipo de cambio. Los dos totales implican ${n(i)}.`); else if (!cambioCuadra(d.tipo_cambio, d.total!, d.total_bob!, decimalesDe(d.tipo_cambio_impreso))) r.push(`El tipo de cambio leído es ${n(d.tipo_cambio)}, y los dos totales implican ${n(i)}. No se corrigió: compárelo con el original.`); }
  return r;
}
