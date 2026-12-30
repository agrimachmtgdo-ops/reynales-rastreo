'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';

export type ResultadoCalidad = { ok: boolean; mensaje: string };

/** Llama a una función del módulo. Permisos, vigencia, concurrencia y segregación los decide la base. */
async function llamar(funcion: string, datos: Record<string, unknown>, mensaje: string): Promise<ResultadoCalidad> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(funcion, datos);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/calidad', 'layout');
  revalidatePath('/lotes', 'layout');
  revalidatePath('/planta', 'layout');
  return { ok: true, mensaje };
}

/** Rojo fenol por extrusora o control de selección de soya, con la hora real de la muestra. */
export async function registrarProceso(d: Record<string, unknown>): Promise<ResultadoCalidad> {
  const observado = d.resultado === 'crudo' || d.resultado === 'revisar' || d.evaluacion === 'desviado';
  return llamar('calidad_registrar_proceso', { p_datos: d }, observado
    ? `Hallazgo guardado: quedó abierta su desviación.${d.resultado === 'crudo' && d.lote_id ? ' El lote quedó RETENIDO.' : ''} Anote a quién avisó y qué se hizo.`
    : d.desviacion_id ? 'Contramuestra guardada. La desviación sigue abierta hasta que Calidad la cierre.' : 'Control guardado.');
}

export async function vincularMuestras(lote: string, muestras: string[]): Promise<ResultadoCalidad> {
  return llamar('calidad_vincular_muestras', { p_lote: lote, p_muestras: muestras }, 'Muestras vinculadas al lote.');
}

export async function seguirDesviacion(id: string, d: Record<string, unknown>): Promise<ResultadoCalidad> {
  return llamar('calidad_seguir_desviacion', { p_id: id, p_datos: d }, 'Seguimiento guardado. Falta la nueva muestra y el cierre de Calidad.');
}

export async function cerrarDesviacion(id: string, resolucion: string, motivo: string): Promise<ResultadoCalidad> {
  return llamar('calidad_cerrar_desviacion', { p_id: id, p_resolucion: resolucion, p_motivo: motivo }, 'Desviación cerrada. La prueba observada sigue en el historial.');
}

/** Calidad deja escrito, con una sola nota, qué verificó de los controles que faltaron. El faltante no se borra. */
export async function revisarFaltantes(lote: string, nota: string): Promise<ResultadoCalidad> {
  return llamar('calidad_revisar_faltantes', { p_lote: lote, p_nota: nota.trim() }, 'Controles omitidos revisados. Siguen en el historial del lote.');
}

export async function evaluarRecepcion(id: string, d: Record<string, unknown>): Promise<ResultadoCalidad> {
  const r = await llamar('calidad_evaluar_recepcion', { p_id: id, p_datos: d }, d.decision === 'rechazar' ? 'Rechazado: el camión no descarga.' : d.decision === 'condicion' ? 'Aceptado con condición. Báscula ya lo ve.' : 'Aceptado. Báscula ya lo ve.');
  if (r.ok) revalidatePath('/produccion/recepciones', 'layout');
  return r;
}

export async function evaluarLote(lote: string, d: Record<string, unknown>): Promise<ResultadoCalidad> {
  return llamar('calidad_evaluar_lote', { p_lote: lote, p_datos: d }, d.parcial ? 'Avance guardado. El lote no se puede liberar hasta completarlo.' : 'Evaluación guardada.');
}

/** Libera o retiene. `version` es la producción que la persona tenía a la vista: si cambió, la base no libera. */
export async function dictaminar(lote: string, decision: 'liberar' | 'retener', motivo: string, version: string): Promise<ResultadoCalidad> {
  return llamar('calidad_dictaminar', { p_lote: lote, p_decision: decision, p_motivo: motivo.trim() || null, p_version: version }, decision === 'liberar' ? 'Lote liberado. Se emitió su certificado.' : 'Lote retenido. No se debe cargar hasta liberarlo.');
}

/** Deja escrito quién descargó el certificado. Si la base aún no tiene el módulo, no impide imprimir. */
export async function registrarEmisionCoa(lote: string): Promise<void> {
  const supabase = await crearClienteServidor();
  await supabase.rpc('coa_registrar_consulta', { p_lote: lote, p_accion: 'emision' });
}
