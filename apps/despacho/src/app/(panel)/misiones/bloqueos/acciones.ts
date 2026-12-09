'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { isoBolivia, leerCoordenadas } from '@/lib/bloqueos';
import type { Resultado } from '../acciones';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() ? v.trim() : null;
};
const camiones = (f: FormData) => f.getAll('asignacion').filter((v): v is string => typeof v === 'string' && v.length > 0);

function refrescar() {
  revalidatePath('/misiones/bloqueos');
  revalidatePath('/');
}

/** Registrar un bloqueo: lugar, causa, inicio, nota, el punto y los camiones detenidos. */
export async function registrarBloqueo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const lugar = texto(f, 'lugar');
  if (!lugar || lugar.length < 3) return { ok: false, mensaje: 'Escriba el lugar del bloqueo.', campo: 'lugar', errorCampo: 'Al menos 3 letras.' };
  const punto = texto(f, 'punto') ?? '';
  const datos: Record<string, unknown> = {
    lugar,
    causa: texto(f, 'causa') ?? 'social',
    nota: texto(f, 'nota'),
    asignaciones: camiones(f),
  };
  const inicio = texto(f, 'inicio');
  if (inicio) {
    const iso = isoBolivia(inicio);
    if (!iso) return { ok: false, mensaje: 'La hora de inicio no es válida.', campo: 'inicio' };
    datos.inicio = iso;
  }
  if (punto.startsWith('ubicacion:')) datos.ubicacion_id = punto.slice('ubicacion:'.length);
  else if (punto.startsWith('camion:')) datos.desde_asignacion = punto.slice('camion:'.length);
  else if (punto === 'coordenadas') {
    const c = leerCoordenadas(texto(f, 'coordenadas'));
    if (!c) return { ok: false, mensaje: 'Pegue las coordenadas como «-17.5, -67.5» o el enlace de Google Maps.', campo: 'coordenadas' };
    datos.lat = c.lat;
    datos.lon = c.lon;
  } else {
    return { ok: false, mensaje: 'Indique dónde es el bloqueo: una ubicación, la posición de un camión o las coordenadas.', campo: 'punto' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_bloqueo', { p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  const n = (datos.asignaciones as string[]).length;
  return { ok: true, mensaje: n ? `Bloqueo registrado con ${n} ${n === 1 ? 'camión' : 'camiones'}. Sus alarmas quedan en pausa.` : 'Bloqueo registrado. Agregue los camiones detenidos.' };
}

export async function agregarCamiones(bloqueoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const ids = camiones(f);
  if (!ids.length) return { ok: false, mensaje: 'Marque al menos un camión.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('bloqueo_agregar_camiones', { p_bloqueo: bloqueoId, p_asignaciones: ids });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  const n = Number(data ?? 0);
  return { ok: true, mensaje: n === 1 ? '1 camión agregado al bloqueo.' : `${n} camiones agregados al bloqueo.` };
}

export async function quitarCamion(bloqueoId: string, asignacionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('bloqueo_quitar_camion', { p_bloqueo: bloqueoId, p_asignacion: asignacionId, p_nota: texto(f, 'nota') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  return { ok: true, mensaje: 'Camión quitado del bloqueo. Sus alarmas vuelven a funcionar.' };
}

export async function cerrarBloqueo(bloqueoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const finLocal = texto(f, 'fin');
  const fin = finLocal ? isoBolivia(finLocal) : null;
  if (finLocal && !fin) return { ok: false, mensaje: 'La hora de fin no es válida.', campo: 'fin' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('cerrar_bloqueo', { p_bloqueo: bloqueoId, p_fin: fin, p_nota: texto(f, 'nota') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  const n = Number(data ?? 0);
  return { ok: true, mensaje: n ? `Bloqueo cerrado. ${n === 1 ? '1 camión vuelve' : `${n} camiones vuelven`} a ruta con sus alarmas.` : 'Bloqueo cerrado.' };
}
