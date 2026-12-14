/**
 * Finanzas · F1 (replanteo del módulo de finanzas con SAP como referencia, aprobado 2026-12-14).
 * Textos y cálculos puros de Finanzas › Posición y Finanzas › Terceros. El libro de partidas, sus permisos y sus
 * reglas viven en la base (20280225000100_fin_f1_partidas.sql y 20280225000200_fin_f1_consultas.sql).
 */

export type Moneda = 'USD' | 'BOB';
export type Lado = 'cobrar' | 'pagar';
export type Tramo = 'por_vencer' | '1_30' | '31_60' | '61_90' | 'mas_90';

export const TRAMOS: { clave: Tramo; texto: string }[] = [
  { clave: 'por_vencer', texto: 'Por vencer' },
  { clave: '1_30', texto: '1 a 30 días' },
  { clave: '31_60', texto: '31 a 60 días' },
  { clave: '61_90', texto: '61 a 90 días' },
  { clave: 'mas_90', texto: 'Más de 90 días' },
];

export const ROLES: Record<string, string> = {
  cliente: 'Cliente', proveedor: 'Proveedor', transportista: 'Transportista', cuadrilla: 'Cuadrilla', impuestos: 'Impuestos',
};

export const CLASE_PARTIDA: Record<string, string> = {
  factura_venta: 'Venta', nota_credito_venta: 'Nota de crédito', anticipo_cliente: 'Anticipo del cliente',
  factura_proveedor: 'Factura de proveedor', liquidacion_acopio: 'Liquidación de maní', semana_estiba: 'Semana de estiba',
  flete: 'Flete', anticipo_proveedor: 'Anticipo entregado', retencion: 'Retención', saldo_inicial: 'Saldo inicial', otro: 'Otro',
};

export const PESTANAS_FINANZAS = [
  { clave: 'posicion', texto: 'Posición', href: '/finanzas' },
  { clave: 'terceros', texto: 'Terceros', href: '/finanzas/terceros' },
  { clave: 'ventas', texto: 'Ventas', href: '/finanzas/ventas' },
  { clave: 'compras', texto: 'Compras', href: '/finanzas/compras' },
  { clave: 'pagos', texto: 'Pagos', href: '/finanzas/pagos' },
] as const;
export type PestanaFinanzas = (typeof PESTANAS_FINANZAS)[number]['clave'];

const num = (v: unknown) => Number(v ?? 0);
const r2 = (n: number) => Math.round(n * 100) / 100;

export interface SaldoTercero {
  tercero_id: string; nombre: string; documento: string | null; roles: string[]; moneda: Moneda;
  nos_deben: number; les_debemos: number; neto: number; vencido_cobrar: number; vencido_pagar: number;
  partidas: number; proximo_vence: string | null;
}

export function leerSaldos(data: unknown): SaldoTercero[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as SaldoTercero),
    roles: Array.isArray(r.roles) ? (r.roles as string[]) : [],
    nos_deben: num(r.nos_deben), les_debemos: num(r.les_debemos), neto: num(r.neto),
    vencido_cobrar: num(r.vencido_cobrar), vencido_pagar: num(r.vencido_pagar), partidas: num(r.partidas),
  }));
}

export interface TotalMoneda { moneda: Moneda; nosDeben: number; lesDebemos: number; neto: number; vencidoCobrar: number; vencidoPagar: number }

/** Totales por moneda (Bs primero). Nunca suma monedas distintas. */
export function totalesPorMoneda(filas: SaldoTercero[]): TotalMoneda[] {
  const m = new Map<Moneda, TotalMoneda>();
  for (const f of filas) {
    const t = m.get(f.moneda) ?? { moneda: f.moneda, nosDeben: 0, lesDebemos: 0, neto: 0, vencidoCobrar: 0, vencidoPagar: 0 };
    t.nosDeben = r2(t.nosDeben + f.nos_deben);
    t.lesDebemos = r2(t.lesDebemos + f.les_debemos);
    t.neto = r2(t.nosDeben - t.lesDebemos);
    t.vencidoCobrar = r2(t.vencidoCobrar + f.vencido_cobrar);
    t.vencidoPagar = r2(t.vencidoPagar + f.vencido_pagar);
    m.set(f.moneda, t);
  }
  return [...m.values()].sort((a, b) => (a.moneda === b.moneda ? 0 : a.moneda === 'BOB' ? -1 : 1));
}

