'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';

const t = (f: FormData, k: string) => { const v = f.get(k); return typeof v === 'string' && v.trim() !== '' ? v.trim() : null; };
const num = (v: string | null) => { if (v == null) return null; const n = Number(v.replace(',', '.')); return Number.isFinite(n) ? n : NaN; };
async function llamar(fn: string, p: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(fn, p);
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  revalidatePath('/produccion/mezcla', 'layout');
  return { ok: true, mensaje: ok };
}
/** Fórmula nueva, versión nueva o borrador: solo los ingredientes con porcentaje. */
export async function guardarFormula(modo: { id?: string; formulacion?: string; linea?: string }, _: Resultado | null, f: FormData): Promise<Resultado> {
  const ingredientes: { producto_id: string; pct: number }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('pct_') || typeof v !== 'string' || !v.trim()) continue;
    const n = num(v.trim());
    if (n == null || Number.isNaN(n) || n < 0 || n > 100) return { ok: false, mensaje: 'Revise el porcentaje: un número entre 0 y 100.', campo: k, errorCampo: 'Número no válido.' };
    if (n > 0) ingredientes.push({ producto_id: k.slice(4), pct: n });
  }
  const objetivos: Record<string, string> = {};
  for (const linea of (t(f, 'objetivos') ?? '').split('\n')) { const i = linea.indexOf(':'); if (i > 0 && linea.slice(i + 1).trim()) objetivos[linea.slice(0, i).trim()] = linea.slice(i + 1).trim(); }
  const cantidad = t(f, 'cantidad') ? leerKg(t(f, 'cantidad')!) : null;
  if (cantidad != null && !(cantidad > 0)) return { ok: false, mensaje: 'Revise la cantidad objetivo.', campo: 'cantidad', errorCampo: 'Número no válido.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('formulacion_guardar', { p_id: modo.id ?? null, p_datos: {
    formulacion_id: modo.formulacion ?? null, linea_id: modo.linea ?? null, codigo: t(f, 'codigo'), nombre: t(f, 'nombre'), cantidad_objetivo_kg: cantidad,
    tolerancia_pts: num(t(f, 'tolerancia')), nota: t(f, 'nota'), objetivos, ingredientes } });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  revalidatePath('/produccion/mezcla', 'layout');
  redirect(`/produccion/mezcla/${data as string}`);
}
export async function decidirFormula(version: string, decision: 'aprobar' | 'rechazar' | 'retirar', _: Resultado | null, f: FormData) {
  return llamar('formulacion_decidir', { p_version: version, p_decision: decision, p_vigente: t(f, 'vigente'), p_motivo: t(f, 'motivo') }, decision === 'aprobar' ? 'Fórmula aprobada.' : decision === 'retirar' ? 'Fórmula retirada.' : 'Fórmula rechazada.');
}
export async function proponerRendimiento(linea: string, _: Resultado | null, f: FormData) {
  return llamar('rendimiento_mezcla_proponer', { p_linea: linea, p_datos: { rendimiento_pct: num(t(f, 'rendimiento')), humedad_mezcla_pct: num(t(f, 'humedad_mezcla')), humedad_producto_pct: num(t(f, 'humedad_producto')), respaldo: t(f, 'respaldo') } }, 'Rendimiento propuesto: falta la aprobación de Gerencia.');
}
export async function decidirRendimiento(id: string, _: Resultado | null, f: FormData) {
  return llamar('rendimiento_mezcla_decidir', { p_id: id, p_aprobar: f.get('decision') === 'aprobar', p_motivo: t(f, 'motivo') }, 'Decisión registrada.');
}
export async function activarLinea(linea: string, activar: boolean, _: Resultado | null, f: FormData) {
  return llamar('linea_ingredientes_activar', { p_linea: linea, p_activar: activar, p_silos: activar ? f.getAll('silo').filter((x) => typeof x === 'string') : null, p_motivo: t(f, 'motivo') }, activar ? 'Activado: rige desde el próximo turno.' : 'Apagado.');
}
export async function guardarPresentacion(producto: string, _: Resultado | null, f: FormData) {
  const rapidas = (t(f, 'rapidas') ?? '1').split(/[\s,;]+/).map(Number).filter((n) => Number.isInteger(n) && n > 0).slice(0, 6);
  return llamar('presentacion_guardar', { p_id: null, p_datos: { producto_id: producto, tipo: t(f, 'tipo'), nombre: t(f, 'nombre'), kg_unidad: num(t(f, 'kg_unidad')), rapidas: rapidas.length ? rapidas : [1], verificado_en: t(f, 'verificado_en') } }, 'Presentación guardada.');
}
export async function apagarPresentacion(id: string, datos: { nombre: string; kg_unidad: number; rapidas: number[]; verificado_en: string | null; tipo: string }, _: Resultado | null, _f: FormData) {
  return llamar('presentacion_guardar', { p_id: id, p_datos: { ...datos, activo: false } }, 'Presentación desactivada.');
}
export async function registrarComposicion(producto: string, _: Resultado | null, f: FormData) {
  return llamar('composicion_registrar', { p_datos: { producto_id: producto, parametro: t(f, 'parametro'), valor: num(t(f, 'valor')), unidad: t(f, 'unidad') ?? '%', base: t(f, 'base'), fuente: t(f, 'fuente'), documento: t(f, 'documento'), fecha: t(f, 'fecha'), lote_id: t(f, 'lote') } }, 'Análisis registrado.');
}
export async function guardarAlergenos(producto: string, _: Resultado | null, f: FormData) {
  return llamar('alergenos_guardar', { p_producto: producto, p_alergenos: f.getAll('alergeno').filter((x) => typeof x === 'string') }, 'Alérgenos guardados.');
}
export async function guardarValoracion(producto: string, _: Resultado | null, f: FormData) {
  return llamar('valoracion_guardar', { p_datos: { producto_id: producto, bs_kg: num(t(f, 'bs_kg')), metodo: t(f, 'metodo'), vigente_desde: t(f, 'vigente') } }, 'Valor propuesto.');
}
export async function decidirValoracion(id: string, _: Resultado | null, f: FormData) {
  return llamar('valoracion_decidir', { p_id: id, p_validar: f.get('decision') === 'validar' }, 'Decisión registrada.');
}
export async function registrarBolsa(lote: string, _: Resultado | null, f: FormData) {
  const kg = t(f, 'kg') ? leerKg(t(f, 'kg')!) : null;
  if (kg == null || !(kg > 0)) return { ok: false, mensaje: 'Escriba el peso neto del big bag.', campo: 'kg', errorCampo: 'Dato obligatorio.' };
  return llamar('big_bag_registrar', { p_datos: { lote_id: lote, contenido: t(f, 'contenido'), kg_neto: String(kg), generado_en: t(f, 'fecha'), ubicacion: t(f, 'ubicacion') } }, 'Big bag identificado.');
}
export async function evaluarBolsa(id: string, _: Resultado | null, f: FormData) {
  return llamar('big_bag_evaluar', { p_id: id, p_apto: f.get('decision') === 'apto', p_nota: t(f, 'nota') }, 'Evaluación registrada.');
}
export async function anularBolsa(id: string, _: Resultado | null, f: FormData) {
  return llamar('big_bag_anular', { p_id: id, p_motivo: t(f, 'motivo') }, 'Identificación anulada: la existencia no cambia.');
}
/** Descontar la soya de los silos que confirma el operador, en vez del silo fijo. */
export async function activarOrigenSoya(linea: string, activar: boolean, _: Resultado | null, f: FormData) {
  return llamar('linea_origen_soya_fijar', { p_linea: linea, p_activar: activar, p_silos: activar ? f.getAll('silo').filter((x) => typeof x === 'string') : null, p_motivo: t(f, 'motivo') }, activar ? 'Activado: rige desde el próximo turno.' : 'Apagado: rige desde el próximo turno.');
}
