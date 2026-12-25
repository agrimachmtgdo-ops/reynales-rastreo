/**
 * CAIPJ-02. Qué va en el informe quincenal de ventas y qué no. Reglas fijas y a la vista: ninguna estimación, y lo que falta se dice.
 * Las nacionales llevan dos precios que no se mezclan: el de la factura, que no cambia, y el de referencia, que se carga aparte con su respaldo. Las
 * exportaciones van en su propia lista, para el control de uso y el balance, y nunca entran en el formulario de ventas nacionales.
 */
import type { Catalogo } from '../catalogo/catalogo.ts';
import { cufDe } from '../lectura/verificacion.ts';
import { vigente, type Conciliacion, type Renglon } from '../sin/conciliar.ts';
import { movimientos, revisionDocumental, type Movimiento } from '../sin/ventas.ts';
import type { VentaFormulario } from './formulario.ts';
import { criterioDe, esCodigo, FALTA_PRECIO, identificar, precioDe, PRODUCTOS_CAIPJ, type CatalogoCaipj, type CodigoCaipj, type Criterio, type EstadoPrecio } from './referencias.ts';

export type Lista = 'nacional' | 'exportacion' | 'por_validar' | 'excluida';
const redondo = (n: number, d: number) => Math.round((n + Number.EPSILON) * 10 ** d) / 10 ** d;
/** fiscal_tm y fiscal_bs: lo facturado. referencia_tm e importe_referencia: solo en ventas nacionales; si no está aprobada, referencia_estado lo dice. falta: lo que impide aprobar. */
export interface VentaCaipj {
  m: Movimiento; lista: Lista; codigo: CodigoCaipj | ''; por: string; fecha: string; numero: string; cuf: string; comprador_nit: string; comprador: string; documento: string; tm: number | null; fiscal_tm: number | null; fiscal_bs: number | null; referencia_tm: number | null; referencia_moneda: string; referencia_respaldo: string; referencia_estado: EstadoPrecio | ''; precio_que_va: Criterio['precio'] | ''; importe_referencia: number | null; falta: string[];
}
export interface TotalCaipj { quincena: 0 | 1 | 2; codigo: CodigoCaipj; lista: 'nacional' | 'exportacion'; facturas: number; tm: number; fiscal_bs: number; importe_referencia: number | null; moneda: string; pendientes: number; /** Todos sus precios de referencia están aprobados. */ aprobada: boolean }
export interface ClasificacionCaipj { ventas: VentaCaipj[]; totales: TotalCaipj[]; /** Vigentes sin renglones leídos: no se sabe qué vendieron. */ sin_detalle: Renglon[] }

