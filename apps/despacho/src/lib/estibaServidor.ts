import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { CuadrillaLiquidacion, Liquidacion } from '@/lib/estiba';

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
  if (error) return { error: error.message, liq: null, fila: null };
  const liq = data as Liquidacion;
  const fila = (liq.cuadrillas.find((c) => c.cuadrilla_id === cuadrilla) ?? null) as CuadrillaLiquidacion | null;
  return { error: null, liq, fila };
}
