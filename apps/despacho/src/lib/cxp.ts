import { TRAMOS, type Tramo } from './creditoCobranza.ts';
import { controlSalida, sumarDias, type Limites, LIMITES_INICIALES, type Moneda } from './tesoreria.ts';

// ---------------------------------------------------------------------------
// ERP · E5a · Cuentas por pagar generales (diseño «CxP - E5 …» aprobado 2026-12-13). Las reglas viven en
// 20280207000100_erp_e5a_cxp.sql: aquí solo se arma lo que se muestra y lo que el formulario adelanta.
// ---------------------------------------------------------------------------

export { TRAMOS, type Tramo };

export type TipoDocumentoCxp = 'factura' | 'recibo' | 'liquidacion' | 'contrato' | 'otro';
export const TIPO_DOCUMENTO_CXP: Record<TipoDocumentoCxp, string> = {
  factura: 'Factura', recibo: 'Recibo', liquidacion: 'Liquidación', contrato: 'Contrato', otro: 'Otro (sin número)',
};
export type EstadoDocumentoCxp = 'por_aprobar' | 'observado' | 'aprobado' | 'anulado';
export const ESTADO_DOCUMENTO_CXP: Record<EstadoDocumentoCxp, string> = {
  por_aprobar: 'Por aprobar', observado: 'Observado', aprobado: 'Aprobado', anulado: 'Anulado',
};
export type Prioridad = 'alta' | 'normal' | 'baja';
export const PRIORIDAD: Record<Prioridad, string> = { alta: 'Alta', normal: 'Normal', baja: 'Baja' };
export type TipoRetencion = 'ninguna' | 'bienes' | 'servicios';
export const TIPO_RETENCION: Record<TipoRetencion, string> = {
  ninguna: 'Sin retención', bienes: 'Compra de bienes sin factura', servicios: 'Servicios sin factura',
};
export interface ConfigRetencion { validada: boolean; iue: number; it: number; nota?: string | null }
export type Retenciones = Record<'bienes' | 'servicios', ConfigRetencion>;
export const RETENCIONES_INICIALES: Retenciones = {
  bienes: { validada: false, iue: 5, it: 3 }, servicios: { validada: false, iue: 12.5, it: 3 },
};
export const UMBRAL_BANCARIZACION = 50000;

const r2 = (x: number) => Math.round(x * 100) / 100;

export function leerRetenciones(valor: unknown): Retenciones {
  const v = (valor ?? {}) as Partial<Record<'bienes' | 'servicios', Partial<ConfigRetencion>>>;
  const una = (k: 'bienes' | 'servicios'): ConfigRetencion => ({
    validada: Boolean(v[k]?.validada), iue: Number(v[k]?.iue ?? RETENCIONES_INICIALES[k].iue),
    it: Number(v[k]?.it ?? RETENCIONES_INICIALES[k].it), nota: v[k]?.nota ?? null,
  });
  return { bienes: una('bienes'), servicios: una('servicios') };
}

/** Retención (mismo cálculo que la base): tasa IUE + IT sobre el monto, redondeada a centavos. */
export function calcularRetencion(montoTotal: number, tipo: TipoRetencion, r: Retenciones): { tasa: number; monto: number; neto: number } {
  if (tipo === 'ninguna') return { tasa: 0, monto: 0, neto: r2(montoTotal) };
  const tasa = r[tipo].iue + r[tipo].it;
  const ret = r2((montoTotal * tasa) / 100);
  return { tasa, monto: ret, neto: r2(montoTotal - ret) };
}

/** Vencimiento por defecto de la retención: el 15 del mes siguiente al documento. */
export function venceRetencion(fecha: string): string {
  const a = Number(fecha.slice(0, 4));
  const m = Number(fecha.slice(5, 7));
  const sig = m === 12 ? { a: a + 1, m: 1 } : { a, m: m + 1 };
  return `${sig.a}-${String(sig.m).padStart(2, '0')}-15`;
}

export interface CuotaBorrador { monto: number; vence: string; prioridad: Prioridad }

/** Reparte un total en n cuotas iguales (la última absorbe los centavos), cada «cada» días desde «primera». */
export function repartirCuotas(total: number, n: number, primera: string, cada: number): CuotaBorrador[] {
  const k = Math.max(1, Math.min(59, Math.floor(n)));
  const base = Math.floor((total * 100) / k) / 100;
  return Array.from({ length: k }, (_, i) => ({
    monto: i === k - 1 ? r2(total - base * (k - 1)) : base,
    vence: sumarDias(primera, i * cada),
    prioridad: 'normal' as Prioridad,
  }));
}

export const sumaCuotas = (c: { monto: number }[]) => r2(c.reduce((s, x) => s + (Number.isFinite(x.monto) ? x.monto : 0), 0));

