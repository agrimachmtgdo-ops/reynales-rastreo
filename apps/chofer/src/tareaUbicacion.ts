import * as TaskManager from 'expo-task-manager';
import type { LocationObject } from 'expo-location';
import { compactar, type PosicionCompacta } from '@reynales/shared';
import { encolar } from './cola';
import { guardarEstado, leerEstado } from './estado';
import { enviarPendientes } from './envio';
import { distanciaM, estaLlegando, textoLlegada } from './llegada';
import { avisar } from './notificaciones';
import { revisarBateria } from './telefono';

export const TAREA_UBICACION = 'reynales-rastreo-ubicacion';

// Detenido: guardar como máximo una posición cada 5 minutos.
const INTERVALO_DETENIDO_MS = 5 * 60 * 1000;
const VELOCIDAD_DETENIDO_KMH = 3;
const DISTANCIA_MINIMA_M = 50;

/**
 * Velocidad en km/h. Si el teléfono no la informa (o dice 0 aunque el camión se movió),
 * se calcula con la distancia y el tiempo desde el punto anterior. Solo se confía en el
 * cálculo si pasaron al menos 10 s y el movimiento supera 50 m y el doble de la precisión del GPS.
 */
export function velocidadKmh(
  reportadaMs: number | null | undefined,
  anterior: { t: number; lat: number; lon: number } | null,
  punto: { t: number; lat: number; lon: number },
  precisionM: number | null | undefined,
): number {
  const reportada = reportadaMs != null && reportadaMs >= 0 ? reportadaMs * 3.6 : null;
  if (!anterior) return reportada ?? 0;
  const segundos = (punto.t - anterior.t) / 1000;
  const metros = distanciaM(anterior, punto);
  const confiable = segundos >= 10 && metros > Math.max(2 * (precisionM ?? 20), DISTANCIA_MINIMA_M);
  if (!confiable) return reportada ?? 0;
  const calculada = Math.min((metros / segundos) * 3.6, 130);
  return reportada === null || reportada < VELOCIDAD_DETENIDO_KMH ? Math.max(reportada ?? 0, calculada) : reportada;
}

TaskManager.defineTask<{ locations: LocationObject[] }>(TAREA_UBICACION, async ({ data, error }) => {
  if (error || !data?.locations?.length) return;

  const estado = await leerEstado();
  if (!estado.asignacionId) return;

  let ultimo = estado.ultimoGuardado;
  let velocidad = estado.ultimaVelocidadKmh;
  const aGuardar: PosicionCompacta[] = [];
  // Último punto recibido (guardado o no), para calcular la velocidad si el teléfono no la da.
  let previo = ultimo;

  for (const l of data.locations) {
    const punto = { t: l.timestamp, lat: l.coords.latitude, lon: l.coords.longitude };
    const kmh = velocidadKmh(l.coords.speed, previo, punto, l.coords.accuracy);
    if (!previo || punto.t - previo.t >= 10_000) previo = punto;
    velocidad = kmh;

    // Frecuencia adaptativa: si está detenido y casi no se movió, se omite el punto.
    const detenido = kmh < VELOCIDAD_DETENIDO_KMH;
    if (ultimo && detenido && punto.t - ultimo.t < INTERVALO_DETENIDO_MS && distanciaM(ultimo, punto) < DISTANCIA_MINIMA_M) {
      continue;
    }
    aGuardar.push(
      compactar({
        capturadoEn: l.timestamp,
        lat: punto.lat,
        lon: punto.lon,
        velocidadKmh: kmh,
        precisionM: l.coords.accuracy,
        simulada: l.mocked === true,
      }),
    );
    ultimo = punto;
  }

  await encolar(aGuardar, estado.asignacionId);
  // A 2 km del destino (o del transbordo): una notificación por viaje.
  const llega = estado.viaje && estado.avisoLlegada !== estado.asignacionId && estaLlegando(estado.viaje, estado.etapa, ultimo);
  await guardarEstado({ ultimoGuardado: ultimo, ultimaVelocidadKmh: velocidad, ...(llega ? { avisoLlegada: estado.asignacionId } : {}) });
  if (llega && estado.viaje) {
    const t = textoLlegada(estado.viaje);
    await avisar('llegada', t.titulo, t.cuerpo);
  }

  await revisarBateria().catch(() => undefined);
  const respuesta = await enviarPendientes();
  if (respuesta && !respuesta.rastrear) {
    // El viaje se cerró desde despacho: se apaga el GPS.
    const { detenerRastreo } = await import('./rastreo');
    await detenerRastreo();
    // Lo que quedó sin enviar se sigue enviando desde la revisión en segundo plano (M2).
    const { mantenerVigilancia } = await import('./vigilancia');
    await mantenerVigilancia();
  }
});
