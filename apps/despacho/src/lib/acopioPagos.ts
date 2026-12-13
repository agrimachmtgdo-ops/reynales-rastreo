/**
 * Fase 1 · D · Acopio de maní: cuentas por pagar a productores, anticipos y pagos. Lógica pura, sin base de datos, para
 * el panel (saldos, sugerencia de aplicación y estado de cuenta). Es la misma cuenta que la base
 * (acopio_convertir_cts, acopio_saldo_cuenta, acopio_disponible_pago en 20271204000100_acopio_cuentas_productores.sql),
 * que es la que guarda y la que se niega.
 * Todo en centavos enteros. Un pago en la otra moneda se convierte UNA vez por aplicación con el tipo de cambio del
 * pago (desde ,5 hacia arriba): USD → Bs = c × tc; Bs → USD = c ÷ tc.
 * El saldo es lo que la empresa debe al productor: positivo, por pagar; negativo, anticipos o pagos de más a favor de la
 * empresa. La app registra pagos: no mueve dinero.
 */
import { leerDecimal } from './acopioCalidad.ts';
import { fechaCorta, MONEDAS, type Moneda } from './acopioLiquidacion.ts';

export type Medio = 'efectivo' | 'transferencia' | 'cheque' | 'deposito';
export const MEDIOS: Record<Medio, { texto: string; referencia: string | null }> = {
  efectivo: { texto: 'Efectivo', referencia: null },
  transferencia: { texto: 'Transferencia', referencia: 'Número de operación' },
  cheque: { texto: 'Cheque', referencia: 'Número de cheque' },
  deposito: { texto: 'Depósito', referencia: 'Número de depósito' },
};
export const textoMedio = (m: string) => MEDIOS[m as Medio]?.texto ?? m;
export type TipoPago = 'pago' | 'anticipo';
export const TIPOS_PAGO: Record<TipoPago, string> = { pago: 'Pago de liquidaciones', anticipo: 'Anticipo' };

/** «CP-00012»: comprobante de pago o anticipo. */
export const numeroComprobante = (n: number) => `CP-${String(n).padStart(5, '0')}`;

/** «1.234,56 USD» o «−12,30 Bs» desde centavos. */
export function centavosTexto(cts: number | null | undefined, moneda: Moneda | string): string {
  if (cts == null || !Number.isFinite(Number(cts))) return '—';
  const n = Number(cts);
  const t = (Math.abs(n) / 100).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  return `${n < 0 ? '−' : ''}${t} ${MONEDAS[moneda as Moneda]?.simbolo ?? moneda}`;
}

/** Monto escrito (coma o punto decimal, hasta 2 decimales) en centavos; null si está vacío; NaN si no vale. */
export function aCentavos(texto: string | null | undefined): number | null {
  const v = leerDecimal(texto);
  if (v === null) return null;
  if (Number.isNaN(v) || v <= 0) return NaN;
  const t = (texto ?? '').trim().replace(/\s+/g, '').replace(',', '.');
  const [ent, dec = ''] = t.split('.');
  if (dec.length > 2) return NaN;
  return Number(ent || '0') * 100 + Number((dec + '00').slice(0, 2));
}

/** Tipo de cambio en diezmilésimas (como numeric(10,4) de la base). */
const diezmil = (tc: number) => BigInt(Math.round(tc * 10000));

/**
 * Centavos de una moneda a la otra con el tipo de cambio (Bs por USD), redondeando una vez desde ,5 hacia arriba.
 * Misma moneda: igual. 100,00 Bs a 6,96 → 14,37 USD; 14,37 USD → 100,02 Bs; 0,87 Bs → 0,13 USD.
 */
export function convertirCts(cts: number, de: Moneda, a: Moneda, tipoCambio: number | null): number {
  if (de === a) return cts;
  if (tipoCambio == null || !(tipoCambio > 0)) throw new Error(`Falta el tipo de cambio para convertir de ${de} a ${a}.`);
  const c = BigInt(cts);
  const t = diezmil(tipoCambio);
  if (de === 'USD') return Number((2n * c * t + 10000n) / 20000n);
  return Number((2n * c * 10000n + t) / (2n * t));
}

/**
 * ¿Lo que un abono pasa del saldo (en centavos de la moneda de la cuenta) es menos que un centavo de la moneda del pago?
 * Solo pasa al pagar en USD una cuenta en Bs: 1 centavo de dólar son tc centavos de boliviano. La base topa entonces el
 * abono en el saldo para que la cuenta se cierre (acopio_aplicar).
 */
