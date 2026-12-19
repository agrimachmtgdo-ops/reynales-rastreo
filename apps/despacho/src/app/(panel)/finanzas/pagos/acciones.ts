'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';

/**
 * Finanzas · F4 · acciones de la propuesta de pagos semanal. Las reglas (quién firma, cambio de cuenta, bancarización)
 * viven en la base: 20280228000100_fin_f4_pagos.sql. Aquí solo se arman los datos y se vuelve con el resultado.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de pagos (20280228000100_fin_f4_pagos.sql).';
  }
  return mensajeError(error);
}

function volver(ruta: string, r: { ok: boolean; texto: string }): never {
  revalidatePath('/finanzas/pagos');
  revalidatePath('/finanzas');
  revalidatePath(ruta);
  redirect(`${ruta}?${r.ok ? 'ok' : 'error'}=${encodeURIComponent(r.texto)}`);
}

export async function crearPropuesta(f: FormData) {
  const cuotas = f.getAll('cuota').map((v) => uuid(String(v))).filter((v): v is string => !!v);
  if (!cuotas.length) volver('/finanzas/pagos', { ok: false, texto: 'Marque al menos una cuota.' });
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_propuesta_crear', {
    p_datos: { fecha_pago: texto(f, 'fecha_pago'), nota: texto(f, 'nota'), lineas: cuotas.map((c) => ({ cuota_id: c })) },
  });
  if (error) volver('/finanzas/pagos', { ok: false, texto: mensaje(error) });
  volver(`/finanzas/pagos/${data as string}`, { ok: true, texto: 'Propuesta armada. Ahora la firma otra persona.' });
}

export async function firmarPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_propuesta_firmar', { p_id: id });
  if (error) volver(`/finanzas/pagos/${id}`, { ok: false, texto: mensaje(error) });
  volver(`/finanzas/pagos/${id}`, {
    ok: true, texto: data === 'firmada' ? 'Propuesta firmada: ya se puede pagar.' : 'Firma registrada: falta la firma del propietario.',
  });
}

export async function anularPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fin_propuesta_anular', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' });
  if (error) volver(`/finanzas/pagos/${id}`, { ok: false, texto: mensaje(error) });
  volver(`/finanzas/pagos/${id}`, { ok: true, texto: 'Propuesta anulada: las cuotas sin pagar quedan libres.' });
}

export async function pagarPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_propuesta_pagar', {
    p_id: id,
    p_datos: {
      clave: texto(f, 'clave'), cuenta_id: uuid(texto(f, 'cuenta_id')), medio: texto(f, 'medio'), fecha: texto(f, 'fecha'),
      referencia: texto(f, 'referencia'), nota: texto(f, 'nota'),
    },
  });
  if (error) volver(`/finanzas/pagos/${id}`, { ok: false, texto: mensaje(error) });
  const pagos = (data ?? []) as { numero: string }[];
  revalidatePath('/tesoreria/pagar');
  revalidatePath('/tesoreria/revisar');
  volver(`/finanzas/pagos/${id}`, {
    ok: true,
    texto: `${pagos.length === 1 ? 'Se registró el pago' : `Se registraron ${pagos.length} pagos`} (${pagos.map((p) => p.numero).join(', ')}). `
      + 'Quedan «Por revisar» en el libro: otra persona los confirma al verlos en el banco.',
  });
}

/** Cuenta bancaria de un tercero (desde su ficha). Cambiarla anula las firmas de sus propuestas abiertas. */
export async function guardarCuentaTercero(f: FormData) {
  const id = uuid(texto(f, 'tercero_id'));
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fin_tercero_cuenta_guardar', {
    p_tercero: id,
    p_datos: { banco: texto(f, 'banco'), numero: texto(f, 'numero'), titular: texto(f, 'titular'), moneda: texto(f, 'moneda') },
  });
  revalidatePath(`/finanzas/terceros/${id}`);
  if (error) volver(`/finanzas/terceros/${id}`, { ok: false, texto: mensaje(error) });
  volver(`/finanzas/terceros/${id}`, { ok: true, texto: 'Cuenta bancaria guardada. Si cambió, las propuestas abiertas de este tercero deben volver a firmarse.' });
}
