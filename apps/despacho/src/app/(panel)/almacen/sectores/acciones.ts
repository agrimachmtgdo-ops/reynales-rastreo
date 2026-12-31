'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerCriterio } from '@/lib/inventarioV22';
import { NO_HABILITADA, mensajeError } from '@/lib/errores';

const falla = (e: { code?: string; message: string }): Resultado => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? NO_HABILITADA : mensajeError(e) });
const refrescar = () => { for (const r of ['/almacen/movimientos', '/almacen/sectores', '/almacen/existencias', '/almacen/inventario', '/lotes', '/lotes/movimientos', '/existencias']) revalidatePath(r); };
export async function guardarSector(id: string | null, activo: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_guardar_sector', { p_id: id, p_nave: String(f.get('nave') ?? ''), p_sector: String(f.get('sector') ?? ''), p_activo: activo });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Sector guardado.' };
}
export async function autorizarCriterio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const pct = leerCriterio(f.get('pct')), kilos = leerCriterio(f.get('kg'));
  if (pct === undefined || kilos === undefined) return { ok: false, mensaje: 'Revise los números. Ejemplo: 0,5 o 25.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_criterio_autorizar', { p_datos: { uid: crypto.randomUUID(), producto_id: String(f.get('producto_id') ?? ''), metodo: String(f.get('metodo') ?? ''), pct, kg: kilos, referencia: String(f.get('referencia') ?? '') } });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Criterio autorizado. Rige para las jornadas que se abran desde ahora.' };
}
export async function retirarCriterio(id: string, _: Resultado | null, _f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_criterio_retirar', { p_id: id });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Criterio retirado.' };
}
