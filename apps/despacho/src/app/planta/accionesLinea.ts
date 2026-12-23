'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import type { Metodo } from '@/lib/lineaContinua';

export type ResultadoLinea = ResultadoFormulario & { duplicado?: boolean };
export interface Incorporacion {
  uid: string; producto_id: string; presentacion_id?: string | null; big_bag_id?: string | null; lote_id?: string | null;
  unidades?: string | null; kg?: string | null; metodo?: Metodo | null; hora?: string | null; responsable: string; nota?: string | null; confirmar?: boolean;
}
type Respuesta = { estado?: string; mensaje?: string; kg?: number; ingrediente?: string; acumulado_kg?: number; avisos?: string[]; intentos_restantes?: number };

const error = (e: { code?: string; message: string }): ResultadoLinea => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(e) });
const hora = (h?: string | null) => (h && /^\d{1,2}:\d{2}$/.test(h) ? h.padStart(5, '0') : null);
const n = (v: number) => v.toLocaleString('es-BO', { maximumFractionDigits: 1 });
function refrescar(turnoId: string) {
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/produccion/silos');
}
function datosDe(d: Incorporacion): Record<string, unknown> | ResultadoLinea {
  const kg = d.kg ? leerKg(d.kg) : null;
  if (kg != null && !(Number.isFinite(kg) && kg > 0)) return { ok: false, mensaje: 'Revise los kilogramos: escriba solo números, como 1.250.' };
  const unidades = d.unidades ? Number(d.unidades.replace(',', '.')) : null;
  if (unidades != null && !(Number.isFinite(unidades) && unidades > 0)) return { ok: false, mensaje: 'Revise la cantidad de unidades.' };
  return { ...d, kg: kg == null ? null : String(kg), unidades: unidades == null ? null : String(unidades), hora: hora(d.hora) };
}
const esError = (x: Record<string, unknown> | ResultadoLinea): x is ResultadoLinea => 'ok' in x && x.ok === false;
function leer(r: Respuesta | null): ResultadoLinea {
  if (r?.estado === 'repetido') return { ok: true, mensaje: 'Ya estaba registrado: no se descontó otra vez.' };
  if (r?.estado === 'posible_duplicado') return { ok: false, duplicado: true, mensaje: r.mensaje ?? '¿Es otra incorporación?' };
  if (r?.estado === 'pin_incorrecto') return { ok: false, mensaje: 'El PIN no es correcto.' };
  if (r?.estado && r.estado !== 'ok') return { ok: false, mensaje: r.mensaje ?? 'No se registró. Revise los datos.' };
  return { ok: true, mensaje: [`${n(Number(r?.kg ?? 0))} kg de ${r?.ingrediente ?? 'ingrediente'} registrados. Acumulado: ${n(Number(r?.acumulado_kg ?? 0))} kg.`, ...(r?.avisos ?? [])].join(' ') };
}

/** Descuenta de su lote el ingrediente incorporado. El mismo envío (uid) nunca descuenta dos veces. */
export async function incorporarIngrediente(turnoId: string, d: Incorporacion): Promise<ResultadoLinea> {
  const p = datosDe(d);
  if (esError(p)) return p;
  const supabase = await crearClienteServidor();
  const { data, error: e } = await supabase.rpc('incorporar_ingrediente', { p_turno: turnoId, p_datos: p });
  if (e) return error(e);
  refrescar(turnoId);
  return leer(data as Respuesta | null);
}
/** Corrige una incorporación: anula la anterior (devuelve los kg) y registra la correcta, enlazadas. */
export async function corregirIngrediente(turnoId: string, eventoId: string, d: Incorporacion, motivo: string, jefe: string | null, pin: string | null): Promise<ResultadoLinea> {
  if (motivo.trim().length < 5) return { ok: false, mensaje: 'Escriba el motivo de la corrección.' };
  const p = datosDe(d);
  if (esError(p)) return p;
  const supabase = await crearClienteServidor();
  const { data, error: e } = await supabase.rpc('corregir_incorporacion', { p_evento: eventoId, p_datos: p, p_motivo: motivo.trim(), p_jefe: jefe || null, p_pin: pin || null });
  if (e) return error(e);
  refrescar(turnoId);
  return leer(data as Respuesta | null);
}
export async function marcarSinUso(turnoId: string, productoId: string, _: ResultadoLinea | null, f: FormData): Promise<ResultadoLinea> {
  const motivo = String(f.get('motivo') ?? '').trim();
  const supabase = await crearClienteServidor();
  const { error: e } = await supabase.rpc('ingrediente_sin_uso', { p_turno: turnoId, p_producto: productoId, p_motivo: motivo });
  if (e) return error(e);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Anotado: no se usó en este turno.' };
}
export async function fijarFormula(turnoId: string, _: ResultadoLinea | null, f: FormData): Promise<ResultadoLinea> {
  const version = String(f.get('version') ?? '');
  if (!version) return { ok: false, mensaje: 'Elija la fórmula.', campo: 'version', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error: e } = await supabase.rpc('turno_fijar_formula', { p_turno: turnoId, p_version: version, p_hora: hora(String(f.get('hora') ?? '')), p_motivo: String(f.get('motivo') ?? '').trim() || null });
  if (e) return error(e);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Fórmula registrada.' };
}
export async function fijarSiloSoya(turnoId: string, _: ResultadoLinea | null, f: FormData): Promise<ResultadoLinea> {
  const silo = String(f.get('silo') ?? '');
  if (!silo) return { ok: false, mensaje: 'Elija el silo.', campo: 'silo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error: e } = await supabase.rpc('turno_fijar_silo_soya', { p_turno: turnoId, p_silo: silo, p_hora: hora(String(f.get('hora') ?? '')) });
  if (e) return error(e);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Silo de origen registrado.' };
}
/** Silo donde entra la harina: lo producido antes de la hora escrita queda en el silo anterior. */
export async function fijarSiloDestino(turnoId: string, _: ResultadoLinea | null, f: FormData): Promise<ResultadoLinea> {
  const silo = String(f.get('silo') ?? '');
  if (!silo) return { ok: false, mensaje: 'Elija el silo.', campo: 'silo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error: e } = await supabase.rpc('turno_fijar_silo_destino', { p_turno: turnoId, p_silo: silo, p_hora: hora(String(f.get('hora') ?? '')) });
  if (e) return error(e);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Silo de destino registrado.' };
}
