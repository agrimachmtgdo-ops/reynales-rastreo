'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombrePerfiles, normalizarPerfiles } from '@/lib/perfiles';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Perfiles marcados en las casillas (uno o más). */
const perfilesMarcados = (f: FormData) => normalizarPerfiles(f.getAll('perfiles'));
const faltaPerfil: Resultado = { ok: false, mensaje: 'Marque al menos un perfil.', campo: 'perfiles', errorCampo: 'Dato obligatorio.' };

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** ADMINISTRADOR: convierte una cuenta creada en Supabase en personal activo con sus perfiles. */
export async function registrarPersonal(_: Resultado | null, f: FormData): Promise<Resultado> {
  const correo = texto(f, 'correo');
  const nombre = texto(f, 'nombre');
  const perfiles = perfilesMarcados(f);
  if (!correo) return { ok: false, mensaje: 'Escriba el correo de la cuenta.', campo: 'correo', errorCampo: 'Dato obligatorio.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (perfiles.length === 0) return faltaPerfil;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_personal', { p_correo: correo, p_nombre: nombre, p_perfiles: perfiles });
  if (error) return { ok: false, mensaje: error.message };
  revalidatePath('/usuarios');
  return { ok: true, mensaje: `Listo: ${nombre} ya puede entrar al panel con su correo y contraseña, con ${perfiles.length > 1 ? 'los perfiles' : 'el perfil'} ${nombrePerfiles(perfiles)}.` };
}

/** ADMINISTRADOR: cambia nombre, perfiles y estado de una persona. */
export async function guardarPersonal(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  const perfiles = perfilesMarcados(f);
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (perfiles.length === 0) return faltaPerfil;
  const activo = f.get('activo') === 'on';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_personal', { p_usuario: id, p_nombre: nombre, p_perfiles: perfiles, p_activo: activo });
  if (error) return { ok: false, mensaje: error.message };
  revalidatePath('/usuarios');
  return { ok: true, mensaje: `Guardado: ${nombre}, ${nombrePerfiles(perfiles)}${activo ? '' : ' (inactivo)'}.` };
}
