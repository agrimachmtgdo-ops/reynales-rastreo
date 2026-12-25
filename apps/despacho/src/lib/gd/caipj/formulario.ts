/**
 * CAIPJ-03. Llena los formularios de ventas sobre la plantilla que entrega la empresa. Encuentra cada tabla por sus títulos, escribe en las filas vacías y
 * no agrega filas, hojas ni textos propios. Sale siempre como borrador, con uno de los dos precios: no presenta nada ni aprueba nada.
 */
import { abrirPlantilla, columna, letra, type HojaPlantilla } from './plantilla.ts';
import { PRODUCTOS_CAIPJ, type CodigoCaipj, type EstadoPrecio } from './referencias.ts';

/** Una venta nacional ya clasificada. fiscal_tm: precio por tonelada de la factura, en su moneda. */
export interface VentaFormulario { codigo: CodigoCaipj; nit: string; nombre: string; numero: string; fecha: string; tm: number | null; fiscal_tm: number | null; moneda: string; referencia_tm: number | null; moneda_referencia: string; estado_referencia: EstadoPrecio | '' }
/** El formulario va en dólares. Para pasar bolivianos hace falta el tipo de cambio y de dónde sale: el programa no trae ninguno. */
export interface PedidoFormulario { gestion: number; mes: number; quincena: 1 | 2; precio: 'fiscal' | 'referencia'; cambio?: { valor: number; fuente: string } | null }
export interface TablaLlena { hoja: string; codigo: CodigoCaipj; ventas: number; tm: number; total: number }
export interface Borrador { archivo: Uint8Array<ArrayBuffer>; nombre: string; tablas: TablaLlena[]; avisos: string[] }

const MESES = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'];
const norma = (t: string | number) => String(t).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim(); const redondo = (n: number, d: number) => Math.round((n + Number.EPSILON) * 10 ** d) / 10 ** d;
const COLUMNAS = { nit: /^(NIT CI|CI NIT)\b/, nombre: /^NOMBRE COMPLETO/, numero: /\bFACTURA$/, fecha: /^FECHA DE VENTA/, producto: /^PRODUCTO VENDIDO/, tm: /^CANTIDAD\b/, precio: /^PRECIO\b/, total: /^TOTAL\b/ } as const; type Col = keyof typeof COLUMNAS; const COLS = Object.keys(COLUMNAS) as Col[];
const PRODUCTO: [CodigoCaipj, RegExp][] = [['CAIPJ-HIS', /^HIS$|^HARINA (DE SOYA INTEGRAL|INTEGRAL)/], ['CAIPJ-ACS', /^ACS$|^ACEITE (CRUDO )?DE SOYA/], ['CAIPJ-EXP', /^(EXP|HES)$|EXPELLER/]]; const productoDe = (t: string) => PRODUCTO.find(([, r]) => r.test(norma(t)))?.[0] ?? null;
interface Tabla { codigo: CodigoCaipj; cols: Partial<Record<Col, string>>; filas: number[]; total: number; plana: boolean }
const vacia = (v: string | number) => v === '' || v === 0 || norma(v) === '' || norma(v) === 'SIN MOVIMIENTO';

