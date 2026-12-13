import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { nombresUsuarios } from '@/lib/acopioServidor';
import type { Moneda } from '@/lib/acopioLiquidacion';
import type { AplicacionMov, CuentaAbierta, CuentaMov, PagoMov, TipoPago } from '@/lib/acopioPagos';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Fase 1 · D · Lecturas de las cuentas por pagar a productores. Las cuentas (con su saldo y los avisos de la liquidación,
 * que tesorería no lee en las tablas de la Parte C) y los saldos salen de funciones de la base; pagos y aplicaciones,
 * de sus tablas (las ven administrador, gerencia, producción y tesorería).
 */

/** ¿La base todavía no tiene las cuentas de productores (panel publicado antes de la migración)? */
export const faltaMigracion = (e: { code?: string } | null) => !!e && ['PGRST202', 'PGRST205', '42883', '42P01', '42703'].includes(e.code ?? '');

export type Productor = { id: string; nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null };

export type SaldoProductor = {
  proveedor_id: string; productor: Productor | null; moneda: Moneda; porPagar: number; aFavor: number; saldo: number;
  abiertas: number; vencidas: number; conAvisos: number; ultimo: string | null;
};

async function leerProductores(supabase: Cliente, ids: string[]): Promise<Map<string, Productor>> {
  if (ids.length === 0) return new Map();
  const { data } = await supabase.from('proveedores').select('id, nombre, codigo, documento, zona, municipio').in('id', [...new Set(ids)]);
  return new Map(((data ?? []) as Productor[]).map((p) => [p.id, p]));
}

/** Saldos de todos los productores por moneda, o error si la base no los tiene o no deja. */
export async function leerSaldosProductores(supabase: Cliente): Promise<{ filas: SaldoProductor[]; error: { code?: string } | null }> {
  const { data, error } = await supabase.rpc('saldos_productores_acopio');
  if (error) return { filas: [], error };
  const filas = (data ?? []) as {
    proveedor_id: string; moneda: Moneda; por_pagar_cts: number | string; a_favor_cts: number | string; saldo_cts: number | string;
    cuentas_abiertas: number; vencidas: number; con_avisos: number; ultimo_movimiento: string | null;
  }[];
  const productores = await leerProductores(supabase, filas.map((f) => f.proveedor_id));
  return {
    error: null,
    filas: filas.map((f) => ({
      proveedor_id: f.proveedor_id, productor: productores.get(f.proveedor_id) ?? null, moneda: f.moneda,
      porPagar: Number(f.por_pagar_cts), aFavor: Number(f.a_favor_cts), saldo: Number(f.saldo_cts),
      abiertas: Number(f.cuentas_abiertas), vencidas: Number(f.vencidas), conAvisos: Number(f.con_avisos), ultimo: f.ultimo_movimiento,
    })),
  };
}

export type Cuenta = CuentaAbierta & CuentaMov & { liquidacion_id: string; monto_cts: number };
export type Pago = PagoMov & {
  proveedor_id: string; tipo_cambio: number | null; tipo_cambio_fuente: string | null; tipo_cambio_fecha: string | null; tipo_cambio_motivo: string | null;
  observaciones: string | null; registradoPor: string; registrado_por: string | null; anuladoPor: string | null; anulado_por: string | null; anulado_motivo: string | null;
  anulado_sin_separacion: boolean; disponible_cts: number;
};
export type Aplicacion = AplicacionMov & {
  tipo_cambio: number | null; aplicadoPor: string; aplicado_por: string | null; anuladaPor: string | null; anulada_por: string | null; anulada_motivo: string | null;
  anulada_sin_separacion: boolean;
};

const COLUMNAS_PAGO = 'id, numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, tipo_cambio, tipo_cambio_fuente, tipo_cambio_fecha, tipo_cambio_motivo, observaciones, registrado_por, registrado_en, anulado_por, anulado_en, anulado_motivo, anulado_sin_separacion';
const COLUMNAS_APLICACION = 'id, pago_id, cuenta_id, monto_pago_cts, monto_cts, tipo_cambio, al_registrar, aplicado_por, aplicado_en, anulada_por, anulada_en, anulada_motivo, anulada_sin_separacion';

type FilaPago = Omit<Pago, 'registradoPor' | 'anuladoPor' | 'disponible_cts' | 'monto_cts' | 'tipo_cambio'> & { monto_cts: number | string; tipo_cambio: number | string | null; tipo: TipoPago };
type FilaAplicacion = Omit<Aplicacion, 'aplicadoPor' | 'anuladaPor' | 'monto_cts' | 'monto_pago_cts' | 'tipo_cambio'> & {
  monto_cts: number | string; monto_pago_cts: number | string; tipo_cambio: number | string | null;
};

