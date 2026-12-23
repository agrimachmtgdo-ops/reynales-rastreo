import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarDocumentosReporte } from './documentosReporteServidor';
import { analizarMision, nombreDoc } from './documentosReporte';
import { leerMetasAdopcion, type CamionAdopcion, type DatosAdopcion, type EnvioAdopcion, type MetasAdopcion } from './adopcion';


/** Metas del piloto; sin la migración, las iniciales. */
export async function cargarMetasAdopcion(): Promise<{ metas: MetasAdopcion; editables: boolean }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('metas_adopcion');
  return { metas: leerMetasAdopcion(error ? null : data), editables: !error && !!data };
}

/** Camiones, envíos y documentos de salida de un período (fechas de Bolivia). */
export async function cargarAdopcion(desde: string, hasta: string): Promise<{ datos: DatosAdopcion; error?: string }> {
  const supabase = await crearClienteServidor();
  const [rpc, docs] = await Promise.all([
    supabase.rpc('adopcion_piloto', { p_desde: desde, p_hasta: hasta }),
    cargarDocumentosReporte(desde, hasta),
  ]);
  const vacio: DatosAdopcion = { camiones: [], envios: [], misiones: [] };
  if (rpc.error) return { datos: vacio, error: detalleError(rpc.error) };
  const d = (rpc.data ?? {}) as { camiones?: CamionAdopcion[]; envios?: EnvioAdopcion[] };
  const camiones = (d.camiones ?? []).map((c) => ({
    ...c, tramo: Number(c.tramo) || 1, ultimo: Number(c.ultimo) || 1,
    minutos_viaje: Number(c.minutos_viaje) || 0, minutos_sin_senal: Number(c.minutos_sin_senal) || 0,
  }));
  const envios = (d.envios ?? []).map((e) => ({ ...e, numero: Number(e.numero), toneladas: Number(e.toneladas) || 0 }));
  const misiones = docs.misiones.map((m) => {
    const a = analizarMision(m);
    return { id: m.id, codigo: m.codigo, salida: m.salida, exige: a.exigeAlSalir, completo: a.completoAlSalir, faltaban: a.faltabanAlSalir.map((i) => nombreDoc(i.documento)) };
  });
  return { datos: { camiones, envios, misiones }, error: docs.error };
}