export function excesoTolerable(excesoCts: number, monedaCuenta: Moneda, monedaPago: Moneda, tipoCambio: number | null): boolean {
  if (excesoCts <= 0 || monedaCuenta === monedaPago || tipoCambio == null || !(tipoCambio > 0)) return false;
  const t = diezmil(tipoCambio);
  // En diezmilésimas de centavo de Bs: exceso × (tc si la cuenta es en USD) < 1 centavo del pago (× tc si es en USD).
  const exceso = BigInt(excesoCts) * (monedaCuenta === 'USD' ? t : 10000n);
  const centavoPago = monedaPago === 'USD' ? t : 10000n;
  return exceso < centavoPago;
}

/**
 * Lo que se abona a la cuenta por un monto del pago: lo convertido, topado en el saldo si lo pasa por menos de un
 * centavo de la moneda del pago (como la base). Si lo pasa por más, devuelve lo convertido (la base lo niega).
 */
export function abonoCts(montoPagoCts: number, monedaPago: Moneda, monedaCuenta: Moneda, tipoCambio: number | null, saldoCts: number): number {
  const credito = convertirCts(montoPagoCts, monedaPago, monedaCuenta, tipoCambio);
  return credito > saldoCts && saldoCts > 0 && excesoTolerable(credito - saldoCts, monedaCuenta, monedaPago, tipoCambio) ? saldoCts : credito;
}

/**
 * Cuánto del pago (en su moneda) salda la cuenta (en la suya). En la misma moneda es el saldo. En la otra, el menor monto
 * cuyo abono cubre el saldo si lo pasa por menos de un centavo del pago (la base lo topa y la cuenta se cierra: 998,50 Bs
 * con 143,47 USD a 6,96); si no hay ninguno así, el mayor que no pasa el saldo (quedan unos centavos por completar).
 */
export function montoParaSaldar(saldoCts: number, monedaCuenta: Moneda, monedaPago: Moneda, tipoCambio: number | null): number {
  if (saldoCts <= 0) return 0;
  if (monedaCuenta === monedaPago) return saldoCts;
  let p = convertirCts(saldoCts, monedaCuenta, monedaPago, tipoCambio);
  while (p > 0 && convertirCts(p, monedaPago, monedaCuenta, tipoCambio) > saldoCts) p -= 1;
  const siguiente = convertirCts(p + 1, monedaPago, monedaCuenta, tipoCambio);
  if (convertirCts(p, monedaPago, monedaCuenta, tipoCambio) < saldoCts && siguiente > saldoCts
    && excesoTolerable(siguiente - saldoCts, monedaCuenta, monedaPago, tipoCambio)) return p + 1;
  return p;
}

/** Una cuenta por pagar abierta, como la devuelve cuentas_pagar_productor_acopio(). */
export type CuentaAbierta = {
  id: string; numero: number; fecha: string; moneda: Moneda; saldo_cts: number; estado: string; avisos: string | null; vence_el: string | null;
};
export type Aplicacion = { cuenta_id: string; numero: number; monto_cts: number; credito_cts: number; moneda: Moneda };

/** ¿Se le puede aplicar un pago a esta cuenta? Vigente, con saldo y sin avisos sin resolver. */
export const cuentaPagable = (c: Pick<CuentaAbierta, 'estado' | 'saldo_cts' | 'avisos'>) => c.estado === 'vigente' && c.saldo_cts > 0 && !c.avisos;

/**
 * Sugerencia de aplicación: lo disponible del pago va a las liquidaciones más antiguas primero (fecha y número), cada una
 * hasta su saldo. Salta las que tienen avisos, las anuladas y, sin tipo de cambio, las de la otra moneda. Lo que sobra
 * queda a favor de la empresa (como anticipo). Es solo una sugerencia: tesorería la cambia antes de guardar.
 */
