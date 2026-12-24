/**
 * De la conciliación a los datos de las ventas: qué falta mirar en el documento original y qué se vendió, por renglón, quincena y mercado. Es la base para
 * los informes quincenales del CAIPJ, pero no los calcula: la fórmula de utilización sale de los formularios oficiales.
 *
 * Tres controles que no se mezclan. Conciliación automática: el programa comparó el PDF con el archivo del SIN. Revisión documental: una persona comparó
 * con el original lo que el SIN no trae. Confirmación fiscal: la da Contabilidad o Gerencia, fuera de este programa.
 */
import { kilosDe } from '../lectura/texto.ts';
import type { DatosLeidos } from '../lectura/interpretar.ts';
import type { Marca } from '../lectura/resumen.ts';
import type { Documento } from '../lectura/verificacion.ts';
import { mercadoDeRenglon, vigente, type Conciliacion, type Mercado, type Renglon } from './conciliar.ts';
import { estadoFiscal } from './reporte.ts';

/** El dato del archivo del SIN que comprueba cada campo leído. */
const DEL_SIN: Record<string, string> = { cuf: 'CUF', emisor_nit: 'CUF', numero: 'Número', fecha_emision: 'Fecha', comprador: 'Razón social', comprador_nit: 'Identificación del comprador', total_bob: 'Importe en Bs' };
/** Lo que solo está en el documento original. En una venta nacional en bolivianos no hay divisa, tipo de cambio, Incoterm ni fletes que mirar. */
const DEL_DOCUMENTO = ['lineas', 'toneladas']; const DE_EXPORTACION = ['incoterm', 'moneda', 'tipo_cambio', 'mercaderia', 'flete_nacional', 'flete_internacional', 'otros_gastos', 'descuento', 'total'];
const enDivisa = (d: DatosLeidos) => d.exportacion || d.moneda !== 'BOB';
export type Origen = 'sin' | 'persona' | 'no aplica';
/** Quién comprueba cada campo de una factura: el archivo del SIN, si coincide; una persona, si no está ahí o no coincide. */
export function quienComprueba(x: Renglon, campo: string): Origen {
  const d = x.doc?.datos; if (!d) return 'no aplica'; const dato = DEL_SIN[campo]; if (dato) return x.fila && x.campos.length && (dato === 'CUF' || x.campos.some((c) => c.dato === dato && (c.resultado === 'Coincide' || c.resultado === 'Equivalente'))) ? 'sin' : 'persona';
  if (DEL_DOCUMENTO.includes(campo) || enDivisa(d)) return 'persona'; if (campo === 'descuento' || campo === 'otros_gastos') return d[campo] ? 'persona' : 'no aplica'; if (campo === 'total') return quienComprueba(x, 'total_bob'); return 'no aplica';
}
export const CAMPOS_REVISION = [...Object.keys(DEL_SIN), ...DEL_DOCUMENTO, ...DE_EXPORTACION];
export const marcaDe = (x: Documento, campo: string): Marca => x.marcas[campo] ?? x.aparte?.[campo] ?? 'sin revisar';
export interface Revision { de: number; faltan: number; mal: string[]; texto: string }
export function revisionDocumental(x: Renglon): Revision {
  const cs = CAMPOS_REVISION.filter((c) => quienComprueba(x, c) === 'persona'); const ms = cs.map((c) => marcaDe(x.doc!, c)); const faltan = ms.filter((m) => m === 'sin revisar').length; const mal = cs.filter((_, i) => ms[i] === 'mal');
  return { de: cs.length, faltan, mal, texto: !x.doc?.datos ? 'Sin documento' : faltan ? `Pendiente: ${faltan === cs.length ? 'sin empezar' : `${faltan === 1 ? 'falta 1 dato' : `faltan ${faltan} datos`} de ${cs.length}`}` : mal.length ? `Con ${mal.length === 1 ? '1 dato mal leído' : `${mal.length} datos mal leídos`}` : 'Revisada' };
}
/** Nunca la da el programa: que el archivo del SIN diga «válida» es un indicio, no la confirmación. */
export const confirmacionFiscal = (x: Renglon): string => `Pendiente. ${!x.fila ? 'No está en el archivo del SIN' : `El archivo del SIN la informa ${{ V: 'válida', A: 'anulada', C: 'en contingencia', L: 'en libre consignación' }[estadoFiscal(x.fila.estado)] ?? 'con un estado vacío o desconocido'}`}`;

