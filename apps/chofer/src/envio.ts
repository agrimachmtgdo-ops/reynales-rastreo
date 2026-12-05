import { INTERVALOS, MAX_POSICIONES_POR_LOTE } from '@reynales/shared';
import { supabase } from './supabase';
import { confirmar, contarPendientes, descartarViaje, tomarLote } from './cola';
import { guardarEstado, leerEstado } from './estado';
import type { Etapa } from '@reynales/shared';
import { estadoTelefono, hayInternet } from './telefono';
import { enviarDemorasPendientes } from './demora';
import { confirmarAvisos, recibirAvisos, type AvisoServidor } from './avisos';
import { subirFotosPendientes } from './fotosEntrega';

// Bytes aproximados de cabeceras HTTP + sesión + respuesta por cada envío.
const SOBRECARGA_POR_ENVIO = 1800;
// Tras fallos seguidos, los reintentos se espacian hasta este máximo (cuida los datos del chofer).
const ESPERA_MAXIMA_MS = 15 * 60 * 1000;
// Si vuelve la señal, se reintenta enseguida (como mucho una vez por minuto), sin esperar el máximo.
const REINTENTO_CON_SENAL_MS = 60 * 1000;

export interface RespuestaLote {
  recibidas: number;
  nuevas: number;
  descartadas?: number;
  etapa: Etapa;
  modo_peru: boolean;
  rastrear: boolean;
  /** Desde la función v2 (servidor con la entrega A1). */
  version_minima?: string;
  actualizacion_critica?: boolean;
  /** Avisos de despacho sin confirmar (servidor con la entrega A4). */
  avisos?: AvisoServidor[];
}

// Si el servidor aún no tiene registrar_posiciones_v2, se usa la función anterior.
let sinV2 = false;

async function registrar(asignacion: string, lote: unknown[], meta: object) {
  if (!sinV2) {
    const r = await supabase.rpc('registrar_posiciones_v2', { p_asignacion: asignacion, p_lote: lote, p_meta: meta });
    if (!r.error || (r.error.code !== 'PGRST202' && r.error.code !== '42883')) return r;
    sinV2 = true;
  }
  return supabase.rpc('registrar_posiciones', { p_asignacion: asignacion, p_lote: lote });
}

/** Reintenta el aviso de emergencia que quedó sin enviar (también desde la tarea en segundo plano). */
export async function enviarEmergenciaPendiente(): Promise<boolean> {
  const estado = await leerEstado();
  const e = estado.emergenciaPendiente;
  if (!e || !estado.asignacionId) return false;
  const { error } = await supabase.rpc('reportar_emergencia', {
    p_asignacion: estado.asignacionId,
    p_motivo: e.motivo,
    p_lat: e.lat,
    p_lon: e.lon,
  });
  if (error) return false;
  await guardarEstado({ emergenciaPendiente: null });
  return true;
}

/** Errores que no se arreglan reintentando: este teléfono ya no tiene acceso al viaje. */
function esErrorPermanente(error: { code?: string; message?: string }) {
  return error.code === '42501' || /aceptar la política/i.test(error.message ?? '');
}

let enviando: Promise<RespuestaLote | null> | null = null;

/**
 * Envía las posiciones pendientes en lotes. Devuelve la última respuesta del
 * servidor, o null si no había nada que enviar o no hubo señal.
 * @param forzar ignora el intervalo (ej. al tocar un botón de etapa). Si ya hay un
 *               envío en curso, espera a que termine y vuelve a intentar.
 */
export async function enviarPendientes(forzar = false): Promise<RespuestaLote | null> {
  if (enviando) {
    if (!forzar) return null;
    await enviando.catch(() => null);
  }
  enviando = enviar(forzar);
  try {
    return await enviando;
  } finally {
    enviando = null;
  }
}

