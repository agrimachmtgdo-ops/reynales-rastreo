/**
 * ERP · E4b · Antigüedad de la deuda, límite de crédito y seguimiento de cobranza (cálculos puros, sin base de datos).
 * Solo lo confirmado en banco descuenta la deuda; un mensaje del cliente nunca confirma un pago.
 */
import type { Moneda } from './cobranzas';

export type Tramo = 'por_vencer' | 'hoy' | 'd1_7' | 'd8_15' | 'd16_30' | 'd31_60' | 'd61_90' | 'd90' | 'sin_fecha';

export const TRAMOS: { id: Tramo; nombre: string; alerta: boolean }[] = [
  { id: 'por_vencer', nombre: 'Por vencer', alerta: false },
  { id: 'hoy', nombre: 'Vence hoy', alerta: false },
  { id: 'd1_7', nombre: '1–7 días', alerta: true },
  { id: 'd8_15', nombre: '8–15', alerta: true },
  { id: 'd16_30', nombre: '16–30', alerta: true },
  { id: 'd31_60', nombre: '31–60', alerta: true },
  { id: 'd61_90', nombre: '61–90', alerta: true },
  { id: 'd90', nombre: 'Más de 90', alerta: true },
  { id: 'sin_fecha', nombre: 'Sin fecha', alerta: false },
];

export interface FilaAntiguedad { cliente_id: string; cliente: string; moneda: Moneda; tramo: Tramo; monto: number; cuotas: number }
export interface AntiguedadCliente {
  cliente_id: string; cliente: string; moneda: Moneda; tramos: Record<Tramo, number>; total: number; vencido: number;
}

const vacio = (): Record<Tramo, number> => Object.fromEntries(TRAMOS.map((t) => [t.id, 0])) as Record<Tramo, number>;
const r2 = (x: number) => Math.round(x * 100) / 100;

export function leerAntiguedad(data: unknown): FilaAntiguedad[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as FilaAntiguedad), monto: Number(r.monto ?? 0), cuotas: Number(r.cuotas ?? 0),
  }));
}

/** Una fila por cliente y moneda con sus 9 tramos; ordenada por lo vencido (mayor primero). */
export function antiguedadPorCliente(filas: FilaAntiguedad[]): AntiguedadCliente[] {
  const por = new Map<string, AntiguedadCliente>();
  for (const f of filas) {
    const k = `${f.cliente_id}|${f.moneda}`;
    const a = por.get(k) ?? { cliente_id: f.cliente_id, cliente: f.cliente, moneda: f.moneda, tramos: vacio(), total: 0, vencido: 0 };
    a.tramos[f.tramo] = r2(a.tramos[f.tramo] + f.monto);
    a.total = r2(a.total + f.monto);
    if (TRAMOS.find((t) => t.id === f.tramo)?.alerta) a.vencido = r2(a.vencido + f.monto);
    por.set(k, a);
  }
  return [...por.values()].sort((a, b) => b.vencido - a.vencido || b.total - a.total || a.cliente.localeCompare(b.cliente));
}

/** Totales por moneda (para la fila final de la tabla). */
export function totalesAntiguedad(filas: AntiguedadCliente[]): AntiguedadCliente[] {
  const por = new Map<Moneda, AntiguedadCliente>();
  for (const f of filas) {
    const a = por.get(f.moneda) ?? { cliente_id: '', cliente: 'Total', moneda: f.moneda, tramos: vacio(), total: 0, vencido: 0 };
    for (const t of TRAMOS) a.tramos[t.id] = r2(a.tramos[t.id] + f.tramos[t.id]);
    a.total = r2(a.total + f.total);
    a.vencido = r2(a.vencido + f.vencido);
    por.set(f.moneda, a);
  }
  return [...por.values()].sort((a) => (a.moneda === 'USD' ? -1 : 1));
}

export interface CreditoMoneda {
  moneda: Moneda; limite: number | null; nota: string | null; actualizado_en: string | null;
  deuda: number; por_facturar: number; libre: number | null;
}

export function leerCredito(data: unknown): CreditoMoneda[] {
  return ((data ?? []) as Record<string, unknown>[]).map((c) => ({
    moneda: c.moneda as Moneda, nota: (c.nota as string | null) ?? null, actualizado_en: (c.actualizado_en as string | null) ?? null,
    limite: c.limite == null ? null : Number(c.limite), deuda: Number(c.deuda ?? 0), por_facturar: Number(c.por_facturar ?? 0),
    libre: c.libre == null ? null : Number(c.libre),
  }));
}

