/**
 * De la conciliación a los datos de las ventas: qué falta mirar en el documento original y qué se vendió, por renglón, quincena y mercado. Es la base para
 * los informes quincenales del CAIPJ, pero no los calcula: la fórmula de utilización sale de los formularios oficiales.
 *
 * Tres controles que no se mezclan. Conciliación automática: el programa comparó el PDF con el archivo del SIN. Revisión documental: una persona comparó
 * con el original lo que el SIN no trae. Confirmación fiscal: la da Contabilidad o Gerencia, fuera de este programa.
 */
import { ALERTA, fueraDeRango, rangoDe, VACIO, type Alerta, type Catalogo } from '../catalogo/catalogo.ts';
import { correccionDe, enUso, type Correccion } from '../catalogo/correcciones.ts';
import { CLASE, clasificar, denominacion, esServicio, type Clase } from '../catalogo/productos.ts';
import { convertir, type Conversion } from '../catalogo/unidades.ts';
import { cambioCuadra, cambioImplicito, type DatosLeidos } from '../lectura/interpretar.ts';
import { decimalesDe, llano } from '../lectura/texto.ts';
import type { Marca } from '../lectura/resumen.ts';
import { cufDe, type Documento } from '../lectura/verificacion.ts';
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

const redondo = (n: number, d: number) => Math.round((n + Number.EPSILON) * 10 ** d) / 10 ** d;
/**
 * Las cuentas de una factura, cada parte por separado. El flete, el seguro y los gastos son de la factura: se cuentan una vez, tenga los renglones que
 * tenga. En bolivianos, la mercadería y los servicios son el total menos esos gastos, y así la suma siempre da el total impreso.
 */
export interface CuentasFactura { moneda: string; lineas: number; flete_nacional: number; flete_internacional: number; seguros: number; otros_gastos: number; descuento: number; total: number | null; tc_impreso: number | null; tc_calculado: number | null; /** El que explica los dos totales: el impreso o, si le faltan decimales, el calculado. */ tc: number | null; gastos_bs: number | null; mercaderia_bs: number | null; total_bs: number | null; incoterm: string }
export function cuentasDe(d: DatosLeidos): CuentasFactura {
  const seguros = redondo(d.gastos.filter((g) => g.campo === 'otros_gastos' && /SEGURO|INSURANCE/.test(llano(g.rotulo))).reduce((s, g) => s + g.valor, 0), 2); const bob = d.moneda === 'BOB'; const calculado = bob ? 1 : cambioImplicito(d); const impreso = bob ? 1 : d.tipo_cambio;
  const tc = impreso && (calculado === null || (cambioCuadra(impreso, d.total!, d.total_bob!, decimalesDe(d.tipo_cambio_impreso)) && Math.abs(d.total! * impreso - d.total_bob!) < 0.0101)) ? impreso : calculado; const n = (x: number | null) => x ?? 0; const otros = redondo(n(d.otros_gastos) - seguros, 2); const bs = (x: number) => redondo(x * (tc ?? 0), 2);
  const gastos = tc === null ? null : redondo(bs(n(d.flete_nacional)) + bs(n(d.flete_internacional)) + bs(seguros) + bs(otros), 2);
  return { moneda: d.moneda, lineas: redondo(d.lineas.reduce((s, l) => s + n(l.importe), 0), 2), flete_nacional: n(d.flete_nacional), flete_internacional: n(d.flete_internacional), seguros, otros_gastos: otros, descuento: n(d.descuento), total: d.total, tc_impreso: bob ? null : d.tipo_cambio, tc_calculado: bob ? null : calculado, tc, gastos_bs: gastos, mercaderia_bs: d.total_bob === null || gastos === null ? null : redondo(d.total_bob - gastos, 2), total_bs: d.total_bob, incoterm: d.incoterm };
}

