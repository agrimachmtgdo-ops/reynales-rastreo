'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerNumero } from '@/lib/mantenimiento';
import { mensajePin, type RespuestaPin } from '@/lib/turnos';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const FALTA_MIGRACION = 'Falta aplicar en Supabase la migración de mantenimiento (20270502000100_mantenimiento_t3b.sql).';
const falla = (error: { code?: string; message: string }): Resultado =>
  ({ ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_MIGRACION : mensajeError(error) });

/** PRODUCCIÓN O ADMINISTRADOR: crea o cambia una tarea de mantenimiento. */
export async function guardarTarea(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const equipo = texto(f, 'equipo_id');
  if (!equipo) return { ok: false, mensaje: 'Elija el equipo.', campo: 'equipo_id', errorCampo: 'Dato obligatorio.' };
  const nombre = texto(f, 'nombre');
  if (!nombre || nombre.length < 3) return { ok: false, mensaje: 'Escriba la tarea, ej. Cambio de dados.', campo: 'nombre', errorCampo: 'De 3 a 80 letras.' };
  const horas = leerNumero(texto(f, 'cada_horas'));
  const dias = leerNumero(texto(f, 'cada_dias'));
  if (horas != null && !Number.isFinite(horas)) return { ok: false, mensaje: 'Las horas deben ser un número.', campo: 'cada_horas', errorCampo: 'Número no válido.' };
  if (dias != null && (!Number.isFinite(dias) || !Number.isInteger(dias))) return { ok: false, mensaje: 'Los días deben ser un número entero.', campo: 'cada_dias', errorCampo: 'Número entero.' };
  if (horas == null && dias == null) return { ok: false, mensaje: 'Escriba cada cuántas horas de marcha o cada cuántos días (o ambos).', campo: 'cada_horas', errorCampo: 'Horas o días.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_tarea_mantenimiento', {
    p_id: id, p_datos: { equipo_id: equipo, nombre, cada_horas: horas, cada_dias: dias, activo: f.get('activo') !== 'no' },
  });
  if (error) return falla(error);
  revalidatePath('/produccion/mantenimiento');
  return { ok: true, mensaje: id ? 'Tarea guardada.' : 'Tarea creada: el contador empieza hoy.' };
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: registra un mantenimiento hecho, con la firma del jefe de turno. */
export async function registrarMantenimiento(tareaId: string, uid: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  if (!/^[0-9a-f-]{36}$/i.test(uid)) return { ok: false, mensaje: 'Falta el identificador del registro. Recargue la pantalla.' };
  const parada = texto(f, 'parada_id');
  const nota = texto(f, 'nota');
  if (!parada || parada === 'fuera') {
    if (!nota) return { ok: false, mensaje: 'Sin parada planificada, escriba en la nota cuándo y cómo se hizo.', campo: 'nota', errorCampo: 'Ej. domingo sin turno, 2 h.' };
  }
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_mantenimiento', {
    p_tarea: tareaId, p_datos: { uid, parada_id: parada && parada !== 'fuera' ? parada : null, jefe_id: jefe, pin, nota },
  });
  if (error) return falla(error);
  const r = data as RespuestaPin;
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  revalidatePath('/produccion/mantenimiento');
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Mantenimiento registrado: el contador volvió a cero y quedó en el historial del equipo.' };
}
