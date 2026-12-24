'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import { mensajeError } from '@/lib/errores';
import { leerCorte } from '@/lib/inventarioCorte';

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

export async function anotarPartida(conteo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const [tipo, id] = (texto(f, 'ubicado') ?? '').split(':');
  if (!id || (tipo !== 'silo' && tipo !== 'lote')) return { ok: false, mensaje: 'Elija qué se contó.', campo: 'ubicado', errorCampo: 'Dato obligatorio.' };
  const crudo = texto(f, 'cantidad'), n = crudo == null ? null : leerKg(crudo);
  if (n == null || !Number.isFinite(n) || n < 0 || (tipo === 'lote' && !Number.isInteger(n))) return { ok: false, mensaje: tipo === 'lote' ? 'Escriba cuántos sacos o big bags contó.' : 'Escriba los kg contados, como 12.500.', campo: 'cantidad', errorCampo: 'Número no válido.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conteo_corte_anotar', { p_conteo: conteo, p_datos: {
    [`${tipo}_id`]: id, [tipo === 'lote' ? 'unidades' : 'kg']: n, metodo: texto(f, 'metodo'), responsable: texto(f, 'responsable'), ubicacion: texto(f, 'ubicacion'), nota: texto(f, 'nota') } });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Conteo anotado.' };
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
