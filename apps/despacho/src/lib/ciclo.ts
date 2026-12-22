/**
 * F3 · Ciclo comercial de un pedido. Las cantidades y los importes se calculan en la base
 * (20280501000100_f3_ciclo_comercial.sql); aquí solo se ordenan los avisos y los filtros.
 * El compromiso (lo pedido) y la deuda (lo facturado) nunca se suman.
 */
import type { Moneda } from './erp.ts';
import { centavos, deCentavos, mismoImporte } from './centavos.ts';

export interface Ciclo {
  id: string; codigo: string; tercero_id: string | null; cliente: string; producto: string; estado: string; cerrado: boolean; entrega_hasta: string;
  pedido_kg: number; programado_kg: number; despachado_kg: number; estimado_kg: number; entregado_kg: number; aceptado_kg: number;
  sin_constancia_kg: number; faltante_kg: number; facturado_kg: number; por_facturar_kg: number; entregado_sin_factura_kg: number;
  venta_id: string | null; venta_numero: number | null; venta_estado: string | null; venta_tipo: 'exportacion' | 'nacional' | null;
  moneda: Moneda | null; precio_t: number | null; compromiso: number | null;
  facturado: number; cobrado: number; acreditado: number; saldo: number; vencido: number; anticipo: number; cheques: number;
}
export interface CamionCiclo {
  id: string; tramo: number; placa: string | null; mision_id: string; mision: string; etapa: string; fecha: string | null; kg: number | null; pesado: boolean;
  recibido_kg: number | null; novedad: string | null; recibido_por: string | null; factura_id: string | null; factura: string | null;
}
export interface EnvioCiclo {
  envio_id: string; numero: number; estado: string; entrega: string | null; programado_kg: number; despachado_kg: number; entregado_kg: number; aceptado_kg: number; tramos: number; camiones: CamionCiclo[];
}
export interface CicloPedido extends Ciclo {
  forma_pago: string | null; plazo_dias: number | null; plazo_desde: string | null; envios: EnvioCiclo[];
  facturas: { id: string; numero: string; fecha: string; vence: string | null; moneda: Moneda; kg: number; precio_t: number; total: number; saldo: number; parte: number; camiones: number; neto_kg: number | null }[];
  cobros: { id: string; numero: number; tipo: 'anticipo' | 'cobro'; fecha: string; medio: string; moneda: Moneda; importe: number; estado: string; disponible: number; aplicaciones: { factura: string; monto: number; fecha: string }[] }[];
  notas_credito: { id: string; numero: number; fecha: string; moneda: Moneda; monto: number; motivo: string; estado: string }[];
  credito: { limite: number; plazo_dias: number; deuda: number; vencida: number } | null;
  vinculos: { en: string; antes: string | null; despues: string; motivo: string | null; quien: string | null }[];
}

