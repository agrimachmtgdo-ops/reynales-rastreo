'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombrePerfiles, normalizarPerfiles } from '@/lib/perfiles';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { correoDeIngreso, mostrarCuenta } from '@/lib/ingresoCarnet';

/** Perfiles marcados en las casillas (uno o más). */
const perfilesMarcados = (f: FormData) => normalizarPerfiles(f.getAll('perfiles'));
const faltaPerfil: Resultado = { ok: false, mensaje: 'Marque al menos un perfil.', campo: 'perfiles', errorCampo: 'Dato obligatorio.' };

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** ADMINISTRADOR: convierte una cuenta creada en Supabase en personal activo con sus perfiles. */
export async function registrarPersonal(_: Resultado | null, f: FormData): Promise<Resultado> {
  const escrito = texto(f, 'correo');
  const nombre = texto(f, 'nombre');
  const perfiles = perfilesMarcados(f);
  if (!escrito) return { ok: false, mensaje: 'Escriba el correo o el carnet de la cuenta.', campo: 'correo', errorCampo: 'Dato obligatorio.' };
  // Personal de planta sin correo: el carnet se convierte en su correo interno.
  const correo = correoDeIngreso(escrito);
  if (!correo) return { ok: false, mensaje: 'Escriba un correo (con @) o un carnet (solo números).', campo: 'correo', errorCampo: 'Correo o carnet no válido.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (perfiles.length === 0) return faltaPerfil;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_personal', { p_correo: correo, p_nombre: nombre, p_perfiles: perfiles });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/usuarios');
  return { ok: true, mensaje: `Listo: ${nombre} ya puede entrar al panel con ${mostrarCuenta(correo) !== correo ? `su ${mostrarCuenta(correo).toLowerCase()}` : 'su correo'} y contraseña, con ${perfiles.length > 1 ? 'los perfiles' : 'el perfil'} ${nombrePerfiles(perfiles)}.` };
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
  if (error) {
    // Un comercial con clientes no se desactiva ni pierde el perfil sin reasignar antes su cartera.
    if (error.message.startsWith('CARTERA_PENDIENTE: ')) {
      return { ok: false, mensaje: error.message.replace('CARTERA_PENDIENTE: ', '') + ' Use «Reasignar cartera» más abajo.' };
    }
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/usuarios');
  return { ok: true, mensaje: `Guardado: ${nombre}, ${nombrePerfiles(perfiles)}${activo ? '' : ' (inactivo)'}.` };
}

/** ADMINISTRADOR: pasa todos los clientes (y sus pedidos abiertos) de un comercial a otro. */
export async function reasignarCartera(de: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const a = texto(f, 'a');
  if (!a) return { ok: false, mensaje: 'Elija el comercial que recibe la cartera.', campo: 'a', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reasignar_cartera', { p_de: de, p_a: a });
  if (error) {
    const falta = error.message.includes('reasignar_cartera') && (error.message.includes('Could not find') || error.message.includes('does not exist'));
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath('/usuarios');
  revalidatePath('/pedidos');
  const n = Number(data ?? 0);
  return { ok: true, mensaje: `Listo: ${n === 1 ? '1 cliente pasó' : `${n} clientes pasaron`} al nuevo comercial, con sus pedidos abiertos. Ahora puede quitarle el perfil o desactivarlo.` };
}

/** ADMINISTRADOR: guarda el enlace de la última APK que abre la página pública /instalar. */
export async function fijarEnlaceApp(_: Resultado | null, f: FormData): Promise<Resultado> {
  const enlace = texto(f, 'enlace') ?? '';
  if (enlace && !/^https:\/\/\S+$/.test(enlace)) {
    return { ok: false, mensaje: 'Revise el enlace.', campo: 'enlace', errorCampo: 'Debe empezar con https:// y no tener espacios.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_enlace_app_chofer', { p_enlace: enlace });
  if (error) {
    if (/fijar_enlace_app_chofer|PGRST202|42883/.test(`${error.code} ${error.message}`)) {
      return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    }
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/usuarios');
  revalidatePath('/instalar');
  return { ok: true, mensaje: enlace ? 'Listo: la página de instalación ya usa el enlace nuevo.' : 'Listo: se quitó el enlace de descarga.' };
}

/** ADMINISTRADOR: guarda el enlace de instalación para iPhone que muestra /instalar en un iPhone. */
export async function fijarEnlaceAppIos(_: Resultado | null, f: FormData): Promise<Resultado> {
  const enlace = texto(f, 'enlace') ?? '';
  if (enlace && !/^https:\/\/\S+$/.test(enlace)) {
    return { ok: false, mensaje: 'Revise el enlace.', campo: 'enlace', errorCampo: 'Debe empezar con https:// y no tener espacios.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_enlace_app_chofer_ios', { p_enlace: enlace });
  if (error) {
    if (/fijar_enlace_app_chofer_ios|PGRST202|42883/.test(`${error.code} ${error.message}`)) {
      return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    }
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/usuarios');
  revalidatePath('/instalar');
  return { ok: true, mensaje: enlace ? 'Listo: los iPhone ya ven el enlace nuevo en la página de instalación.' : 'Listo: se quitó el enlace para iPhone.' };
}