export function sugerenciaFifo(cuentas: CuentaAbierta[], disponibleCts: number, monedaPago: Moneda, tipoCambio: number | null): { aplicaciones: Aplicacion[]; resto: number } {
  const orden = [...cuentas].filter(cuentaPagable).sort((a, b) => (a.fecha < b.fecha ? -1 : a.fecha > b.fecha ? 1 : a.numero - b.numero));
  let resto = Math.max(0, disponibleCts);
  const aplicaciones: Aplicacion[] = [];
  for (const c of orden) {
    if (resto <= 0) break;
    if (c.moneda !== monedaPago && !(tipoCambio != null && tipoCambio > 0)) continue;
    const tope = montoParaSaldar(c.saldo_cts, c.moneda, monedaPago, tipoCambio);
    const monto = Math.min(resto, tope);
    if (monto <= 0) continue;
    const credito = abonoCts(monto, monedaPago, c.moneda, tipoCambio, c.saldo_cts);
    if (credito <= 0) continue;
    aplicaciones.push({ cuenta_id: c.id, numero: c.numero, monto_cts: monto, credito_cts: credito, moneda: c.moneda });
    resto -= monto;
  }
  return { aplicaciones, resto };
}

// ---------------------------------------------------------------------------
// Saldos y estado de cuenta
// ---------------------------------------------------------------------------

export type CuentaMov = {
  id: string; numero: number; moneda: Moneda; monto_cts: number; aprobada_en: string; estado: string; anulada_en: string | null;
};
export type PagoMov = {
  id: string; numero: number; tipo: TipoPago; fecha: string; moneda: Moneda; monto_cts: number; medio: string; referencia: string | null;
  registrado_en: string; anulado_en: string | null;
} & Partial<TipoCambioPago>;

/**
 * Tipo de cambio cargado a la fecha de un pago y las reglas de los pagos (tipo_cambio_pago_acopio): valor y fecha (null
 * si no hay), vigente (no tiene más de maxDias días: si no, no se usa), banda del escrito a mano por tesorería (±%) y
 * días hacia atrás que registra tesorería.
 */
export type TipoCambioDelPago = {
  valor: number | null; fecha: string | null; vigente: boolean; maxDias: number; toleranciaPct: number; atrasDias: number;
};

/** Banda del tipo de cambio que tesorería escribe a mano: [mínimo, máximo] alrededor del cargado vigente, o null. */
export function bandaTipoCambio(t: Pick<TipoCambioDelPago, 'valor' | 'vigente' | 'toleranciaPct'> | null): [number, number] | null {
  if (!t || !t.vigente || t.valor == null) return null;
  return [t.valor * (1 - t.toleranciaPct / 100), t.valor * (1 + t.toleranciaPct / 100)];
}

/** El tipo de cambio de un pago como lo guarda la base (pagos_acopio). */
export type TipoCambioPago = {
  tipo_cambio: number | null; tipo_cambio_fuente: string | null; tipo_cambio_fecha: string | null; tipo_cambio_motivo: string | null;
  tipo_cambio_oficial: number | null; tipo_cambio_oficial_fecha: string | null; tc_fuera_banda: boolean; tipo_cambio_puesto_en: string | null;
};

const decimalTexto = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 4 });

/**
 * El tipo de cambio de un pago en texto: «6,96 del 13/12/2026 (cargado)» o, escrito a mano, «6,90 escrito a mano (oficial
 * 6,96 del 13/12/2026) · motivo», con «fuera de banda» si se apartó de la banda o no había oficial vigente, y «puesto
 * después» si gerencia se lo puso a un anticipo registrado sin él. null sin tipo de cambio.
 */
export function textoTipoCambio(p: Partial<TipoCambioPago>): string | null {
  if (p.tipo_cambio == null) return null;
  const tc = decimalTexto(Number(p.tipo_cambio));
  if (p.tipo_cambio_fuente !== 'manual') return `${tc} Bs por USD${p.tipo_cambio_fecha ? `, cargado del ${fechaCorta(p.tipo_cambio_fecha)}` : ''}`;
  const oficial = p.tipo_cambio_oficial != null && p.tipo_cambio_oficial_fecha
    ? `oficial ${decimalTexto(Number(p.tipo_cambio_oficial))} del ${fechaCorta(p.tipo_cambio_oficial_fecha)}` : 'sin oficial cargado';
  return [`${tc} Bs por USD escrito a mano (${oficial})`, p.tipo_cambio_motivo, p.tc_fuera_banda ? 'FUERA DE BANDA' : null,
    p.tipo_cambio_puesto_en ? 'puesto después por gerencia' : null].filter(Boolean).join(' · ');
}
export type AplicacionMov = {
  id: number; pago_id: string; cuenta_id: string; monto_pago_cts: number; monto_cts: number; al_registrar: boolean; aplicado_en: string;
  anulada_en: string | null;
};