/** Las tablas de venta de una hoja. Una de otro producto (cascarilla, aceite refinado) se deja como está. */
export function tablasDe(h: HojaPlantilla): Tabla[] {
  const ancho = 30; const fila = (n: number) => Array.from({ length: ancho }, (_, i) => ({ c: letra(i + 1), v: h.celda(letra(i + 1) + n).valor })).filter((x) => String(x.v).trim() !== ''); const r: Tabla[] = [];
  for (let n = 1; n <= h.filas; n++) {
    const f = fila(n); const cols: Tabla['cols'] = {}; for (const k of COLS) { const x = f.find((y) => COLUMNAS[k].test(norma(y.v))); if (x) cols[k] = x.c; } if (!cols.nit || !cols.numero || !cols.fecha || !cols.producto) continue;
    let titulo = ''; for (let i = n - 1; i >= 1 && !titulo; i--) titulo = String(fila(i)[0]?.v ?? ''); const codigo = productoDe(titulo || h.nombre); if (!codigo) continue; let total = n + 1; const primeras = [cols.nit, cols.nombre, cols.numero, cols.fecha, cols.producto].filter(Boolean) as string[];
    while (total <= h.filas && !primeras.some((c) => norma(h.celda(c + total).valor) === 'TOTAL')) total++; if (total > h.filas) throw new Error(`En «${h.nombre}» no se encuentra la fila TOTAL de ${PRODUCTOS_CAIPJ[codigo].nombre.toLowerCase()}.`);
    r.push({ codigo, cols, filas: Array.from({ length: total - n - 1 }, (_, i) => n + 1 + i), total, plana: norma(h.celda(cols.nit + n).valor).startsWith('CI NIT DEL') }); n = total;
  }
  return r;
}
const enDolares = (v: number, moneda: string, p: PedidoFormulario) => { if (moneda === 'USD') return v; if (moneda !== 'BOB') throw new Error(`No se sabe pasar ${moneda} a dólares.`); if (!p.cambio || !(p.cambio.valor > 0) || p.cambio.fuente.trim().length < 5) throw new Error('El formulario va en dólares. Escriba el tipo de cambio y de dónde sale.'); return redondo(v / p.cambio.valor, 6); };

