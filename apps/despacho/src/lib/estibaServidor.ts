import { detalleError } from '@/lib/errores';
import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { CuadrillaLiquidacion, Liquidacion } from '@/lib/estiba';
import { movimientos, type FilaAnticipo, type FilaPago } from '@/lib/estibaHistorial';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

const valida = (f: unknown) => (typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f)) ? f : null);
const uuid = (x: unknown) => (typeof x === 'string' && /^[0-9a-f-]{36}$/i.test(x) ? x : null);

/** Semana y cuadrilla pedidas por la dirección (?semana=AAAA-MM-DD&cuadrilla=<id>); null si no son válidas. */
export function semanaYCuadrilla(sp: Record<string, string | string[] | undefined>) {
  const semana = valida(sp.semana);
  const cuadrilla = uuid(sp.cuadrilla);
  return semana && cuadrilla && new Date(`${semana}T00:00:00Z`).getUTCDay() === 1 ? { semana, cuadrilla } : null;
}

/** La liquidación de una cuadrilla en una semana (como la ve quien consulta). */
export async function cargarLiquidacionCuadrilla(supabase: Cliente, semana: string, cuadrilla: string) {
  const { data, error } = await supabase.rpc('liquidacion_estiba', { p_semana: semana });
  if (error) return { error: detalleError(error), liq: null, fila: null };
  const liq = data as Liquidacion;
  const fila = (liq.cuadrillas.find((c) => c.cuadrilla_id === cuadrilla) ?? null) as CuadrillaLiquidacion | null;
  return { error: null, liq, fila };
}

/**
 * P5 · Pagos de semana y anticipos entregados entre dos fechas (Bolivia), con o sin filtro de cuadrilla,
 * incluidos los anulados (se muestran tachados y no suman). Solo quien ve costos los puede leer (RLS).
 */
export async function cargarMovimientosEstiba(supabase: Cliente, desde: string, hasta: string, cuadrilla?: string) {
  // Los pagos anteriores a P3 no tienen fecha_pago: se buscan también por el día en que se marcaron.
  let qp = supabase.from('pagos_estiba')
    .select('id, semana, cuadrilla_id, total_bs, pagada_en, numero, fecha_pago, medio, referencia, recibio, recibio_ci, comprobante, nota, anulado_en, motivo_anulacion, cuadrilla_nombre, cuadrilla_jefe, cuadrilla:cuadrillas(nombre, jefe), registro:usuarios!pagos_estiba_pagada_por_fkey(nombre)')
    .or(`and(fecha_pago.gte.${desde},fecha_pago.lte.${hasta}),and(fecha_pago.is.null,pagada_en.gte."${desde}T04:00:00Z",pagada_en.lt."${sumar1(hasta)}T04:00:00Z")`);
  let qa = supabase.from('anticipos_estiba')
    .select('id, numero, semana, cuadrilla_id, fecha, monto_bs, medio, referencia, recibio, recibio_ci, comprobante, nota, supera_tope, creado_en, anulado_en, motivo_anulacion, por_aprobar, aprobado_en, cuadrilla_nombre, cuadrilla_jefe, cuadrilla:cuadrillas(nombre, jefe), registro:usuarios!anticipos_estiba_creado_por_fkey(nombre)')
    .gte('fecha', desde).lte('fecha', hasta);
  if (cuadrilla) { qp = qp.eq('cuadrilla_id', cuadrilla); qa = qa.eq('cuadrilla_id', cuadrilla); }
  const [p, a] = await Promise.all([qp, qa]);
  const error = (p.error ? detalleError(p.error) : null) ?? (a.error ? detalleError(a.error) : null) ?? null;
  return { error, lista: error ? [] : movimientos((p.data ?? []) as unknown as FilaPago[], (a.data ?? []) as unknown as FilaAnticipo[]) };
}

/** Día siguiente de AAAA-MM-DD. */
function sumar1(f: string) {
  return new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
}
