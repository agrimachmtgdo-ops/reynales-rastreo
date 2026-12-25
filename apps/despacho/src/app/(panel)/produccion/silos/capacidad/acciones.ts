'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { leerMedida } from '@/lib/capacidadSilos';

const texto = (f: FormData, k: string) => { const v = f.get(k); return typeof v === 'string' && v.trim() !== '' ? v.trim() : null; };
const FALTA = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
const fallo = (e: { code?: string; message: string }): Resultado => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? FALTA : mensajeError(e) });
const MEDIDAS: [string, string][] = [['ancho_m', 'el ancho o diámetro'], ['largo_m', 'el largo'], ['alto_cuerpo_m', 'el alto del cuerpo'], ['alto_tolva_m', 'el alto de la tolva'], ['altura_util_m', 'la altura útil'], ['densidad_kg_m3', 'la densidad'],
  ['humedad_pct', 'la humedad'], ['altura_referencia_m', 'la altura de referencia'], ['peso_referencia_kg', 'el peso de referencia']];

/** PRODUCCIÓN O ADMINISTRADOR: registra un ensayo. No cambia la capacidad configurada del silo. */
export async function registrarEnsayo(uid: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const datos: Record<string, unknown> = { uid, silo_id: texto(f, 'silo_id'), forma: texto(f, 'forma'), responsable: texto(f, 'responsable'), evidencia: texto(f, 'evidencia'), nota: texto(f, 'nota') };
  if (!datos.silo_id) return { ok: false, mensaje: 'Elija el silo.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  const en = texto(f, 'ensayado_en');
  if (!en || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(en)) return { ok: false, mensaje: 'Escriba la fecha y hora del ensayo.', campo: 'ensayado_en', errorCampo: 'Dato obligatorio.' };
  datos.ensayado_en = `${en}:00-04:00`;
  for (const [k, nombre] of MEDIDAS) {
    const n = leerMedida(texto(f, k));
    if (Number.isNaN(n)) return { ok: false, mensaje: `Revise ${nombre}: escriba un número, por ejemplo 3,25.`, campo: k, errorCampo: 'Número no válido.' };
    datos[k] = n;
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_ensayo_silo', { p_datos: datos });
  if (error) return fallo(error);
  revalidatePath('/produccion/silos/capacidad');
  const r = data as { estado: string; capacidad_kg?: number };
  return { ok: true, mensaje: r.estado === 'repetido' ? 'Este ensayo ya estaba registrado.' : `Ensayo registrado: con esa densidad cabrían ${Number(r.capacidad_kg).toLocaleString('es-BO')} kg. La capacidad configurada no cambió.` };
}

export async function anularEnsayo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se anula (al menos 5 letras).', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_ensayo_silo', { p_id: id, p_motivo: motivo });
  if (error) return fallo(error);
  revalidatePath('/produccion/silos/capacidad');
  return { ok: true, mensaje: 'Ensayo anulado.' };
}
