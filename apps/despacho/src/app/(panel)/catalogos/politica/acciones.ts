'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' ? v.trim() : '';
};

/** Errores de la base en palabras simples (los mensajes propios ya vienen en español). */
function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883') {
    return 'Falta aplicar en Supabase la migración de la política v2 (20270104000100_politica_v2.sql).';
  }
  return mensajeError(error);
}

/** Guarda (o crea) una versión en borrador. El resumen va una frase por línea. */
export async function guardarBorrador(_previo: Resultado | null, datos: FormData): Promise<Resultado> {
  const version = texto(datos, 'version');
  const cuerpo = texto(datos, 'texto');
  const resumen = texto(datos, 'resumen').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  if (!version) return { ok: false, mensaje: 'Escriba la versión.', campo: 'version', errorCampo: 'Dato obligatorio' };
  if (resumen.length === 0) return { ok: false, mensaje: 'Escriba el resumen.', campo: 'resumen', errorCampo: 'Dato obligatorio' };
  if (resumen.length > 5) return { ok: false, mensaje: 'El resumen admite hasta 5 frases (una por línea).', campo: 'resumen', errorCampo: 'Hasta 5 líneas' };

  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_politica_borrador', { p_version: version, p_texto: cuerpo, p_resumen: resumen });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/politica');
  return { ok: true, mensaje: `Borrador ${version} guardado. Aún no lo ven los choferes.` };
}

/** Publica un borrador: pasa a vigente y cada chofer lo acepta en su siguiente viaje. */
export async function publicarPolitica(_previo: Resultado | null, datos: FormData): Promise<Resultado> {
  const version = texto(datos, 'version');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('publicar_politica', { p_version: version });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/politica');
  return { ok: true, mensaje: `Versión ${version} publicada. Cada chofer la aceptará en la app antes de su siguiente viaje.` };
}
