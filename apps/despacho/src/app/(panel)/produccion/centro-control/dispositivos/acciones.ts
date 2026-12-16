'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CODIGO = /^[A-Z0-9][A-Z0-9-]{1,19}$/;

export type ResultadoAlta = { ok: boolean; mensaje: string; codigo?: string; clave?: string };

/**
 * ADMINISTRADOR: da de alta el ESP32 de una extrusora (o le cambia la clave si ya existe con ese código).
 * La clave se muestra una sola vez; la base guarda solo su hash.
 */
export async function altaDispositivo(_: ResultadoAlta | null, f: FormData): Promise<ResultadoAlta> {
  const equipo = String(f.get('equipo_id') ?? '').trim();
  const codigo = String(f.get('codigo') ?? '').trim().toUpperCase();
  if (!UUID.test(equipo)) return { ok: false, mensaje: 'Elija la extrusora.' };
  if (!CODIGO.test(codigo)) return { ok: false, mensaje: 'El código usa mayúsculas, números y guiones, por ejemplo EXT-001.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('iot_alta_dispositivo', { p_equipo: equipo, p_codigo: codigo });
  if (error) return { ok: false, mensaje: error.code === 'P0001' || error.code === '42501' ? error.message : 'No se pudo dar de alta. Intente de nuevo.' };
  revalidatePath('/produccion/centro-control');
  const r = data as { codigo: string; clave: string };
  return { ok: true, mensaje: 'Listo. Copie la clave al ESP32 ahora: no se vuelve a mostrar.', codigo: r.codigo, clave: r.clave };
}

export type ResultadoActivar = { ok: boolean; mensaje: string } | null;

/** ADMINISTRADOR: activa o desactiva un dispositivo. Desactivado, sus lotes se rechazan. Devuelve el error, si lo hay. */
export async function activarDispositivo(_: ResultadoActivar, f: FormData): Promise<ResultadoActivar> {
  const id = String(f.get('id') ?? '');
  if (!UUID.test(id)) return { ok: false, mensaje: 'Dispositivo no válido: actualice la pantalla.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('iot_activar_dispositivo', { p_id: id, p_activo: f.get('activo') === 'si' });
  if (error) return { ok: false, mensaje: error.code === 'P0001' || error.code === '42501' ? error.message : 'No se pudo cambiar. Intente de nuevo.' };
  revalidatePath('/produccion/centro-control/dispositivos');
  revalidatePath('/produccion/centro-control');
  return { ok: true, mensaje: '' };
}