/** Filtro del buscador: nombre o documento, sin acentos ni mayúsculas. */
export function filtrarSaldos(filas: SaldoTercero[], q: string | undefined): SaldoTercero[] {
  const n = (t: string) => t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
  const b = n((q ?? '').trim());
  if (!b) return filas;
  return filas.filter((f) => n(f.nombre).includes(b) || (f.documento ?? '').includes(b));
}

export interface FilaAntiguedad { moneda: Moneda; tramo: Tramo; saldo: number; saldo_bs: number; partidas: number }

export function leerAntiguedad(data: unknown): FilaAntiguedad[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    moneda: r.moneda as Moneda, tramo: r.tramo as Tramo, saldo: num(r.saldo), saldo_bs: num(r.saldo_bs), partidas: num(r.partidas),
  }));
}

/** Tabla de antigüedad: una columna por tramo, una fila por moneda y una fila «Total en Bs». */
export function tablaAntiguedad(filas: FilaAntiguedad[]): { moneda: Moneda | 'BS_TOTAL'; tramos: Record<Tramo, number>; total: number }[] {
  const vacio = (): Record<Tramo, number> => ({ por_vencer: 0, '1_30': 0, '31_60': 0, '61_90': 0, mas_90: 0 });
  const porMoneda = new Map<Moneda, Record<Tramo, number>>();
  const bs = vacio();
  for (const f of filas) {
    const t = porMoneda.get(f.moneda) ?? vacio();
    t[f.tramo] = r2(t[f.tramo] + f.saldo);
    porMoneda.set(f.moneda, t);
    bs[f.tramo] = r2(bs[f.tramo] + f.saldo_bs);
  }
  const suma = (t: Record<Tramo, number>) => r2(Object.values(t).reduce((a, b) => a + b, 0));
  const res: { moneda: Moneda | 'BS_TOTAL'; tramos: Record<Tramo, number>; total: number }[] = (['BOB', 'USD'] as Moneda[])
    .filter((m) => porMoneda.has(m)).map((m) => ({ moneda: m, tramos: porMoneda.get(m)!, total: suma(porMoneda.get(m)!) }));
  if (porMoneda.has('USD')) res.push({ moneda: 'BS_TOTAL', tramos: bs, total: suma(bs) });
  return res;
}

/** Lo vencido (todo menos «por vencer») de una tabla de antigüedad, en Bs. */
export function vencidoBs(filas: FilaAntiguedad[]): number {
  return r2(filas.filter((f) => f.tramo !== 'por_vencer').reduce((a, f) => a + f.saldo_bs, 0));
}

export interface MovimientoCuenta {
  moneda: Moneda; fecha: string; tipo: string; documento: string | null; detalle: string | null;
  debe: number; haber: number; saldo: number; partida_id: string | null; vence_el: string | null;
}

export function leerEstadoCuenta(data: unknown): MovimientoCuenta[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as MovimientoCuenta), debe: num(r.debe), haber: num(r.haber), saldo: num(r.saldo),
  }));
}

/** «Nos debe», «Le debemos» o «Al día», según el signo del saldo (positivo = nos debe). */
export function textoSaldo(saldo: number): string {
  if (Math.abs(saldo) < 0.005) return 'Al día';
  return saldo > 0 ? 'Nos debe' : 'Le debemos';
}

/** Días de atraso de una fecha de vencimiento frente a hoy (0 si no venció). */
export function diasAtraso(vence: string | null, hoy: string): number {
  if (!vence) return 0;
  const d = (Date.parse(`${hoy}T00:00:00Z`) - Date.parse(`${vence.slice(0, 10)}T00:00:00Z`)) / 86400000;
  return d > 0 ? Math.round(d) : 0;
}

/** Primer día del mes de una fecha AAAA-MM-DD, para el estado de cuenta por defecto (tres meses atrás). */
export function desdePorDefecto(hoy: string): string {
  const [a = 0, m = 1] = hoy.split('-').map(Number);
  const total = a * 12 + (m - 1) - 2;
  return `${Math.floor(total / 12)}-${String((total % 12) + 1).padStart(2, '0')}-01`;
}