/** Un renglón de una factura. tm: null si no se puede convertir con respaldo; en un servicio, lo procesado, que no es volumen vendido. importe_bs: con el tipo de cambio que explica los dos totales. */
export interface Movimiento {
  renglon: Renglon; quincena: 0 | 1 | 2; mercado: Mercado; vigente: boolean; motivo: string; n: number; codigo: string; producto: string; nombre: string; cantidad: number | null; unidad: string; precio: number | null; descuento: number; importe: number | null; moneda: string; tipo_cambio: number | null; importe_bs: number | null;
  clase: Clase; clase_por: 'autorizada' | 'sugerida' | ''; servicio: boolean; conversion: Conversion; correccion: Correccion | null; corregido: boolean; tm: number | null; tm_procesadas: number | null; alertas: Alerta[];
}
/** Todos los renglones de todas las facturas leídas del mes. Las que no son ventas vigentes también están, con el motivo: no se pierde ninguna. */
export function movimientos(c: Conciliacion, cat: Catalogo = VACIO): Movimiento[] {
  return c.renglones.flatMap((r) => { const d = r.doc?.datos; if (!d) return []; const si = vigente(r); const tc = cuentasDe(d).tc; const fecha = r.fila?.fecha || d.fecha_emision; const mercado = mercadoDeRenglon(r); const motivo = si ? '' : r.situacion === 'anulada' ? 'Anulada según el SIN' : r.situacion === 'duplicada' ? 'Duplicada' : r.situacion === 'falta_sin' ? 'No está en el SIN' : 'Por revisar';
    return d.lineas.map((l, i): Movimiento => {
      const nombre = denominacion(l.descripcion); const k = clasificar(l, fecha, cat.clases); const servicio = esServicio(k.clase); const conversion = convertir(l, nombre, fecha, cat.equivalencias); const correccion = correccionDe(cat.correcciones, r.fila?.autorizacion || cufDe(r.doc!), i + 1); const corregido = !!correccion && enUso(correccion); const kilos = corregido ? correccion.kilos : conversion.kilos; const tm = kilos === null ? null : redondo(kilos / 1000, 6);
      const alertas: Alerta[] = []; const avisa = (regla: Alerta['regla'], texto: string) => alertas.push({ regla, texto });
      if (k.por !== 'autorizada') avisa('clase', k.por ? `Parece ${CLASE[k.clase].toLowerCase()}` : 'Falta decir si es producto terminado, materia prima o subproducto'); if (!servicio && kilos === null) avisa('conversion', conversion.motivo);
      if (!servicio && tm) { const p = l.importe === null ? null : redondo(l.importe / tm, 2); const x = fueraDeRango(rangoDe(cat, 'precio', nombre, fecha, mercado, d.moneda), p); if (x) avisa('precio', `Sale a ${d.moneda} ${p!.toLocaleString('es-BO')} por tonelada, ${x}: puede ser la unidad, la cantidad o el precio`); const y = fueraDeRango(rangoDe(cat, 'cantidad', nombre, fecha, mercado), tm); if (y) avisa('cantidad', `Son ${tm.toLocaleString('es-BO', { maximumFractionDigits: 6 })} toneladas, ${y}`); }
      return { renglon: r, quincena: r.quincena, mercado, vigente: si, motivo, n: i + 1, codigo: l.codigo, producto: l.descripcion, nombre, cantidad: l.cantidad, unidad: l.unidad, precio: l.precio, descuento: l.descuento, importe: l.importe, moneda: d.moneda, tipo_cambio: d.moneda === 'BOB' ? null : d.tipo_cambio, importe_bs: l.importe === null || !tc ? null : redondo(l.importe * tc, 2), clase: k.clase, clase_por: k.por, servicio, conversion, correccion, corregido, tm: servicio ? null : tm, tm_procesadas: k.clase === 'servicio_procesamiento' ? tm : null, alertas };
    });
  });
}
export const alertaEnTexto = (a: Alerta): string => `${ALERTA[a.regla]}: ${a.texto}`;

/** sin_tm: renglones de producto sin convertir. tm_procesadas: del servicio de procesamiento, aparte del volumen vendido. revisadas: facturas con la revisión documental cerrada y sin errores. */
export interface Grupo { quincena: 0 | 1 | 2; mercado: Mercado; producto: string; clase: Clase | ''; facturas: number; revisadas: number; tm: number; tm_procesadas: number; sin_tm: number; corregidos: number; importe_bs: number; sin_importe: number }
/**
 * Ventas vigentes por quincena, mercado y producto. Las exportaciones van siempre aparte de las nacionales. Dos renglones se juntan solo si se llaman
 * igual, sin contar acentos, puntuación ni la presentación. Una factura vigente sin su PDF, o sin renglones leídos, queda a la vista en un grupo propio
 * con su importe del SIN: el consolidado no la esconde.
 */
