/**
 * ERP · E1 · Tesorería (Plan Maestro v2; diseño Subframe «ERP - Tesorería» aprobado 2026-12-13).
 * Textos y cálculos puros de las pantallas Empresas, Cuentas y cajas, Terceros, Conceptos y Centros de costo.
 * Los permisos y las reglas viven en la base (20280201000100_erp_e1_base.sql); aquí solo se muestran.
 */

export type Moneda = 'USD' | 'BOB';
export type VistaTesoreria = 'empresas' | 'cuentas' | 'terceros' | 'conceptos' | 'centros';

export const VISTAS: { clave: VistaTesoreria; texto: string }[] = [
  { clave: 'empresas', texto: 'Empresas' },
  { clave: 'cuentas', texto: 'Cuentas y cajas' },
  { clave: 'terceros', texto: 'Terceros' },
  { clave: 'conceptos', texto: 'Conceptos' },
  { clave: 'centros', texto: 'Centros de costo' },
];

export function vistaValida(v: string | undefined): VistaTesoreria {
  return VISTAS.some((x) => x.clave === v) ? (v as VistaTesoreria) : 'cuentas';
}

export const USO_CUENTA: Record<string, string> = {
  cobros: 'Cobros',
  pagos: 'Pagos',
  cobros_pagos: 'Cobros y pagos',
  pagos_menores: 'Pagos menores',
  otro: 'Otro uso',
};
export const TIPO_CUENTA: Record<string, string> = { corriente: 'Cuenta corriente', ahorro: 'Caja de ahorro', efectivo: 'Efectivo' };
export const ROL_TERCERO: Record<string, string> = {
  cliente: 'Cliente', proveedor: 'Proveedor', transportista: 'Transportista', cuadrilla: 'Cuadrilla',
};
export const CONDICION_TRIBUTARIA: Record<string, string> = {
  con_factura: 'Con factura', sin_factura: 'Sin factura', rau: 'RAU (agropecuario)', exterior: 'Exterior',
};
export const MEDIO_PAGO: Record<string, string> = {
  transferencia: 'Transferencia', cheque: 'Cheque', efectivo: 'Efectivo', qr: 'QR', deposito: 'Depósito',
};
export const TIPO_CONCEPTO: Record<string, string> = { ingreso: 'Ingreso', egreso: 'Egreso', neutro: 'Neutro' };
export const GRUPO_FLUJO: Record<string, string> = {
  operacion: 'Operación', inversion: 'Inversión', financiamiento: 'Financiamiento', sin_efecto: 'Sin efecto',
};

/** «Bs 1.234,50» o «$us 1.234,50». */
export function monto(n: number, moneda: Moneda): string {
  const cifra = n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  return `${moneda === 'USD' ? '$us' : 'Bs'} ${cifra}`;
}

/** «Cobros y pagos», o el valor tal cual si no se conoce. */
export const textoDe = (tabla: Record<string, string>, v: string | null | undefined, vacio = 'Por definir') =>
  v ? tabla[v] ?? v : vacio;

/** «Falta 1», «Faltan 2», «Completos». */
export function textoFaltan(n: number): string {
  if (n <= 0) return 'Completos';
  return n === 1 ? 'Falta 1' : `Faltan ${n}`;
}

/** Fecha AAAA-MM-DD → «31-dic-2026». */
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
export function fechaCorta(iso: string | null | undefined): string {
  if (!iso) return '—';
  const [a, m, d] = iso.slice(0, 10).split('-').map(Number);
  return `${d}-${MESES[(m ?? 1) - 1]}-${a}`;
}

export interface SaldoCuenta {
  moneda: Moneda;
  clase: 'banco' | 'caja';
  /** Saldo de apertura vigente; null = falta cargarlo (nunca se toma como cero). */
  saldo: number | null;
}

export interface TotalesMoneda {
  moneda: Moneda;
  total: number;
  bancos: number;
  cajas: number;
  /** Cuentas de esta moneda sin saldo cargado: el total está incompleto. */
  faltan: number;
}

/** Totales por moneda. Nunca suma monedas distintas; una cuenta sin saldo se cuenta aparte. */
export function totalesPorMoneda(cuentas: SaldoCuenta[]): TotalesMoneda[] {
  const orden: Moneda[] = ['USD', 'BOB'];
  return orden
    .map((moneda) => {
      const de = cuentas.filter((c) => c.moneda === moneda);
      return {
        moneda,
        total: Math.round(de.reduce((s, c) => s + (c.saldo ?? 0), 0) * 100) / 100,
        bancos: de.filter((c) => c.clase === 'banco').length,
        cajas: de.filter((c) => c.clase === 'caja').length,
        faltan: de.filter((c) => c.saldo === null).length,
      };
    })
    .filter((t) => t.bancos + t.cajas > 0);
}

/** Todo en Bs al tipo de cambio de referencia; null si no hay tipo de cambio y hay montos en USD. */
export function totalEnBs(totales: TotalesMoneda[], tc: number | null): number | null {
  let bs = 0;
  for (const t of totales) {
    if (t.moneda === 'BOB') bs += t.total;
    else if (t.total !== 0) {
      if (!tc) return null;
      bs += t.total * tc;
    }
  }
  return Math.round(bs * 100) / 100;
}

/** «1 cuenta bancaria y 2 cajas». */
export function textoCuentas(bancos: number, cajas: number): string {
  const b = bancos === 0 ? '' : bancos === 1 ? '1 cuenta bancaria' : `${bancos} cuentas bancarias`;
  const c = cajas === 0 ? '' : cajas === 1 ? '1 caja' : `${cajas} cajas`;
  return [b, c].filter(Boolean).join(' y ') || 'Sin cuentas';
}

/** Lee un monto escrito a mano: «6.400,50», «6400.50», «6,400.50», «6400». */
export function leerMonto(texto: string | null | undefined): number | null {
  if (!texto) return null;
  let t = texto.replace(/[^\d.,-]/g, '');
  if (!t || !/\d/.test(t)) return null;
  const coma = t.lastIndexOf(',');
  const punto = t.lastIndexOf('.');
  if (coma > punto) t = t.replace(/\./g, '').replace(',', '.');
  else if (punto > coma && coma >= 0) t = t.replace(/,/g, '');
  else if (punto >= 0 && coma < 0) {
    // Solo puntos: «45.650» (miles) si hay 3 cifras tras cada punto; si no, decimal.
    const partes = t.split('.');
    if (partes.length > 2 || (partes[1]?.length === 3)) t = partes.join('');
  } else if (coma >= 0 && punto < 0) {
    const partes = t.split(',');
    t = partes.length > 2 || partes[1]?.length === 3 ? partes.join('') : partes.join('.');
  }
  const n = Number(t);
  return Number.isFinite(n) ? Math.round(n * 100) / 100 : null;
}
