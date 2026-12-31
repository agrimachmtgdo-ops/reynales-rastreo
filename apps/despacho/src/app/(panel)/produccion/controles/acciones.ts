'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** ADMINISTRADOR: enciende o apaga un control de la revisión de producción, con motivo (queda en el historial). */
export async function fijarControl(clave: string, activo: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_control_produccion', { p_clave: clave, p_activo: activo, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: activo ? 'Control encendido.' : 'Control apagado.' };
}

/** ADMINISTRADOR (fase 2): cambia el umbral de un control (horas, %, minutos), con motivo. */
export async function fijarValorControl(clave: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  const valor = Number(String(f.get('valor') ?? '').replace(',', '.'));
  if (!Number.isFinite(valor) || valor < 0) return { ok: false, mensaje: 'Escriba un número.', campo: 'valor', errorCampo: 'Número de 0 en adelante.' };
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_valor_control_produccion', { p_clave: clave, p_valor: valor, p_motivo: motivo.slice(0, 300) });
  if (error) {
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: 'Umbral cambiado.' };
}

/** ADMINISTRADOR: autoriza o retira a quien dictamina los lotes de HIS-EXT en nombre de Calidad. */
export async function autorizarCalidad(autoriza: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim(), usuario = String(f.get('usuario') ?? '');
  if (!usuario) return { ok: false, mensaje: 'Elija a la persona.', campo: 'usuario' };
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo: queda con su nombre.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('calidad_autorizar', { p_usuario: usuario, p_autoriza: autoriza, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: autoriza ? 'Persona autorizada para dictaminar.' : 'Autorización retirada. Lo que ya dictaminó sigue valiendo.' };
}

/** ADMINISTRADOR: autoriza o retira a quien, desde la tableta, anota rojo fenol solo en su turno. */
export async function autorizarRojoFenol(autoriza: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim(), usuario = String(f.get('usuario') ?? '');
  if (!usuario) return { ok: false, mensaje: 'Elija a la persona.', campo: 'usuario' };
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo: queda con su nombre.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('calidad_autorizar_rojo_fenol', { p_usuario: usuario, p_autoriza: autoriza, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: autoriza ? 'Permiso de rojo fenol dado: rige solo en su turno.' : 'Permiso retirado. Las pruebas que anotó siguen valiendo.' };
}

/** ADMINISTRADOR: designa al titular o al suplente de Calidad. Un cargo ocupado no se reemplaza solo. */
export async function asignarCargo(cargo: 'titular' | 'suplente', _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim(), usuario = String(f.get('usuario') ?? '');
  if (!usuario) return { ok: false, mensaje: 'Elija a la persona.', campo: 'usuario' };
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo: queda con su nombre.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('calidad_cargo_asignar', { p_usuario: usuario, p_cargo: cargo, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/produccion/controles');
  revalidatePath('/existencias');
  return { ok: true, mensaje: `${cargo === 'titular' ? 'Titular' : 'Suplente'} de Calidad designado.` };
}
