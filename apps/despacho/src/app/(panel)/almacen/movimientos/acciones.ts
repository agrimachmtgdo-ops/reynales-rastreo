'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { NO_HABILITADA, mensajeError } from '@/lib/errores';

const falla = (e: { code?: string; message: string }): Resultado => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? NO_HABILITADA : mensajeError(e) });
const refrescar = () => { for (const r of ['/almacen/movimientos', '/almacen/existencias', '/almacen/inventario', '/lotes', '/lotes/movimientos', '/existencias']) revalidatePath(r); };
const CAMPOS = ['uid', 'documento_tipo', 'documento_id', 'lote_id', 'modalidad', 'metodo', 'completos', 'parciales', 'pesos', 'kg_total', 'comprobante', 'muestra_n', 'muestra_kg', 'destino', 'sector_id', 'silo_id',
  'asignacion_id', 'nota_id', 'posicion', 'ocurrido_en', 'observacion', 'origen_sector_id', 'kg', 'movimiento_id', 'sin_ubicar'] as const;
const FUNCION = { recibir: 'alm_recibir', transferir: 'alm_transferir', origen: 'alm_confirmar_origen' } as const;

/** Registra una operación. El uid evita duplicarla: repetir el envío devuelve la que ya se guardó. */
export async function registrarOperacion(tipo: keyof typeof FUNCION, datos: Record<string, unknown>): Promise<Resultado> {
  if (!(tipo in FUNCION) || typeof datos?.uid !== 'string') return { ok: false, mensaje: 'Actualice la pantalla e inténtelo de nuevo.' };
  const p = Object.fromEntries(CAMPOS.filter((c) => datos[c] !== undefined && datos[c] !== null).map((c) => [c, datos[c]]));
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(FUNCION[tipo], { p_datos: p });
  if (error) return falla(error);
  refrescar();
  const r = data as { estado: string; con_diferencia?: boolean };
  if (r.estado === 'repetida') return { ok: true, mensaje: 'Esta operación ya estaba registrada. No se duplicó.' };
  if (tipo === 'transferir') return { ok: true, mensaje: 'Traslado registrado.' };
  if (tipo === 'origen') return { ok: true, mensaje: 'Origen confirmado.' };
  return { ok: true, mensaje: r.con_diferencia ? 'Recepción registrada con diferencia. Quedó anotada para revisión; el saldo del libro no cambió.' : 'Recepción registrada.' };
}

export async function anularOperacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se anula (al menos 5 letras).' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_anular', { p_id: id, p_motivo: motivo });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Operación anulada. El registro original se conserva.' };
}

export async function guardarSector(id: string | null, activo: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_guardar_sector', { p_id: id, p_nave: String(f.get('nave') ?? ''), p_sector: String(f.get('sector') ?? ''), p_activo: activo });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Sector guardado.' };
}