/** Saldo de una cuenta: su monto menos lo abonado por aplicaciones sin anular (0 si la cuenta está anulada). */
export function saldoCuenta(c: Pick<CuentaMov, 'id' | 'monto_cts' | 'estado'>, aplicaciones: AplicacionMov[]): number {
  if (c.estado !== 'vigente') return 0;
  return c.monto_cts - aplicaciones.filter((a) => a.cuenta_id === c.id && !a.anulada_en).reduce((s, a) => s + a.monto_cts, 0);
}

/** Lo que queda de un pago o anticipo sin aplicar (0 si está anulado). */
export function disponiblePago(p: Pick<PagoMov, 'id' | 'monto_cts' | 'anulado_en'>, aplicaciones: AplicacionMov[]): number {
  if (p.anulado_en) return 0;
  return p.monto_cts - aplicaciones.filter((a) => a.pago_id === p.id && !a.anulada_en).reduce((s, a) => s + a.monto_pago_cts, 0);
}

export type Saldo = { moneda: Moneda; porPagar: number; aFavor: number; saldo: number };

/** Saldo por moneda: por pagar (saldos de las cuentas vigentes), a favor (pagos sin aplicar) y neto. */
export function saldosPorMoneda(cuentas: CuentaMov[], pagos: PagoMov[], aplicaciones: AplicacionMov[]): Saldo[] {
  const r: Record<Moneda, Saldo> = { USD: { moneda: 'USD', porPagar: 0, aFavor: 0, saldo: 0 }, BOB: { moneda: 'BOB', porPagar: 0, aFavor: 0, saldo: 0 } };
  for (const c of cuentas) r[c.moneda].porPagar += saldoCuenta(c, aplicaciones);
  for (const p of pagos) r[p.moneda].aFavor += disponiblePago(p, aplicaciones);
  for (const s of Object.values(r)) s.saldo = s.porPagar - s.aFavor;
  const usadas = new Set<Moneda>([...cuentas.map((c) => c.moneda), ...pagos.map((p) => p.moneda)]);
  return (['USD', 'BOB'] as Moneda[]).filter((m) => usadas.has(m)).map((m) => r[m]);
}

/** Fecha (AAAA-MM-DD) en La Paz de un instante. */
export function fechaLaPaz(iso: string): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(iso));
}

export type Movimiento = {
  fecha: string; en: string; concepto: string; detalle: string | null;
  /** Cambio del saldo en cada moneda (positivo: la empresa debe más). */
  cambio: Partial<Record<Moneda, number>>;
  /** Saldo después del movimiento, en cada moneda usada hasta ahí. */
  saldo: Partial<Record<Moneda, number>>;
};

const textoLiquidacion = (n: number) => `L-${String(n).padStart(5, '0')}`;

/**
 * Estado de cuenta de un productor: movimientos en orden (fecha y hora) con el saldo acumulado por moneda.
 * Liquidación aprobada: +monto. Pago o anticipo: −monto (en su moneda). Aplicación de un pago a una liquidación en la otra
 * moneda: +lo aplicado en la moneda del pago y −lo abonado en la de la liquidación (en la misma moneda no cambia el saldo:
 * se muestra para saber a qué se aplicó). Las anulaciones hacen lo contrario el día que se anulan. El saldo final de
 * cada moneda es lo por pagar menos lo a favor (saldosPorMoneda).
 */