export function consolidado(c: Conciliacion, cat: Catalogo = VACIO): Grupo[] {
  const g = new Map<string, Grupo & { xs: Set<Renglon> }>(); const de = (r: Renglon, producto: string, nombre: string, clase: Grupo['clase']) => { const m = mercadoDeRenglon(r); const k = [r.quincena || 3, m, clase, nombre].join('|'); let x = g.get(k); if (!x) { x = { quincena: r.quincena, mercado: m, producto, clase, facturas: 0, revisadas: 0, tm: 0, tm_procesadas: 0, sin_tm: 0, corregidos: 0, importe_bs: 0, sin_importe: 0, xs: new Set() }; g.set(k, x); } x.xs.add(r); return x; };
  for (const m of movimientos(c, cat)) if (m.vigente) { const x = de(m.renglon, m.producto, m.nombre, m.clase); if (m.tm !== null) x.tm = redondo(x.tm + m.tm, 6); else if (!m.servicio) x.sin_tm++; if (m.tm_procesadas) x.tm_procesadas = redondo(x.tm_procesadas + m.tm_procesadas, 6); if (m.corregido) x.corregidos++; if (m.importe_bs === null) x.sin_importe++; else x.importe_bs = redondo(x.importe_bs + m.importe_bs, 2); }
  for (const r of c.renglones) if (vigente(r) && !r.doc?.datos?.lineas.length) { const x = de(r, r.doc ? 'Sin productos leídos: falta revisar el documento' : 'Sin PDF: no se conoce el producto', '', ''); x.sin_tm++; const n = Number(r.fila!.importe); if (Number.isFinite(n)) x.importe_bs = redondo(x.importe_bs + n, 2); else x.sin_importe++; }
  const orden: Mercado[] = ['Nacional', 'Exportación', 'Por clasificar']; return [...g.values()].map(({ xs, ...x }) => ({ ...x, facturas: xs.size, revisadas: [...xs].filter((r) => revisionDocumental(r).texto === 'Revisada').length })).sort((a, b) => (a.quincena || 3) - (b.quincena || 3) || orden.indexOf(a.mercado) - orden.indexOf(b.mercado) || Number(!!a.clase && esServicio(a.clase)) - Number(!!b.clase && esServicio(b.clase)) || a.clase.localeCompare(b.clase) || a.producto.localeCompare(b.producto));
}

/** El cierre de un período, para contrastarlo con lo que espera Contabilidad. Solo ventas vigentes; lo que falta se cuenta, no se estima. */
export interface Cierre { validas: number; anuladas: number; renglones: number; tm: number; tm_procesadas: number; sin_convertir: number; mercaderia_bs: number; servicios_bs: number; redondeo_bs: number; fletes_bs: number; seguros_bs: number; otros_bs: number; total_pdf_bs: number; total_sin_bs: number; diferencia_bs: number; sin_cuentas: number; corregidos: number; alertas: number }
export function cierre(c: Conciliacion, cat: Catalogo, quincena: 0 | 1 | 2 | null, mercado: Mercado | null = null): Cierre {
  const rs = c.renglones.filter((x) => (quincena === null || x.quincena === quincena) && (mercado === null || mercadoDeRenglon(x) === mercado)); const vs = rs.filter(vigente); const ms = movimientos({ ...c, renglones: vs }, cat); const suma = (ns: (number | null | undefined)[], d = 2) => redondo(ns.reduce<number>((s, x) => s + (x ?? 0), 0), d); const ks = vs.flatMap((x) => (x.doc?.datos ? [cuentasDe(x.doc.datos)] : [])); const bs = (k: CuentasFactura, n: number) => redondo(n * (k.tc ?? 0), 2);
  const servicios = suma(ms.filter((m) => m.servicio).map((m) => m.importe_bs)); const ventas = suma(ms.map((m) => m.importe_bs)); const neto = suma(ks.map((k) => k.mercaderia_bs)); const pdf = suma(ks.map((k) => k.total_bs)); const sin = suma(vs.map((x) => (Number.isFinite(Number(x.fila!.importe)) ? Number(x.fila!.importe) : 0)));
  return { validas: vs.length, anuladas: rs.filter((x) => x.situacion === 'anulada').length, renglones: ms.length, tm: suma(ms.map((m) => m.tm), 6), tm_procesadas: suma(ms.map((m) => m.tm_procesadas), 6), sin_convertir: ms.filter((m) => !m.servicio && m.tm === null).length, mercaderia_bs: redondo(neto - servicios, 2), servicios_bs: servicios, redondeo_bs: redondo(neto - ventas, 2), fletes_bs: suma(ks.map((k) => bs(k, k.flete_nacional) + bs(k, k.flete_internacional))), seguros_bs: suma(ks.map((k) => bs(k, k.seguros))), otros_bs: suma(ks.map((k) => bs(k, k.otros_gastos))), total_pdf_bs: pdf, total_sin_bs: sin, diferencia_bs: redondo(pdf - sin, 2), sin_cuentas: vs.length - ks.filter((k) => k.mercaderia_bs !== null).length, corregidos: ms.filter((m) => m.corregido).length, alertas: ms.reduce((s, m) => s + m.alertas.length, 0) };
}