export async function llenarFormulario(plantilla: Uint8Array, ventas: VentaFormulario[], p: PedidoFormulario): Promise<Borrador> {
  if (!Number.isInteger(p.mes) || p.mes < 1 || p.mes > 12 || (p.quincena !== 1 && p.quincena !== 2)) throw new Error('Elija el mes y la quincena.'); const mes = String(p.mes).padStart(2, '0'); const desde = `${p.gestion}-${mes}-${p.quincena === 1 ? '01' : '16'}`; const hasta = `${p.gestion}-${mes}-${p.quincena === 1 ? '15' : new Date(Date.UTC(p.gestion, p.mes, 0)).getUTCDate()}`;
  const suyas = ventas.filter((v) => v.fecha >= desde && v.fecha <= hasta).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.numero.localeCompare(b.numero, 'es', { numeric: true })); const avisos: string[] = [];
  for (const v of suyas) { if (v.tm === null) throw new Error(`La factura ${v.numero} no tiene su cantidad en toneladas.`); if ((p.precio === 'fiscal' ? v.fiscal_tm : v.referencia_tm) === null) throw new Error(p.precio === 'fiscal' ? `Falta el importe de la factura ${v.numero}.` : `Falta el precio de referencia para la factura ${v.numero}.`); if (!v.nit || !v.nombre) avisos.push(`Falta la identificación o el nombre del comprador en la factura ${v.numero}.`); }
  if (p.precio === 'referencia' && suyas.some((v) => v.estado_referencia !== 'aprobado')) avisos.push('El precio de referencia todavía no está aprobado.');
  const l = await abrirPlantilla(plantilla); const serie = (f: string) => Math.round((Date.parse(`${f}T00:00:00Z`) - Date.UTC(1899, 11, 30)) / 864e5) - l.desfase; const tablas: TablaLlena[] = []; let encontradas = 0;
  for (const h of l.hojas) {
    const ts = tablasDe(h); encontradas += ts.length; if (!ts.length) continue;
    for (const t of ts) {
      const vs = suyas.filter((v) => v.codigo === t.codigo); const c = t.cols; const nombre = PRODUCTOS_CAIPJ[t.codigo].nombre;
      const con = t.filas.find((n) => (['nit', 'nombre', 'numero', 'fecha', 'tm', 'precio'] as const).some((k) => c[k] && h.celda(c[k] + n).formula === null && !vacia(h.celda(c[k] + n).valor))); const soloFecha = con !== undefined && norma(h.celda((c.nombre ?? c.nit!) + con).valor) === 'SIN MOVIMIENTO'; if (con !== undefined && !soloFecha) throw new Error(`La plantilla ya trae datos en «${h.nombre}», fila ${con}. Use la plantilla vacía.`);
      if (vs.length > t.filas.length) throw new Error(`«${h.nombre}» tiene ${t.filas.length} filas y hay ${vs.length} ventas de ${nombre.toLowerCase()}. Hace falta una plantilla con más filas: el programa no las agrega.`); if (vs.length && COLS.some((k) => !c[k])) throw new Error(`A la tabla de ${nombre.toLowerCase()} en «${h.nombre}» le falta una columna: ${COLS.filter((k) => !c[k]).join(', ')}.`);
      let tm = 0; let total = 0;
      vs.forEach((v, i) => {
        const n = t.filas[i]!; const pone = (k: Col, x: string | number) => h.escribir(c[k]! + n, x); const cifra = (x: string, max: number) => (/^[1-9]\d*$/.test(x) && x.length <= max ? Number(x) : x); const precio = p.precio === 'fiscal' ? enDolares(v.fiscal_tm!, v.moneda, p) : enDolares(v.referencia_tm!, v.moneda_referencia, p); const importe = redondo(v.tm! * precio, 2);
        pone('nit', cifra(v.nit, 11)); pone('nombre', v.nombre); pone('numero', cifra(v.numero, 11)); pone('fecha', serie(v.fecha)); if (vacia(h.celda(c.producto! + n).valor)) pone('producto', nombre); pone('tm', v.tm!); pone('precio', precio); if (h.celda(c.total! + n).formula === null) pone('total', importe); tm += v.tm!; total += v.tm! * precio;
      });
      // La hoja plana dice «SIN MOVIMIENTO» en su primera fila, como en los informes históricos; el formulario impreso se deja en blanco.
      if (!vs.length && t.plana && t.filas.length) { const n = t.filas[0]!; for (const k of ['nit', 'nombre', 'producto'] as const) if (c[k]) h.escribir(c[k]! + n, 'SIN MOVIMIENTO'); if (c.fecha) h.escribir(c.fecha + n, serie(desde)); for (const k of ['numero', 'tm', 'precio', 'total'] as const) if (c[k] && h.celda(c[k] + n).formula === null) h.escribir(c[k] + n, 0); }
      if (vs.length && t.filas.some((n) => h.ocultas.has(n))) avisos.push(`La tabla de ${nombre.toLowerCase()} está en filas ocultas de «${h.nombre}»: muéstrelas para verla.`); tablas.push({ hoja: h.nombre, codigo: t.codigo, ventas: vs.length, tm: redondo(tm, 6), total: redondo(total, 2) });
      if (vs.length) { h.recalcular(); for (const [k, x, que] of [['tm', tm, 'las toneladas'], ['total', total, 'el importe']] as const) { const y = h.celda(c[k]! + t.total); if (y.formula === null) avisos.push(`La fila TOTAL de «${h.nombre}» no trae fórmula para ${que} de ${nombre.toLowerCase()}: quedó como estaba.`); else if (typeof y.valor === 'number' && Math.abs(y.valor - x) > 0.005) avisos.push(`La fórmula del TOTAL de «${h.nombre}» no suma todas las filas de ${nombre.toLowerCase()}.`); } }
    }
    // El encabezado impreso: mes y quincena. La empresa queda como venga en la plantilla.
    for (const [ref, x] of [...h.celdas]) { const e = norma(x.valor); if (e !== 'REPORTE MES' && e !== 'QUINCENA') continue; h.escribir(letra(columna(ref) + 1) + ref.replace(/\D/g, ''), e === 'QUINCENA' ? (p.quincena === 1 ? '1 era Quincena' : '2 da. Quincena') : MESES[p.mes - 1]!); }
  }
  if (!encontradas) throw new Error('Esa plantilla no tiene ninguna tabla de ventas de harina integral, aceite o expeller de soya.');
  for (const c of new Set(suyas.map((v) => v.codigo))) if (!tablas.some((t) => t.codigo === c)) avisos.push(`Esta plantilla no tiene tabla para ${PRODUCTOS_CAIPJ[c].nombre.toLowerCase()}: ${suyas.filter((v) => v.codigo === c).length} ventas quedan fuera.`);
  return { archivo: await l.guardar(), nombre: `BORRADOR_CAIPJ_${p.gestion}-${mes}_Q${p.quincena}_precio-${p.precio === 'fiscal' ? 'factura' : 'referencia'}.xlsx`, tablas, avisos: [...new Set(avisos)] };
}
