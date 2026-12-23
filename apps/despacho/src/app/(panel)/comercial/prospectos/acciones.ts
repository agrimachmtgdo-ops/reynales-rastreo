'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Prospectos (W3a): todas las acciones pasan por funciones prospecto_* de la base, que revisan el acceso. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const numeroDe = (v: string | null): number | null => {
  if (!v) return null;
  const n = Number(v.replace(',', '.'));
  return Number.isFinite(n) ? n : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));
const refrescar = (id?: string | null) => {
  revalidatePath('/comercial/prospectos');
  if (id) revalidatePath(`/comercial/prospectos/${id}`);
};

/** Datos del formulario (nuevo o ficha) en el formato de prospecto_guardar. */
function datosDe(f: FormData): { datos: Record<string, unknown> } | { error: Resultado } {
  const camiones = numeroDe(texto(f, 'camiones_mes'));
  if (texto(f, 'camiones_mes') && (camiones == null || camiones < 0)) {
    return { error: { ok: false, mensaje: 'Camiones al mes: anote un número.', campo: 'camiones_mes', errorCampo: 'Número no válido.' } };
  }
  return {
    datos: {
      empresa: texto(f, 'empresa'), nit: texto(f, 'nit'), pais: texto(f, 'pais'), ciudad: texto(f, 'ciudad'),
      origen: texto(f, 'origen'), producto_id: texto(f, 'producto_id'), camiones_mes: camiones,
      incoterm: texto(f, 'incoterm'), lugar_id: texto(f, 'lugar_id'), temperatura: texto(f, 'temperatura'), nota: texto(f, 'nota'),
      contacto_nombre: texto(f, 'contacto_nombre'), contacto_telefono: texto(f, 'contacto_telefono'),
    },
  };
}

/** «Guardar prospecto» de la página Nuevo prospecto: lleva a su ficha. */
export async function crearProspecto(_: Resultado | null, f: FormData): Promise<Resultado> {
  if (!texto(f, 'empresa')) return { ok: false, mensaje: 'Anote la empresa o el nombre del prospecto.', campo: 'empresa', errorCampo: 'Dato obligatorio.' };
  const d = datosDe(f);
  if ('error' in d) return d.error;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('prospecto_guardar', { p_id: null, p_datos: d.datos });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  redirect(`/comercial/prospectos/${data as string}`);
}

/** «Guardar cambios» en la ficha del prospecto. */
export async function guardarDatos(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  if (!id) return { ok: false, mensaje: 'Falta el prospecto.' };
  const d = datosDe(f);
  if ('error' in d) return d.error;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_guardar', { p_id: id, p_datos: d.datos });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Datos guardados.' };
}

/** Pasa a otra etapa del embudo (nuevo, contactado, calificado, ganado) o reabre un perdido. */
export async function cambiarEtapa(f: FormData): Promise<void> {
  const id = texto(f, 'id');
  const estado = texto(f, 'estado');
  if (!id || !estado) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_estado', { p_id: id, p_estado: estado, p_motivo: null, p_nota: null });
  if (error) throw new Error(mensajeError(error));
  refrescar(id);
}

/** «Marcar perdido» con el motivo fijo y una nota opcional. */
export async function marcarPerdido(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const motivo = texto(f, 'motivo');
  if (!id) return { ok: false, mensaje: 'Falta el prospecto.' };
  if (!motivo) return { ok: false, mensaje: 'Elija por qué se perdió.', campo: 'motivo', errorCampo: 'Elija un motivo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_estado', { p_id: id, p_estado: 'perdido', p_motivo: motivo, p_nota: texto(f, 'nota_perdido') });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Marcado como perdido. Se puede reabrir.' };
}

/** «Tomar»: el prospecto sin responsable pasa a quien lo toma. */
export async function tomarProspecto(f: FormData): Promise<void> {
  const id = texto(f, 'id');
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_tomar', { p_id: id });
  if (error) throw new Error(mensajeError(error));
  refrescar(id);
}

/** Administración y gerencia cambian el responsable. */
export async function asignarProspecto(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  if (!id) return { ok: false, mensaje: 'Falta el prospecto.' };
  const usuario = texto(f, 'usuario');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_asignar', { p_id: id, p_usuario: usuario === 'ninguno' ? null : usuario });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Responsable cambiado.' };
}

/** Agregar (o corregir) un contacto del prospecto. */
export async function guardarContacto(_: Resultado | null, f: FormData): Promise<Resultado> {
  const prospecto = texto(f, 'prospecto');
  if (!prospecto) return { ok: false, mensaje: 'Falta el prospecto.' };
  const nombre = texto(f, 'nombre');
  if (!nombre) return { ok: false, mensaje: 'Anote el nombre del contacto.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const telefono = texto(f, 'telefono');
  if (telefono && telefono.replace(/\D/g, '').length < 6) return { ok: false, mensaje: 'Teléfono no válido: escríbalo con código de país.', campo: 'telefono', errorCampo: 'Teléfono no válido.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_contacto_guardar', {
    p_prospecto: prospecto, p_id: texto(f, 'contacto'), p_nombre: nombre, p_cargo: texto(f, 'cargo'),
    p_telefono: telefono, p_correo: texto(f, 'correo'), p_principal: f.get('principal') === 'si',
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(prospecto);
  return { ok: true, mensaje: 'Contacto guardado.' };
}

export async function quitarContacto(f: FormData): Promise<void> {
  const id = texto(f, 'contacto');
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_contacto_quitar', { p_id: id });
  if (error) throw new Error(mensajeError(error));
  refrescar(texto(f, 'prospecto'));
}

/** «Cotizar»: crea el cliente (o usa el que ya tiene ese NIT) y abre la cotización nueva con los datos del prospecto. */
export async function cotizarProspecto(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  if (!id) return { ok: false, mensaje: 'Falta el prospecto.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_cotizar', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  revalidatePath('/pedidos/cotizaciones');
  redirect(`/pedidos/cotizaciones/nueva?prospecto=${id}`);
}