async function enviar(forzar: boolean): Promise<RespuestaLote | null> {
  const estado = await leerEstado();
  if (!estado.asignacionId || estado.sinAcceso) return null;

  const intervaloMs = (estado.modoPeru ? INTERVALOS.envioPeruS : INTERVALOS.envioNormalS) * 1000;
  const esperaMs = Math.min(intervaloMs * 2 ** Math.min(estado.fallosSeguidos, 4), ESPERA_MAXIMA_MS);
  const transcurrido = Date.now() - estado.ultimoEnvio;
  // Si el reloj del teléfono se atrasó (transcurrido negativo), se envía igual.
  if (!forzar && transcurrido >= 0 && transcurrido < esperaMs) {
    // Tras fallos (sin señal): si el teléfono ya tiene internet, se envía sin esperar el resto de la espera.
    const volvioLaSenal = estado.fallosSeguidos > 0 && transcurrido >= REINTENTO_CON_SENAL_MS && (await hayInternet()) === true;
    if (!volvioLaSenal) return null;
  }

  // Solo la respuesta del viaje vigente decide etapa, modo Perú y si se apaga el GPS.
  let ultima: RespuestaLote | null = null;
  let bytes = 0;
  const vigente = estado.asignacionId;
  try {
    if (estado.emergenciaPendiente) await enviarEmergenciaPendiente().catch(() => false);
    if (estado.demorasPendientes.length > 0) await enviarDemorasPendientes().catch(() => undefined);
    const meta = await estadoTelefono(await contarPendientes().catch(() => -1));
    for (;;) {
      const lote = await tomarLote(MAX_POSICIONES_POR_LOTE, vigente);
      if (!lote || lote.posiciones.length === 0) break;
      const esVigente = lote.asignacion === vigente;
      bytes += JSON.stringify(lote.posiciones).length + JSON.stringify(meta).length + SOBRECARGA_POR_ENVIO;
      const { data, error } = await registrar(lote.asignacion, lote.posiciones, esVigente ? meta : {});
      if (error) {
        // Puntos de un viaje anterior al que este teléfono ya no tiene acceso: no se pueden enviar.
        if (!esVigente && esErrorPermanente(error)) {
          await descartarViaje(lote.asignacion, vigente);
          continue;
        }
        throw error;
      }
      const respuesta = data as RespuestaLote;
      await confirmar(lote.posiciones);
      if (!esVigente) {
        // Viaje anterior cerrado hace más de 48 h: el servidor ya no recibe sus puntos.
        if (!respuesta.rastrear && respuesta.recibidas === 0) await descartarViaje(lote.asignacion, vigente);
        continue;
      }
      ultima = respuesta;
      await recibirAvisos(ultima.avisos).catch(() => undefined);
      // recibidas = 0 con rastrear = false: viaje cerrado hace tiempo, no se sigue enviando.
      if (lote.posiciones.length < MAX_POSICIONES_POR_LOTE || (!ultima.rastrear && ultima.recibidas === 0)) break;
    }
    await guardarEstado({
      ultimoEnvio: Date.now(),
      ultimoEnvioOk: true,
      fallosSeguidos: 0,
      bytesUsados: estado.bytesUsados + bytes,
      ...(ultima ? { etapa: ultima.etapa, modoPeru: ultima.modo_peru } : {}),
      ...(ultima?.actualizacion_critica !== undefined ? { actualizacionCritica: ultima.actualizacion_critica } : {}),
    });
    // Avisos de despacho: se confirma «recibido» y «Entendido» (si quedó alguno sin enviar).
    await confirmarAvisos().catch(() => undefined);
    // Fotos de demora pendientes: solo en Bolivia (en el exterior el roaming es caro; se suben al volver o al abrir la app).
    if (!estado.modoPeru) void subirFotosPendientes().catch(() => 0);
    return ultima;
  } catch (err) {
    const error = (err ?? {}) as { code?: string; message?: string };
    if (esErrorPermanente(error)) {
      // Sin acceso: se detiene el GPS para no gastar datos ni batería; la pantalla avisa al chofer.
      await guardarEstado({ ultimoEnvio: Date.now(), ultimoEnvioOk: false, sinAcceso: true, bytesUsados: estado.bytesUsados + bytes });
      const { detenerRastreo } = await import('./rastreo');
      await detenerRastreo();
      return null;
    }
    // Sin señal o error temporal: las posiciones siguen en la cola y se espacia el próximo intento.
    await guardarEstado({
      ultimoEnvio: Date.now(),
      ultimoEnvioOk: false,
      fallosSeguidos: estado.fallosSeguidos + 1,
      bytesUsados: estado.bytesUsados + bytes,
    });
    return null;
  }
}

/** Intenta vaciar la cola por completo (antes de entregar). Devuelve cuántos puntos quedaron sin enviar. */
export async function enviarTodo(): Promise<number> {
  await enviarPendientes(true);
  return contarPendientes();
}
