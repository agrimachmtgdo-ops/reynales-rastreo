'use server';
import { revalidatePath } from 'next/cache';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const RUTA = '/catalogos/rutas';
const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** Mensaje claro cuando la función de Supabase falla. */
async function mensajeFuncion(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const respuesta = error.context as Response;
    if (respuesta.status === 404) return 'La función «calcular-ruta» todavía no está instalada en Supabase.';
    try {
      const cuerpo = await respuesta.json();
      if (typeof cuerpo?.error === 'string') return cuerpo.error;
    } catch { /* sin cuerpo JSON */ }
    return `La función de rutas respondió con un error (${respuesta.status}).`;
  }
  if (error instanceof FunctionsRelayError || error instanceof FunctionsFetchError) {
    return 'No se pudo conectar con la función de rutas. Intente de nuevo en unos minutos.';
  }
  return 'No se pudo calcular la ruta.';
}

/** Calcula con Google Routes u OpenRouteService (desde la función de Supabase) y guarda la ruta como borrador. */
export async function calcularRuta(_: Resultado | null, f: FormData): Promise<Resultado & { ids?: string[] }> {
  const nombre = texto(f, 'nombre');
  const origen = texto(f, 'origen_id');
  const destino = texto(f, 'destino_id');
  const pasos = f.getAll('punto_paso').filter((p): p is string => typeof p === 'string' && p !== '');
  if (!origen) return { ok: false, mensaje: 'Elija el origen.', campo: 'origen_id', errorCampo: 'Dato obligatorio.' };
  if (!destino) return { ok: false, mensaje: 'Elija el destino.', campo: 'destino_id', errorCampo: 'Dato obligatorio.' };
  if (origen === destino) return { ok: false, mensaje: 'El origen y el destino deben ser distintos.', campo: 'destino_id', errorCampo: 'Elija otro destino.' };
  if (pasos.includes(origen) || pasos.includes(destino)) return { ok: false, mensaje: 'Un punto de paso no puede ser el origen ni el destino.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba un nombre para la ruta.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ rutas?: { id: string }[]; error?: string; sin_alternativas?: boolean; via_general?: boolean }>('calcular-ruta', {
    body: { nombre, origen_id: origen, destino_id: destino, puntos_paso: pasos, alternativas: f.get('alternativas') === 'si' },
  });
  if (error) return { ok: false, mensaje: await mensajeFuncion(error) };
  if (!data?.rutas?.length) return { ok: false, mensaje: data?.error ?? 'No se recibió ninguna ruta.' };
  revalidatePath(RUTA);
  const n = data.rutas.length;
  if (data.via_general) {
    return {
      ok: true,
      mensaje: 'Se guardaron dos borradores: la ruta para camión y una «vía general» bastante más corta. '
        + 'El mapa marca algún tramo de la vía corta como no apto para camiones; si sus camiones sí lo usan, apruebe la «vía general».',
      ids: data.rutas.map((r) => r.id),
    };
  }
  return {
    ok: true,
    mensaje: n === 1
      ? `Ruta calculada y guardada como borrador. Revísela en el mapa y apruébela si es correcta.${data.sin_alternativas
          ? ' (OpenRouteService solo da alternativas en trayectos de hasta 100 km; para comparar otro camino, calcule de nuevo con un punto de paso.)'
          : ''}`
      : `Se calcularon ${n} rutas (la recomendada y ${n - 1} alternativa${n - 1 === 1 ? '' : 's'}). Compárelas en el mapa y apruebe una.`,
    ids: data.rutas.map((r) => r.id),
  };
}

function mensajeRpc(error: { code?: string; message: string }) {
  if (error.code === '42501') return 'Su usuario no tiene permiso para cambiar rutas.';
  return mensajeError(error);
}

export async function aprobarRuta(id: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_ruta', { p_id: id });
  if (error) return { ok: false, mensaje: mensajeRpc(error) };
  revalidatePath(RUTA);
  return { ok: true, mensaje: 'Ruta aprobada: es la que vale para este trayecto.' };
}

/** Días reales de viaje de la ruta (con frontera y descanso); vacío = se estiman con las horas de Google. */
export async function fijarDiasTransito(id: string, dias: number | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_dias_transito', { p_ruta: id, p_dias: dias });
  if (error) return { ok: false, mensaje: mensajeRpc(error) };
  revalidatePath(RUTA);
  return { ok: true, mensaje: dias ? `Días de viaje guardados: ${dias}.` : 'Días de viaje borrados: se estiman con Google.' };
}

export async function activarRuta(id: string, activo: boolean): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('activar_ruta', { p_id: id, p_activo: activo });
  if (error) return { ok: false, mensaje: mensajeRpc(error) };
  revalidatePath(RUTA);
  return { ok: true, mensaje: activo ? 'Ruta activada.' : 'Ruta desactivada.' };
}

export async function borrarRuta(id: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('borrar_ruta', { p_id: id });
  if (error) return { ok: false, mensaje: mensajeRpc(error) };
  revalidatePath(RUTA);
  return { ok: true, mensaje: 'Borrador eliminado.' };
}