export function clasificarCaipj(c: Conciliacion, cat: Catalogo, propio: CatalogoCaipj): ClasificacionCaipj {
  const ventas = movimientos(c, cat).map((m): VentaCaipj => {
    const { fila, doc } = m.renglon; const d = doc!.datos!; const fecha = fila?.fecha || d.fecha_emision; const x = identificar(m.producto, m.clase, propio); const enRevision = !m.vigente && m.renglon.situacion !== 'anulada' && m.renglon.situacion !== 'duplicada'; const falta: string[] = [];
    const lista: Lista = x.situacion === 'excluido' || (!m.vigente && !enRevision) ? 'excluida' : enRevision || x.situacion === 'por_validar' || m.mercado === 'Por clasificar' ? 'por_validar' : m.mercado === 'Nacional' ? 'nacional' : 'exportacion';
    const por = !m.vigente && !enRevision ? m.motivo : enRevision && lista === 'por_validar' ? `La factura no está resuelta: ${m.motivo.toLowerCase()}` : x.situacion === 'por_validar' ? 'El nombre no alcanza para saber si es uno de los tres productos' : lista === 'por_validar' ? 'Falta saber si es nacional o exportación' : x.por;
    const va = lista === 'nacional' || lista === 'exportacion'; const fiscal = m.tm && m.importe_bs !== null ? redondo(m.importe_bs / m.tm, 2) : null; const p = lista === 'nacional' && esCodigo(x.codigo) ? precioDe(propio, x.codigo, fecha) : null; const que = lista === 'nacional' && esCodigo(x.codigo) ? criterioDe(propio, x.codigo, fecha) : null; const origen = m.tm && m.importe !== null ? redondo(m.importe / m.tm, 2) : null;
    if (va && m.tm === null) falta.push('Cantidad en toneladas'); if (va && m.importe_bs === null) falta.push('Importe de la factura'); if (lista === 'nacional' && !p) falta.push('Precio de referencia'); if (p && p.estado !== 'aprobado' && p.estado !== 'sustituido') falta.push(`Aprobar el precio de referencia: ${FALTA_PRECIO[p.estado]}`); if (p && !que && (p.moneda !== m.moneda || p.valor_tm !== origen)) falta.push('Resolver qué precio se declara: la factura y la referencia no dicen lo mismo'); if (lista === 'nacional') for (const [v, t] of [[d.comprador_nit, 'Identificación del comprador'], [d.comprador, 'Razón social'], [d.numero, 'Número de factura'], [cufDe(doc!), 'CUF']] as const) if (!v) falta.push(t); if (va && revisionDocumental(m.renglon).texto !== 'Revisada') falta.push('Revisión documental'); if (lista === 'por_validar') falta.push(por);
    return { m, lista, codigo: va || x.situacion === 'incluido' ? x.codigo : '', por, fecha, numero: fila?.numero || d.numero, cuf: fila?.autorizacion || cufDe(doc!), comprador_nit: fila?.comprador_nit || d.comprador_nit, comprador: fila?.comprador || d.comprador, documento: doc!.archivo, tm: m.tm, fiscal_tm: fiscal, fiscal_bs: m.importe_bs, referencia_tm: p?.valor_tm ?? null, referencia_moneda: p?.moneda ?? '', referencia_respaldo: p?.respaldo || p?.fuente || '', referencia_estado: p?.estado ?? '', precio_que_va: que?.precio ?? '', importe_referencia: p && m.tm !== null ? redondo(m.tm * p.valor_tm, 2) : null, falta };
  });
  // Los tres productos están siempre, también en cero: «sin movimiento» es un dato que se informa.
  const totales = ([1, 2, 0] as const).flatMap((quincena) => (quincena || ventas.some((v) => !v.m.quincena && v.lista !== 'excluida') ? (['nacional', 'exportacion'] as const).flatMap((lista) => (Object.keys(PRODUCTOS_CAIPJ) as CodigoCaipj[]).map((codigo): TotalCaipj => {
    const vs = ventas.filter((v) => v.m.quincena === quincena && v.lista === lista && v.codigo === codigo); const s = (f: (v: VentaCaipj) => number | null, n: number) => redondo(vs.reduce((t, v) => t + (f(v) ?? 0), 0), n); const monedas = [...new Set(vs.map((v) => v.referencia_moneda))]; const completo = vs.length > 0 && monedas.length === 1 && vs.every((v) => v.importe_referencia !== null);
    return { quincena, codigo, lista, facturas: new Set(vs.map((v) => v.m.renglon)).size, tm: s((v) => v.tm, 6), fiscal_bs: s((v) => v.fiscal_bs, 2), importe_referencia: completo ? s((v) => v.importe_referencia, 2) : null, moneda: completo ? monedas[0]! : '', pendientes: vs.filter((v) => v.falta.length).length, aprobada: vs.length > 0 && vs.every((v) => v.referencia_estado === 'aprobado') };
  })) : []));
  return { ventas, totales, sin_detalle: c.renglones.filter((r) => vigente(r) && !r.doc?.datos?.lineas.length) };
}
/** Lo que falta para poder aprobar la quincena. Vacío no significa aprobada: eso lo decide Gerencia. */
export function pendientesCaipj(k: ClasificacionCaipj, quincena: 0 | 1 | 2): string[] {
  const vs = k.ventas.filter((v) => v.m.quincena === quincena && v.lista !== 'excluida'); const g = new Map<string, number>(); for (const v of vs) for (const f of v.falta) g.set(f, (g.get(f) ?? 0) + 1); const n = k.sin_detalle.filter((r) => r.quincena === quincena).length;
  return [...[...g].map(([t, x]) => `${t}: ${x === 1 ? '1 renglón' : `${x} renglones`}`), ...(n ? [`Facturas sin productos leídos: ${n}`] : [])];
}
/** Las ventas nacionales tal como las necesita el formulario. La exportación, lo excluido y lo que falta validar no pasan. */
export const ventasDelFormulario = (k: ClasificacionCaipj): VentaFormulario[] => k.ventas.flatMap((v): VentaFormulario[] => (v.lista === 'nacional' && v.codigo ? [{ codigo: v.codigo, nit: v.comprador_nit, nombre: v.comprador, numero: v.numero, fecha: v.fecha, tm: v.tm, fiscal_tm: v.tm && v.m.importe !== null ? v.m.importe / v.tm : null, moneda: v.m.moneda, referencia_tm: v.referencia_tm, moneda_referencia: v.referencia_moneda, estado_referencia: v.referencia_estado }] : []));