async function completar(supabase: Cliente, pagos: FilaPago[], aplicaciones: FilaAplicacion[]): Promise<{ pagos: Pago[]; aplicaciones: Aplicacion[] }> {
  const nombres = await nombresUsuarios(supabase, [
    ...pagos.flatMap((p) => [p.registrado_por, p.anulado_por]), ...aplicaciones.flatMap((a) => [a.aplicado_por, a.anulada_por]),
  ]);
  const nombre = (id: string | null) => (id && nombres.get(id)) || '—';
  const apl: Aplicacion[] = aplicaciones.map((a) => ({
    ...a, monto_cts: Number(a.monto_cts), monto_pago_cts: Number(a.monto_pago_cts), tipo_cambio: a.tipo_cambio == null ? null : Number(a.tipo_cambio),
    aplicadoPor: nombre(a.aplicado_por), anuladaPor: a.anulada_en ? nombre(a.anulada_por) : null,
  }));
  return {
    aplicaciones: apl,
    pagos: pagos.map((p) => {
      const monto = Number(p.monto_cts);
      const usado = apl.filter((a) => a.pago_id === p.id && !a.anulada_en).reduce((s, a) => s + a.monto_pago_cts, 0);
      return {
        ...p, monto_cts: monto, tipo_cambio: p.tipo_cambio == null ? null : Number(p.tipo_cambio), registradoPor: nombre(p.registrado_por),
        anuladoPor: p.anulado_en ? nombre(p.anulado_por) : null, disponible_cts: p.anulado_en ? 0 : monto - usado,
      };
    }),
  };
}

export type CuentaProductor = { productor: Productor; cuentas: Cuenta[]; pagos: Pago[]; aplicaciones: Aplicacion[] };

/** Todo lo de un productor: cuentas (con saldo y avisos), pagos y anticipos, y sus aplicaciones. null si no existe. */
export async function leerCuentaProductor(supabase: Cliente, proveedorId: string): Promise<{ datos: CuentaProductor | null; error: { code?: string } | null }> {
  const [{ data: prod }, { data: cuentas, error }, { data: pagos, error: e2 }] = await Promise.all([
    supabase.from('proveedores').select('id, nombre, codigo, documento, zona, municipio').eq('id', proveedorId).maybeSingle(),
    supabase.rpc('cuentas_pagar_productor_acopio', { p_proveedor: proveedorId }),
    supabase.from('pagos_acopio').select(COLUMNAS_PAGO).eq('proveedor_id', proveedorId).order('fecha').order('numero').limit(2000),
  ]);
  if (error || e2) return { datos: null, error: error ?? e2 };
  if (!prod) return { datos: null, error: null };
  const filasPago = (pagos ?? []) as unknown as FilaPago[];
  const filasCuenta = (cuentas ?? []) as (Omit<Cuenta, 'monto_cts' | 'saldo_cts'> & { monto_cts: number | string; saldo_cts: number | string })[];
  let filasApl: FilaAplicacion[] = [];
  const ids = [...filasPago.map((p) => p.id)];
  if (ids.length > 0) {
    const { data } = await supabase.from('aplicaciones_pago_acopio').select(COLUMNAS_APLICACION).in('pago_id', ids).order('aplicado_en').limit(5000);
    filasApl = (data ?? []) as unknown as FilaAplicacion[];
  }
  const { pagos: p, aplicaciones } = await completar(supabase, filasPago, filasApl);
  return {
    error: null,
    datos: {
      productor: prod as Productor,
      cuentas: filasCuenta.map((c) => ({ ...c, monto_cts: Number(c.monto_cts), saldo_cts: Number(c.saldo_cts) })),
      pagos: p, aplicaciones,
    },
  };
}

export type PagoDetalle = { pago: Pago; productor: Productor; aplicaciones: (Aplicacion & { liquidacion: number; moneda_cuenta: Moneda })[] };

/** Un pago o anticipo con su productor y a qué liquidaciones se aplicó (para su comprobante). null si no existe. */
export async function leerPago(supabase: Cliente, id: string): Promise<PagoDetalle | null> {
  const { data } = await supabase.from('pagos_acopio').select(COLUMNAS_PAGO).eq('id', id).maybeSingle();
  if (!data) return null;
  const fila = data as unknown as FilaPago;
  const [{ data: apl }, productores] = await Promise.all([
    supabase.from('aplicaciones_pago_acopio').select(`${COLUMNAS_APLICACION}, cuenta:cuentas_pagar_acopio(numero, moneda)`).eq('pago_id', id).order('aplicado_en'),
    leerProductores(supabase, [fila.proveedor_id]),
  ]);
  const productor = productores.get(fila.proveedor_id);
  if (!productor) return null;
  const filasApl = (apl ?? []) as unknown as (FilaAplicacion & { cuenta: { numero: number; moneda: Moneda } | null })[];
  const { pagos, aplicaciones } = await completar(supabase, [fila], filasApl);
  const pago = pagos[0];
  if (!pago) return null;
  return {
    pago, productor,
    aplicaciones: aplicaciones.map((a, i) => ({ ...a, liquidacion: filasApl[i]?.cuenta?.numero ?? 0, moneda_cuenta: filasApl[i]?.cuenta?.moneda ?? pago.moneda })),
  };
}

/** Tipo de cambio cargado a una fecha (o el último anterior), o null. */
export async function tipoCambioPago(supabase: Cliente, fecha: string): Promise<{ valor: number; fecha: string } | null> {
  const { data } = await supabase.rpc('tipo_cambio_pago_acopio', { p_fecha: fecha });
  const t = data as { valor: number | string; fecha: string } | null;
  return t ? { valor: Number(t.valor), fecha: String(t.fecha).slice(0, 10) } : null;
}

/** Plazo de pago de la configuración (días), null sin plazo, undefined si no se puede leer (tesorería no lee la configuración). */
export async function leerPlazoPago(supabase: Cliente): Promise<number | null | undefined> {
  const { data, error } = await supabase.from('acopio_configuracion').select('pago_plazo_dias').maybeSingle();
  if (error || !data) return undefined;
  const v = (data as { pago_plazo_dias: number | null }).pago_plazo_dias;
  return v == null ? null : Number(v);
}