const n = (v: unknown) => Number(v ?? 0);
const resto = (a: unknown, b: unknown) => Math.max(0, n(a) - n(b));
export const toneladas = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 3 })} t`;

/** Lo que falta en cada paso. Un pedido cerrado ya no tiene saldo por despachar ni por aceptar. */
export function pendientes(c: Ciclo) {
  return {
    porDespachar: c.cerrado ? 0 : resto(c.pedido_kg, c.despachado_kg), porAceptar: c.cerrado ? 0 : resto(c.pedido_kg, c.aceptado_kg),
    enTransito: resto(c.despachado_kg, c.entregado_kg), porFacturar: n(c.por_facturar_kg),
    /** Parte del compromiso que todavía no se facturó: no es deuda del cliente. */
    compromisoSinFacturar: c.compromiso === null ? null : c.cerrado ? 0 : Math.max(0, deCentavos(centavos(c.compromiso) - centavos(c.facturado))),
  };
}

export type ClaveAviso = 'sin_venta' | 'venta_por_aprobar' | 'entregado_sin_factura' | 'vencido' | 'faltante' | 'sin_constancia' | 'peso_factura' | 'precio_factura' | 'credito' | 'facturado_de_mas';
export interface Aviso { clave: ClaveAviso; texto: string; grave: boolean }
/** Diferencia de báscula que se acepta sin avisar, la misma del control de despacho. */
export const TOLERANCIA_BASCULA = 100;

/** Lo que alguien tiene que resolver en el pedido, de lo más urgente a lo informativo. */
export function avisos(c: Ciclo & Partial<Pick<CicloPedido, 'facturas' | 'credito'>>, dinero: (v: number, m: Moneda) => string): Aviso[] {
  const a: Aviso[] = [];
  const m = c.moneda;
  if (m && n(c.vencido) > 0) a.push({ clave: 'vencido', texto: `Deuda vencida: ${dinero(n(c.vencido), m)}`, grave: true });
  if (!c.venta_id && n(c.despachado_kg) > 0) a.push({ clave: 'sin_venta', texto: 'Se despachó sin venta registrada: no se puede facturar', grave: true });
  if (c.venta_estado === 'registrada') a.push({ clave: 'venta_por_aprobar', texto: 'La venta espera aprobación', grave: n(c.despachado_kg) > 0 });
  if (n(c.entregado_sin_factura_kg) > 0) a.push({ clave: 'entregado_sin_factura', texto: `Entregado y sin factura: ${toneladas(n(c.entregado_sin_factura_kg))}`, grave: true });
  if (n(c.faltante_kg) > 0) a.push({ clave: 'faltante', texto: `El cliente recibió ${n(c.faltante_kg).toLocaleString('es-BO')} kg menos de lo entregado`, grave: true });
  if (c.venta_id && n(c.facturado_kg) - n(c.pedido_kg) > n(c.pedido_kg) * 0.03) a.push({ clave: 'facturado_de_mas', texto: `Facturado por encima del pedido: ${toneladas(n(c.facturado_kg) - n(c.pedido_kg))}`, grave: true });
  if (m && c.credito && n(c.credito.deuda) > n(c.credito.limite)) a.push({ clave: 'credito', texto: `El cliente supera su límite de crédito en ${dinero(deCentavos(centavos(c.credito.deuda) - centavos(c.credito.limite)), m)}`, grave: true });
  for (const f of c.facturas ?? []) {
    if (f.neto_kg !== null && Math.abs(n(f.kg) - n(f.neto_kg)) > TOLERANCIA_BASCULA * f.camiones) a.push({ clave: 'peso_factura', texto: `Factura ${f.numero}: ${n(f.kg).toLocaleString('es-BO')} kg facturados y ${n(f.neto_kg).toLocaleString('es-BO')} kg en báscula`, grave: false });
    if (m && c.precio_t !== null && !mismoImporte(f.precio_t, c.precio_t)) a.push({ clave: 'precio_factura', texto: `Factura ${f.numero}: precio de ${dinero(n(f.precio_t), m)}/t y la venta dice ${dinero(n(c.precio_t), m)}/t`, grave: false });
  }
  if (n(c.sin_constancia_kg) > 0) a.push({ clave: 'sin_constancia', texto: `Entregado sin constancia del cliente: ${toneladas(n(c.sin_constancia_kg))}`, grave: false });
  return a;
}

export const FILTROS_CICLO: [string, string][] = [['', 'En curso'], ['por_facturar', 'Por facturar'], ['con_deuda', 'Con deuda'], ['sin_venta', 'Sin venta registrada'], ['avisos', 'Con avisos'], ['todos', 'Todos']];
export type FiltroCiclo = '' | 'por_facturar' | 'con_deuda' | 'sin_venta' | 'avisos' | 'todos';

/** En curso: todavía falta despachar, aceptar, facturar o cobrar. */
export function enCurso(c: Ciclo): boolean {
  const p = pendientes(c);
  return p.porDespachar > c.pedido_kg * 0.03 || p.enTransito > 0 || p.porFacturar > 0 || n(c.saldo) > 0;
}
export function filtrarCiclos(todos: Ciclo[], f: { estado?: string; q?: string; moneda?: string }, dinero: (v: number, m: Moneda) => string): Ciclo[] {
  const q = (f.q ?? '').trim().toLowerCase();
  return todos.filter((c) => (f.estado === 'todos' ? true
    : f.estado === 'por_facturar' ? n(c.por_facturar_kg) > 0
    : f.estado === 'con_deuda' ? n(c.saldo) > 0
    : f.estado === 'sin_venta' ? !c.venta_id
    : f.estado === 'avisos' ? avisos(c, dinero).length > 0
    : enCurso(c)))
    .filter((c) => !f.moneda || c.moneda === f.moneda)
    .filter((c) => !q || [c.codigo, c.cliente, c.producto, c.venta_numero ? `V-${c.venta_numero}` : null].some((t) => t?.toLowerCase().includes(q)));
}
