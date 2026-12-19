'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerNumeroMeta } from '@/lib/metasProduccion';
import type { ValoresMetas } from '@/lib/resumenProduccion';
import { mensajeError } from '@/lib/errores';

const CLAVES: (keyof ValoresMetas)[] = ['disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo', 'capacidad_bien',
  'capacidad_bajo', 'capacidad_revisar', 'velocidad_meta', 'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo', 'hh_t_meta'];
const FALTA = 'Falta aplicar en Supabase la migración de P4 de Producción (20271229000100_produccion_p4.sql).';
const limpio = (m: string) => mensajeError(m);

/** P4 · Gerencia o el administrador guardan las metas de todas las líneas con un solo motivo. */
export async function guardarMetas(_: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const lineas = f.getAll('linea').map(String).filter((x) => /^[0-9a-f-]{36}$/.test(x));
  const supabase = await crearClienteServidor();
  let cambios = 0;
  for (const id of lineas) {
    const valores: Record<string, number | null> = {};
    for (const k of CLAVES) {
      const campo = `${id}__${k}`;
      const v = leerNumeroMeta(f.get(campo));
      if (v === undefined) return { ok: false, mensaje: 'Revise los números (use coma para decimales).', campo, errorCampo: 'Número no válido.' };
      if (v === null && k !== 'velocidad_meta' && k !== 'hh_t_meta') return { ok: false, mensaje: 'Complete todas las metas.', campo, errorCampo: 'Falta.' };
      valores[k] = v;
    }
    const cap = leerNumeroMeta(f.get(`${id}__capacidad`));
    if (cap === undefined) return { ok: false, mensaje: 'Revise la capacidad (kg/h).', campo: `${id}__capacidad`, errorCampo: 'Número no válido.' };
    const { data, error } = await supabase.rpc('guardar_metas_produccion', { p_linea: id, p_valores: valores, p_capacidad: cap, p_motivo: motivo.slice(0, 300) });
    if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? FALTA : limpio(error.message) };
    if ((data as { cambio?: boolean } | null)?.cambio) cambios += 1;
  }
  revalidatePath('/produccion/metas');
  revalidatePath('/produccion/tablero');
  revalidatePath('/produccion/reportes');
  return { ok: true, mensaje: cambios ? `Metas guardadas (${cambios === 1 ? '1 línea' : `${cambios} líneas`}).` : 'Sin cambios: las metas ya eran esas.' };
}