/** Un renglón de una factura. tm: null si su unidad no se convierte sola. importe_bs: con el tipo de cambio impreso. */
export interface Movimiento { renglon: Renglon; quincena: 0 | 1 | 2; mercado: Mercado; vigente: boolean; motivo: string; n: number; clase: 'producto' | 'servicio'; codigo: string; producto: string; cantidad: number | null; unidad: string; tm: number | null; precio: number | null; descuento: number; importe: number | null; moneda: string; tipo_cambio: number | null; importe_bs: number | null }
const redondo = (n: number, d: number) => Math.round((n + Number.EPSILON) * 10 ** d) / 10 ** d;
/** Kilos del quintal con el que factura la empresa. Lo fijó Gerencia el 24 de diciembre de 2026. Un quintal con otro peso escrito, o el métrico, no se convierte. */
export const KILOS_QUINTAL = 46;
export const kilosPorUnidad = (unidad: string): number | null => Number(kilosDe(unidad)) || (/^\s*(quintal(es)?|qqs?)\s*\.?\s*$/i.test(unidad) ? KILOS_QUINTAL : null);
export const toneladas = (l: { clase: string; cantidad: number | null; unidad: string }): number | null => { const k = kilosPorUnidad(l.unidad); return l.clase !== 'producto' || l.cantidad === null || !k ? null : redondo((l.cantidad * k) / 1000, 6); };
/** Todos los renglones de todas las facturas leídas del mes. Las que no son ventas vigentes también están, con el motivo: no se pierde ninguna. */
export function movimientos(c: Conciliacion): Movimiento[] {
  return c.renglones.flatMap((r) => { const d = r.doc?.datos; if (!d) return []; const si = vigente(r); const cambio = d.moneda === 'BOB' ? 1 : d.tipo_cambio; const motivo = si ? '' : r.situacion === 'anulada' ? 'Anulada según el SIN' : r.situacion === 'duplicada' ? 'Duplicada' : r.situacion === 'falta_sin' ? 'No está en el SIN' : 'Por revisar';
    return d.lineas.map((l, i): Movimiento => ({ renglon: r, quincena: r.quincena, mercado: mercadoDeRenglon(r), vigente: si, motivo, n: i + 1, clase: l.clase, codigo: l.codigo, producto: l.descripcion, cantidad: l.cantidad, unidad: l.unidad, tm: toneladas(l), precio: l.precio, descuento: l.descuento, importe: l.importe, moneda: d.moneda, tipo_cambio: d.moneda === 'BOB' ? null : d.tipo_cambio, importe_bs: l.importe === null || !cambio ? null : redondo(l.importe * cambio, 2) })); });
}
const clave = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim();
/** sin_tm: renglones que no se convirtieron solos a toneladas. revisadas: facturas con la revisión documental cerrada y sin errores. */
export interface Grupo { quincena: 0 | 1 | 2; mercado: Mercado; producto: string; clase: 'producto' | 'servicio' | ''; facturas: number; revisadas: number; tm: number; sin_tm: number; importe_bs: number; sin_importe: number }
/**
 * Ventas vigentes por quincena, mercado y producto. Las exportaciones van siempre aparte de las nacionales. Dos productos se juntan solo si se llaman igual,
 * sin contar mayúsculas, acentos ni puntuación: a qué producto del CAIPJ corresponde cada uno lo decide la empresa. Una factura vigente sin su PDF, o sin
 * renglones leídos, queda a la vista en un grupo propio con su importe del SIN: el consolidado no la esconde.
 */
export function consolidado(c: Conciliacion): Grupo[] {
  const g = new Map<string, Grupo & { xs: Set<Renglon> }>(); const de = (r: Renglon, producto: string, clase: Grupo['clase']) => { const m = mercadoDeRenglon(r); const k = [r.quincena || 3, m, clase, clave(producto)].join('|'); let x = g.get(k); if (!x) { x = { quincena: r.quincena, mercado: m, producto, clase, facturas: 0, revisadas: 0, tm: 0, sin_tm: 0, importe_bs: 0, sin_importe: 0, xs: new Set() }; g.set(k, x); } x.xs.add(r); return x; };
  for (const m of movimientos(c)) if (m.vigente) { const x = de(m.renglon, m.producto, m.clase); if (m.tm !== null) x.tm = redondo(x.tm + m.tm, 6); else if (m.clase === 'producto') x.sin_tm++; if (m.importe_bs === null) x.sin_importe++; else x.importe_bs = redondo(x.importe_bs + m.importe_bs, 2); }
  for (const r of c.renglones) if (vigente(r) && !r.doc?.datos?.lineas.length) { const x = de(r, r.doc ? 'Sin productos leídos: falta revisar el documento' : 'Sin PDF: no se conoce el producto', ''); x.sin_tm++; const n = Number(r.fila!.importe); if (Number.isFinite(n)) x.importe_bs = redondo(x.importe_bs + n, 2); else x.sin_importe++; }
  const orden: Mercado[] = ['Nacional', 'Exportación', 'Por clasificar']; return [...g.values()].map(({ xs, ...x }) => ({ ...x, facturas: xs.size, revisadas: [...xs].filter((r) => revisionDocumental(r).texto === 'Revisada').length })).sort((a, b) => (a.quincena || 3) - (b.quincena || 3) || orden.indexOf(a.mercado) - orden.indexOf(b.mercado) || a.clase.localeCompare(b.clase) || a.producto.localeCompare(b.producto));
}