export interface ControlPedido {
  aplica: boolean; razon?: 'sin_precio' | 'anticipado'; moneda?: Moneda; monto_pedido?: number; limite?: number | null;
  deuda?: number; por_facturar?: number; libre?: number | null; exceso?: number; sin_limite?: boolean; pasa?: boolean; aprobado?: boolean;
  aprobacion?: { id: string; estado: 'solicitada' | 'aprobada' | 'rechazada'; monto_pedido: number; motivo: string | null; nota: string | null } | null;
}

export function leerControl(data: unknown): ControlPedido | null {
  if (!data || typeof data !== 'object') return null;
  const d = data as Record<string, unknown>;
  const num = (v: unknown) => (v == null ? null : Number(v));
  const a = d.aprobacion as Record<string, unknown> | null | undefined;
  return {
    aplica: !!d.aplica, razon: d.razon as ControlPedido['razon'], moneda: d.moneda as Moneda | undefined,
    monto_pedido: num(d.monto_pedido) ?? undefined, limite: num(d.limite), deuda: num(d.deuda) ?? 0, por_facturar: num(d.por_facturar) ?? 0,
    libre: num(d.libre), exceso: num(d.exceso) ?? 0, sin_limite: !!d.sin_limite, pasa: !!d.pasa, aprobado: !!d.aprobado,
    aprobacion: a ? { id: String(a.id), estado: a.estado as 'solicitada', monto_pedido: Number(a.monto_pedido), motivo: (a.motivo as string) ?? null, nota: (a.nota as string) ?? null } : null,
  };
}

/** ¿Se puede confirmar? Sí si no es a crédito, cabe en el límite o gerencia ya lo aprobó. */
export const puedeConfirmar = (c: ControlPedido | null) => !c || !c.aplica || !c.pasa || !!c.aprobado;

export type TipoGestion = 'contacto' | 'promesa' | 'disputa';
export type EstadoGestion = 'abierta' | 'cumplida' | 'incumplida' | 'cerrada';
export const TIPOS_GESTION: Record<TipoGestion, string> = { contacto: 'Contacto', promesa: 'Promesa', disputa: 'Disputa' };
export const MEDIOS_GESTION: { id: string; nombre: string }[] = [
  { id: 'llamada', nombre: 'Llamada' }, { id: 'whatsapp', nombre: 'WhatsApp' }, { id: 'correo', nombre: 'Correo' },
  { id: 'visita', nombre: 'Visita' }, { id: 'reunion', nombre: 'Reunión' }, { id: 'otro', nombre: 'Otro' },
];

export interface Gestion {
  id: string; cliente_id: string; tipo: TipoGestion; medio: string; fecha: string; detalle: string;
  promesa_monto: number | null; promesa_moneda: Moneda | null; promesa_fecha: string | null;
  proxima_accion: string | null; proxima_fecha: string | null; estado: EstadoGestion; cierre_nota: string | null;
}

/** Estado que se muestra: una promesa abierta con fecha pasada queda «vencida» hasta que alguien la cierre. */
export function estadoGestion(g: Pick<Gestion, 'tipo' | 'estado' | 'promesa_fecha' | 'proxima_fecha'>, hoy: string):
  { texto: string; tono: 'ambar' | 'rojo' | 'verde' | 'gris' } {
  if (g.estado === 'cumplida') return { texto: 'Cumplida', tono: 'verde' };
  if (g.estado === 'incumplida') return { texto: 'Incumplida', tono: 'rojo' };
  if (g.estado === 'cerrada') return { texto: 'Cerrada', tono: 'gris' };
  if (g.tipo === 'promesa' && g.promesa_fecha && g.promesa_fecha < hoy) return { texto: 'Promesa vencida', tono: 'rojo' };
  if (g.tipo === 'disputa') return { texto: 'Disputa abierta', tono: 'rojo' };
  if (g.proxima_fecha && g.proxima_fecha < hoy) return { texto: 'Acción atrasada', tono: 'ambar' };
  return { texto: 'Abierta', tono: 'ambar' };
}
