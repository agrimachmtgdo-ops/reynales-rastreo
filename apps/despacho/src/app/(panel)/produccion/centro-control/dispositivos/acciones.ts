'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CODIGO = /^[A-Z0-9][A-Z0-9-]{1,19}$/;

export type ResultadoAlta = { ok: boolean; mensaje: string; codigo?: string; clave?: string; aviso?: string };

const FECHA = /^\d{4}-\d{2}-\d{2}$/;

/** Datos del motor que se cargan con el ESP32: horómetro de placa (horas) y fechas del último engrase y cambio de aceite. */
function leerDatosMotor(f: FormData): { horometro_h: string; ultimo_engrase: string; ultimo_aceite: string } | string {
  const horometro_h = String(f.get('horometro_h') ?? '').trim().replace(/\s/g, '');
  const ultimo_engrase = String(f.get('ultimo_engrase') ?? '').trim();
  const ultimo_aceite = String(f.get('ultimo_aceite') ?? '').trim();
  if (!/^\d{1,6}([.,]\d)?$/.test(horometro_h)) return 'Escriba las horas del horómetro de placa del motor, por ejemplo 12345,5.';
  if ((ultimo_engrase && !FECHA.test(ultimo_engrase)) || (ultimo_aceite && !FECHA.test(ultimo_aceite))) return 'Revise las fechas del último servicio.';
  return { horometro_h, ultimo_engrase, ultimo_aceite };
}

/**
 * ADMINISTRADOR: da de alta el ESP32 de una extrusora (o le cambia la clave si ya existe con ese código) y carga los
 * datos del motor. La clave se muestra una sola vez; la base guarda solo su hash.
 */
export async function altaDispositivo(_: ResultadoAlta | null, f: FormData): Promise<ResultadoAlta> {
  const equipo = String(f.get('equipo_id') ?? '').trim();
  const codigo = String(f.get('codigo') ?? '').trim().toUpperCase();
  if (!UUID.test(equipo)) return { ok: false, mensaje: 'Elija la extrusora.' };
  if (!CODIGO.test(codigo)) return { ok: false, mensaje: 'El código usa mayúsculas, números y guiones, por ejemplo EXT-001.' };
  const datos = leerDatosMotor(f);
  if (typeof datos === 'string') return { ok: false, mensaje: datos };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('iot_alta_dispositivo', { p_equipo: equipo, p_codigo: codigo });
  if (error) return { ok: false, mensaje: mensajeError(error, 'No se pudo dar de alta. Intente de nuevo.') };
  const r = data as { id: string; codigo: string; clave: string };
  const motor = await supabase.rpc('iot_datos_motor', { p_device: r.id, p_datos: datos });
  revalidatePath('/produccion/centro-control', 'layout');
  revalidatePath('/produccion/mantenimiento');
  return {
    ok: true, mensaje: 'Listo. Copie la clave al ESP32 ahora: no se vuelve a mostrar.', codigo: r.codigo, clave: r.clave,
    aviso: motor.error
      ? `El ESP32 quedó dado de alta, pero los datos del motor no se guardaron: ${mensajeError(motor.error, 'intente de nuevo')}. Cárguelos en la fila del dispositivo.`
      : undefined,
  };
}

export type ResultadoDatosMotor = { ok: boolean; mensaje: string } | null;

/** ADMINISTRADOR: corrige los datos del motor de un dispositivo ya dado de alta. */
export async function guardarDatosMotor(_: ResultadoDatosMotor, f: FormData): Promise<ResultadoDatosMotor> {
  const id = String(f.get('id') ?? '');
  if (!UUID.test(id)) return { ok: false, mensaje: 'Dispositivo no válido: actualice la pantalla.' };
  const datos = leerDatosMotor(f);
  if (typeof datos === 'string') return { ok: false, mensaje: datos };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('iot_datos_motor', { p_device: id, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeError(error, 'No se pudo guardar. Intente de nuevo.') };
  revalidatePath('/produccion/centro-control', 'layout');
  revalidatePath('/produccion/mantenimiento');
  return { ok: true, mensaje: 'Datos del motor guardados.' };
}

export type ResultadoActivar = { ok: boolean; mensaje: string } | null;

/** ADMINISTRADOR: activa o desactiva un dispositivo. Desactivado, sus lotes se rechazan. Devuelve el error, si lo hay. */
export async function activarDispositivo(_: ResultadoActivar, f: FormData): Promise<ResultadoActivar> {
  const id = String(f.get('id') ?? '');
  if (!UUID.test(id)) return { ok: false, mensaje: 'Dispositivo no válido: actualice la pantalla.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('iot_activar_dispositivo', { p_id: id, p_activo: f.get('activo') === 'si' });
  if (error) return { ok: false, mensaje: mensajeError(error, 'No se pudo cambiar. Intente de nuevo.') };
  revalidatePath('/produccion/centro-control/dispositivos');
  revalidatePath('/produccion/centro-control');
  return { ok: true, mensaje: '' };
}

export type ResultadoEstado = { ok: boolean; mensaje: string } | null;

/** GERENCIA O ADMINISTRADOR: estado de servicio. La base decide quién puede y exige la validación para operar. */
export async function cambiarEstadoDispositivo(_: ResultadoEstado, f: FormData): Promise<ResultadoEstado> {
  const id = String(f.get('id') ?? '');
  const estado = String(f.get('estado') ?? '');
  if (!UUID.test(id)) return { ok: false, mensaje: 'Dispositivo no válido: actualice la pantalla.' };
  if (!estado) return { ok: false, mensaje: 'Elija el estado nuevo.' };
  const datos = Object.fromEntries(['motivo', 'instalado_en', 'activado_en', 'lectura_inicial', 'validado_por'].map((k) => [k, String(f.get(k) ?? '').trim()]));
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('iot_cambiar_estado', { p_device: id, p_estado: estado, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeError(error, 'No se pudo cambiar el estado. Intente de nuevo.') };
  revalidatePath('/produccion/centro-control', 'layout');
  return { ok: true, mensaje: 'Estado guardado.' };
}