/** Quién aprueba un documento: por debajo del primer límite basta registrar. */
export function quienAprueba(equivalenteBs: number, l: Limites = LIMITES_INICIALES): { aprobaciones: 0 | 1 | 2; propietario: boolean; texto: string } {
  if (equivalenteBs < l.una_aprobacion) {
    return { aprobaciones: 0, propietario: false, texto: `Menos de Bs ${l.una_aprobacion.toLocaleString('es-BO')}: basta con registrarlo.` };
  }
  return controlSalida(equivalenteBs, l);
}

export const requiereBancarizar = (equivalenteBs: number, umbral = UMBRAL_BANCARIZACION) => equivalenteBs >= umbral;

// --- Lo que debemos ---------------------------------------------------------
export interface CuotaSaldo {
  cuota_id: string; documento_id: string; documento: string; tercero_id: string; tercero: string; destino: 'proveedor' | 'retencion';
  moneda: Moneda; monto: number; saldo: number; vence_contractual: string; vence_el: string; reprogramada: boolean;
  prioridad: Prioridad; en_disputa: boolean; requiere_bancarizar: boolean; concepto: string; centro: string | null;
}

export function leerCuotasSaldo(data: unknown): CuotaSaldo[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as CuotaSaldo), monto: Number(r.monto ?? 0), saldo: Number(r.saldo ?? 0),
  }));
}

/** Tramo de una cuota a una fecha (mismos 9 tramos que Cobranzas). */
export function tramoDe(vence: string, hoy: string): Tramo {
  const d = Math.round((Date.parse(`${hoy}T00:00:00Z`) - Date.parse(`${vence}T00:00:00Z`)) / 86400000);
  if (d < 0) return 'por_vencer';
  if (d === 0) return 'hoy';
  if (d <= 7) return 'd1_7';
  if (d <= 15) return 'd8_15';
  if (d <= 30) return 'd16_30';
  if (d <= 60) return 'd31_60';
  if (d <= 90) return 'd61_90';
  return 'd90';
}

export interface ResumenDeuda { moneda: Moneda; debemos: number; vencido: number; proximos7: number; enDisputa: number; cuotas: number }

/** Tarjetas por moneda: lo que debemos, lo vencido, lo que vence en los próximos 7 días y lo que está en disputa. */
export function resumenDeuda(cuotas: CuotaSaldo[], hoy: string): ResumenDeuda[] {
  const limite = sumarDias(hoy, 7);
  const por = new Map<Moneda, ResumenDeuda>();
  for (const c of cuotas) {
    const r = por.get(c.moneda) ?? { moneda: c.moneda, debemos: 0, vencido: 0, proximos7: 0, enDisputa: 0, cuotas: 0 };
    r.debemos += c.saldo;
    r.cuotas += 1;
    if (c.vence_el < hoy) r.vencido += c.saldo;
    else if (c.vence_el <= limite) r.proximos7 += c.saldo;
    if (c.en_disputa) r.enDisputa += c.saldo;
    por.set(c.moneda, r);
  }
  return [...por.values()].map((r) => ({ ...r, debemos: r2(r.debemos), vencido: r2(r.vencido), proximos7: r2(r.proximos7), enDisputa: r2(r.enDisputa) }))
    .sort((a, b) => (a.moneda === 'BOB' ? -1 : 1) - (b.moneda === 'BOB' ? -1 : 1));
}

export interface AntiguedadTercero {
  clave: string; tercero: string; destino: 'proveedor' | 'retencion'; moneda: Moneda; tramos: Record<Tramo, number>;
  total: number; vencido: number; enDisputa: number;
}

/** Una fila por tercero (o retención) y moneda, ordenada por lo vencido. */
export function antiguedadPorTercero(cuotas: CuotaSaldo[], hoy: string): AntiguedadTercero[] {
  const por = new Map<string, AntiguedadTercero>();
  for (const c of cuotas) {
    const k = `${c.tercero_id}|${c.destino}|${c.moneda}`;
    const f = por.get(k) ?? {
      clave: k, tercero: c.tercero, destino: c.destino, moneda: c.moneda,
      tramos: Object.fromEntries(TRAMOS.map((t) => [t.id, 0])) as Record<Tramo, number>, total: 0, vencido: 0, enDisputa: 0,
    };
    const t = tramoDe(c.vence_el, hoy);
    f.tramos[t] = r2(f.tramos[t] + c.saldo);
    f.total = r2(f.total + c.saldo);
    if (TRAMOS.find((x) => x.id === t)?.alerta) f.vencido = r2(f.vencido + c.saldo);
    if (c.en_disputa) f.enDisputa = r2(f.enDisputa + c.saldo);
    por.set(k, f);
  }
  return [...por.values()].sort((a, b) => b.vencido - a.vencido || b.total - a.total || a.tercero.localeCompare(b.tercero));
}