export function estadoDeCuenta(cuentas: CuentaMov[], pagos: PagoMov[], aplicaciones: AplicacionMov[]): Movimiento[] {
  const cuentaDe = new Map(cuentas.map((c) => [c.id, c]));
  const pagoDe = new Map(pagos.map((p) => [p.id, p]));
  const filas: (Omit<Movimiento, 'saldo'> & { rango: number })[] = [];
  for (const c of cuentas) {
    filas.push({ fecha: fechaLaPaz(c.aprobada_en), en: c.aprobada_en, rango: 0, concepto: `Liquidación ${textoLiquidacion(c.numero)} aprobada`, detalle: null, cambio: { [c.moneda]: c.monto_cts } });
    if (c.anulada_en) {
      filas.push({ fecha: fechaLaPaz(c.anulada_en), en: c.anulada_en, rango: 5, concepto: `Liquidación ${textoLiquidacion(c.numero)} anulada`, detalle: null, cambio: { [c.moneda]: -c.monto_cts } });
    }
  }
  for (const p of pagos) {
    const tcManual = p.tipo_cambio_fuente === 'manual' ? textoTipoCambio(p) : null;
    const ref = [[textoMedio(p.medio), p.referencia].filter(Boolean).join(' '), tcManual ? `TC ${tcManual}` : null].filter(Boolean).join(' · ');
    filas.push({ fecha: p.fecha, en: p.registrado_en, rango: 1, concepto: `${p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'} ${numeroComprobante(p.numero)}`, detalle: ref, cambio: { [p.moneda]: -p.monto_cts } });
    if (p.anulado_en) {
      filas.push({ fecha: fechaLaPaz(p.anulado_en), en: p.anulado_en, rango: 4, concepto: `${p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'} ${numeroComprobante(p.numero)} anulado`, detalle: null, cambio: { [p.moneda]: p.monto_cts } });
    }
  }
  for (const a of aplicaciones) {
    const p = pagoDe.get(a.pago_id);
    const c = cuentaDe.get(a.cuenta_id);
    if (!p || !c) continue;
    const cambio = (signo: number): Partial<Record<Moneda, number>> => p.moneda === c.moneda
      ? { [c.moneda]: 0 }
      : { [p.moneda]: signo * a.monto_pago_cts, [c.moneda]: -signo * a.monto_cts };
    const que = `${numeroComprobante(p.numero)} → ${textoLiquidacion(c.numero)}`;
    const conv = p.moneda === c.moneda ? centavosTexto(a.monto_cts, c.moneda) : `${centavosTexto(a.monto_pago_cts, p.moneda)} = ${centavosTexto(a.monto_cts, c.moneda)}`;
    filas.push({ fecha: a.al_registrar ? p.fecha : fechaLaPaz(a.aplicado_en), en: a.aplicado_en, rango: 2, concepto: `Aplicación ${que}`, detalle: conv, cambio: cambio(1) });
    if (a.anulada_en) {
      filas.push({ fecha: fechaLaPaz(a.anulada_en), en: a.anulada_en, rango: 3, concepto: `Aplicación ${que} anulada`, detalle: conv, cambio: cambio(-1) });
    }
  }
  filas.sort((x, y) => (x.fecha < y.fecha ? -1 : x.fecha > y.fecha ? 1 : x.en < y.en ? -1 : x.en > y.en ? 1 : x.rango - y.rango));
  const acumulado: Partial<Record<Moneda, number>> = {};
  return filas.map(({ rango: _r, ...f }) => {
    for (const [m, v] of Object.entries(f.cambio) as [Moneda, number][]) acumulado[m] = (acumulado[m] ?? 0) + v;
    return { ...f, saldo: { ...acumulado } };
  });
}

/** Días hasta el vencimiento (negativo: vencida), o null sin plazo. */
export function diasParaVencer(venceEl: string | null, hoy: string): number | null {
  if (!venceEl) return null;
  return Math.round((Date.parse(`${venceEl.slice(0, 10)}T00:00:00Z`) - Date.parse(`${hoy}T00:00:00Z`)) / 86400000);
}

// ---------------------------------------------------------------------------
// Plazo de pago (20271211000100): al contado (0 días) o a crédito, según lo pactado con cada productor
// ---------------------------------------------------------------------------

export type OrigenPlazo = 'general' | 'pactado' | 'manual';
export const ORIGENES_PLAZO: Record<OrigenPlazo, string> = {
  general: 'plazo general de la campaña', pactado: 'pactado con el productor', manual: 'cambiado por gerencia',
};

/** «Pago: al contado» (0), «Pago a N días» o «Sin plazo» (vacío). */
export function textoPlazoPago(dias: number | null | undefined): string {
  if (dias == null) return 'Sin plazo';
  if (dias === 0) return 'Pago: al contado';
  return `Pago a ${dias} ${dias === 1 ? 'día' : 'días'}`;
}

/** Vencimiento de una liquidación aprobada: la fecha de la aprobación en La Paz más el plazo (null = sin plazo). */
export function venceDesdeAprobacion(aprobadoEn: string, dias: number | null | undefined): string | null {
  if (dias == null) return null;
  return new Date(Date.parse(`${fechaLaPaz(aprobadoEn)}T00:00:00Z`) + dias * 86400000).toISOString().slice(0, 10);
}

/** Días de plazo escritos («0» a «365»; vacío = sin plazo): el número, null si está vacío o NaN si no vale. */
export function leerPlazoDias(t: string | null | undefined): number | null {
  const v = (t ?? '').trim();
  if (v === '') return null;
  return /^\d{1,3}$/.test(v) && Number(v) <= 365 ? Number(v) : Number.NaN;
}
