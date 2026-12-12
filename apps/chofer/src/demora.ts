import { supabase } from './supabase';
import { guardarEstado, leerEstado, type DemoraPendiente, type MotivoDemora } from './estado';
import { borrarFotoLocal, encolarFotos, subirFotosPendientes } from './fotosEntrega';

export const MOTIVOS_DEMORA: { id: MotivoDemora; texto: string }[] = [
  { id: 'bloqueo', texto: 'Bloqueo de ruta' },
  { id: 'control', texto: 'Control de policía o aduana' },
  { id: 'falla', texto: 'Falla del camión (no es emergencia)' },
  { id: 'clima', texto: 'Lluvia, nieve o camino cerrado' },
  { id: 'otro', texto: 'Otro motivo' },
];

/** Respuesta del servidor: si el aviso pausó, renovó o ya no extiende la alerta de detención. */
export type ResultadoDemora = 'pausa' | 'renovada' | 'limite' | 'tarde' | 'repetido' | 'guardado';

// Como mucho se guardan 5 avisos sin señal (los más recientes).
const MAX_PENDIENTES = 5;

/** Errores que no se arreglan reintentando: el aviso se descarta. */
function esDefinitivo(error: { code?: string; message?: string }) {
  return error.code === '42501' || /no está en camino|Motivo de demora/i.test(error.message ?? '');
}

async function enviarUno(asignacion: string, d: DemoraPendiente): Promise<ResultadoDemora> {
  const { data, error } = await supabase.rpc('avisar_demora', {
    p_asignacion: asignacion,
    p_motivo: d.motivo,
    p_nota: d.nota,
    p_lat: d.lat,
    p_lon: d.lon,
    p_foto: d.foto?.nombre ?? null,
    p_hora_dispositivo: new Date(d.t).toISOString(),
  });
  if (error) throw error;
  const r = (data ?? {}) as { pausa?: ResultadoDemora; foto_ruta?: string | null };
  // La foto se sube recién ahora, en la carpeta que dio el servidor: ya conoce el aviso al que pertenece.
  if (d.foto) {
    // Fuera de Bolivia la foto espera Wi-Fi o la vuelta (roaming caro).
    if (r.foto_ruta) await encolarFotos(asignacion, [{ ruta: r.foto_ruta, archivo: d.foto.archivo }], (await leerEstado()).modoPeru);
    else borrarFotoLocal(d.foto.archivo);
  }
  return r.pausa ?? 'pausa';
}

/**
 * Envía un aviso de demora. Sin señal lo guarda y lo envía después con su hora original.
 * Lanza error solo si el servidor lo rechaza de forma definitiva (por ejemplo, viaje cerrado).
 */
export async function avisarDemora(asignacion: string, d: DemoraPendiente): Promise<ResultadoDemora> {
  try {
    const r = await enviarUno(asignacion, d);
    void subirFotosPendientes().catch(() => 0);
    return r;
  } catch (err) {
    const error = (err ?? {}) as { code?: string; message?: string };
    if (esDefinitivo(error)) {
      if (d.foto) borrarFotoLocal(d.foto.archivo);
      throw err;
    }
    const estado = await leerEstado();
    // Se guarda con su viaje: si entretanto empieza otro viaje, el aviso no va al equivocado (M2, APP-7).
    const lista = [...estado.demorasPendientes, { ...d, a: asignacion }];
    lista.slice(0, Math.max(0, lista.length - MAX_PENDIENTES)).forEach((x) => x.foto && borrarFotoLocal(x.foto.archivo));
    await guardarEstado({ demorasPendientes: lista.slice(-MAX_PENDIENTES) });
    return 'guardado';
  }
}

/** Reintenta los avisos guardados sin señal (lo llama cada envío de ubicaciones). */
export async function enviarDemorasPendientes(): Promise<void> {
  const estado = await leerEstado();
  if (!estado.asignacionId || estado.demorasPendientes.length === 0) return;
  const quedan: DemoraPendiente[] = [];
  let sinSenal = false;
  for (const d of estado.demorasPendientes) {
    if (sinSenal) { quedan.push(d); continue; }
    try {
      await enviarUno(d.a ?? estado.asignacionId, d);
    } catch (err) {
      const error = (err ?? {}) as { code?: string; message?: string };
      if (esDefinitivo(error)) {
        if (d.foto) borrarFotoLocal(d.foto.archivo);
      } else {
        sinSenal = true;
        quedan.push(d);
      }
    }
  }
  // Se vuelve a leer: pudo llegar un aviso nuevo mientras se enviaban estos.
  const actual = await leerEstado();
  const nuevos = actual.demorasPendientes.filter((x) => !estado.demorasPendientes.some((y) => y.t === x.t && y.motivo === x.motivo));
  await guardarEstado({ demorasPendientes: [...quedan, ...nuevos] });
}
