'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import { mensajeError } from '@/lib/errores';
import { leerCorte } from '@/lib/inventarioCorte';
import { ESTADO_CONTEO } from '@/lib/confiabilidad';

const texto = (f: FormData, c: string) => { const v = f.get(c); return typeof v === 'string' && v.trim() !== '' ? v.trim() : null; };
const falla = (e: { code?: string; message: string }): Resultado => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(e.message) });
const refrescar = () => { revalidatePath('/produccion/confiabilidad'); revalidatePath('/produccion/confiabilidad/conteo'); };

export async function abrirConteo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const corte = leerCorte(texto(f, 'corte'));
  if (!corte) return { ok: false, mensaje: 'Elija la fecha y la hora de corte.', campo: 'corte', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conteo_corte_abrir', { p_corte: corte.toISOString(), p_nota: texto(f, 'nota') });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Conteo abierto.' };
}

type Lectura = { valor: number | null } | { error: Resultado };
const numero = (f: FormData, campo: string, mensaje: string, entero = false): Lectura => {
  const crudo = texto(f, campo);
  if (crudo == null) return { valor: null };
  const n = leerKg(crudo);
  return n == null || !Number.isFinite(n) || n < 0 || (entero && !Number.isInteger(n)) ? { error: { ok: false, mensaje, campo, errorCampo: 'Número no válido.' } } : { valor: n };
};
const NUMEROS: [string, string, boolean][] = [
  ['kg', 'Escriba los kg, como 12.500.', false], ['unidades', 'Escriba cuántos contó.', true], ['sanos', 'Escriba cuántos sacos sanos hay.', true], ['rotos', 'Escriba cuántos sacos rotos hay.', true],
  ['retenidos', 'Revise los sacos retenidos.', true], ['reservados', 'Revise los sacos reservados.', true], ['saco_vacio_kg', 'Escriba cuánto pesa el saco vacío, como 0,12.', false], ['peso_real_kg', 'Escriba el peso neto de todos los sacos.', false],
  ['altura_m', 'Escriba la altura en metros, como 3,20.', false], ['volumen_m3', 'Escriba el volumen en m³.', false], ['densidad_kg_m3', 'Escriba la densidad en kg por m³.', false], ['bruto_kg', 'Escriba el peso bruto.', false], ['tara_kg', 'Escriba la tara.', false],
];

/** Anota una ubicación, un big bag o un reconteo. La base calcula los kg y dice si el resultado es físico o estimado. */
export async function anotarPartida(conteo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const [tipo = '', id] = (texto(f, 'ubicado') ?? '').split(':');
  const hallazgo = tipo === 'hallazgo';
  if (!hallazgo && (!id || !['silo', 'lote', 'partida'].includes(tipo))) return { ok: false, mensaje: 'Elija qué se contó.', campo: 'ubicado', errorCampo: 'Dato obligatorio.' };
  if (hallazgo && !texto(f, 'hallazgo')) return { ok: false, mensaje: 'Escriba el código o qué se halló.', campo: 'hallazgo', errorCampo: 'Dato obligatorio.' };
  const datos: Record<string, unknown> = hallazgo ? { hallazgo: texto(f, 'hallazgo') } : { [`${tipo}_id`]: id };
  for (const [campo, mensaje, entero] of NUMEROS) {
    const r = numero(f, campo, mensaje, entero);
    if ('error' in r) return r.error;
    if (r.valor != null) datos[campo] = r.valor;
  }
  const muestras: number[] = [];
  for (let i = 0; i < 10; i++) {
    const r = numero(f, `muestra_${i}`, `Revise el peso del saco ${i + 1}.`);
    if ('error' in r) return r.error;
    if (r.valor != null) muestras.push(r.valor);
  }
  if (muestras.length > 0) datos.muestras = muestras;
  const estados: Record<string, number> = {};
  for (const e of Object.keys(ESTADO_CONTEO)) {
    const r = numero(f, `estado_${e}`, `Revise los kg de «${ESTADO_CONTEO[e]}».`);
    if ('error' in r) return r.error;
    if (r.valor != null) estados[e] = r.valor;
  }
  if (Object.keys(estados).length > 0) datos.estados = estados;
  for (const c of ['metodo', 'responsable', 'ubicacion', 'nota', 'tabla_calibracion', 'densidad_fuente', 'etiqueta', 'estado_calidad']) datos[c] = texto(f, c);
  if (texto(f, 'reservado')) datos.reservado = true;
  if (tipo === 'partida') { const c = leerCorte(texto(f, 'contado_en')); if (c) datos.contado_en = c.toISOString(); }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(texto(f, 'etiqueta') ? 'conteo_corte_big_bag' : 'conteo_corte_anotar', { p_conteo: conteo, p_datos: datos });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: tipo === 'partida' ? 'Reconteo anotado.' : texto(f, 'etiqueta') ? `Big bag ${texto(f, 'etiqueta')} anotado.` : 'Conteo anotado.' };
}

export async function anularBigBag(conteo: string, id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conteo_corte_big_bag', { p_conteo: conteo, p_datos: { anular_id: id, motivo: texto(f, 'motivo') } });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Big bag anulado.' };
}

export async function terminarConteo(conteo: string, anular: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = anular ? texto(f, 'motivo') : null;
  if (anular && !motivo) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conteo_corte_terminar', { p_conteo: conteo, p_anular: motivo });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: anular ? 'Conteo anulado.' : 'Conteo cerrado: ya se ve la comparación con los libros.' };
}
