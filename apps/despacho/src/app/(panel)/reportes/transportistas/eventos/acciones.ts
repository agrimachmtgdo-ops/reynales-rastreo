'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' ? v.trim() : '';
};
const FALTA_MIGRACION = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
const mensaje = (m: string) => (m.includes('Could not find the function') ? FALTA_MIGRACION : mensajeError(m));

function revalidar(f: FormData) {
  revalidatePath('/reportes/transportistas/eventos');
  const t = texto(f, 'transportista');
  if (t) revalidatePath(`/reportes/transportistas/${t}`);
}

/** R3b: logística, gerencia o el administrador confirman, justifican o reabren un evento. */
export async function revisarEvento(_: Resultado | null, f: FormData): Promise<Resultado> {
  const accion = texto(f, 'accion');
  const motivo = texto(f, 'motivo') || null;
  const nota = texto(f, 'nota') || null;
  if (accion === 'justificar') {
    if (!motivo) return { ok: false, mensaje: 'Elija el motivo.', campo: 'motivo', errorCampo: 'Elija una opción.' };
    if (!nota || nota.length < 5) return { ok: false, mensaje: 'Escriba la nota.', campo: 'nota', errorCampo: 'Explique qué pasó (al menos 5 letras).' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('revisar_evento_liquidacion', { p_clave: texto(f, 'clave'), p_accion: accion, p_motivo: motivo, p_nota: nota });
  if (error) return { ok: false, mensaje: mensaje(error.message) };
  revalidar(f);
  return { ok: true, mensaje: accion === 'justificar' ? 'Evento justificado: ya no cuenta.' : accion === 'reabrir' ? 'Evento reabierto: vuelve a «Por revisar».' : 'Evento confirmado.' };
}

/** R3b: el administrador fija el monto (y el umbral) de un evento o del incentivo desde una fecha. */
export async function fijarRegla(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  const modo = texto(f, 'modo');
  const montoTxt = texto(f, 'monto').replace(/\./g, '').replace(',', '.');
  const umbralTxt = texto(f, 'umbral').replace(',', '.');
  const desde = texto(f, 'vigente_desde');
  const monto = montoTxt ? Number(montoTxt) : null;
  const umbral = umbralTxt ? Number(umbralTxt) : null;
  if (modo === 'fijo' && (monto === null || !Number.isFinite(monto) || monto < 0))
    return { ok: false, mensaje: 'Escriba el monto en bolivianos.', campo: 'monto', errorCampo: 'Monto en Bs (0 o más).' };
  if (umbral !== null && (!Number.isFinite(umbral) || umbral < 0))
    return { ok: false, mensaje: 'El umbral no es válido.', campo: 'umbral', errorCampo: 'Número de 0 o más.' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(desde)) return { ok: false, mensaje: 'Indique desde qué fecha rige.', campo: 'vigente_desde', errorCampo: 'Elija la fecha.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_regla_liquidacion', {
    p_tipo: tipo, p_modo: modo, p_monto: modo === 'fijo' ? monto : null, p_umbral: umbral, p_vigente_desde: desde,
  });
  if (error) return { ok: false, mensaje: mensaje(error.message) };
  revalidatePath('/reportes/transportistas/reglas');
  revalidatePath('/reportes/transportistas/eventos');
  return { ok: true, mensaje: 'Regla guardada.' };
}
