import * as TaskManager from 'expo-task-manager';
import type { LocationObject } from 'expo-location';
import { compactar, type PosicionCompacta } from '@reynales/shared';
import { encolar } from './cola';
import { guardarEstado, leerEstado } from './estado';
import { enviarPendientes } from './envio';
import { distanciaM, estaLlegando, textoLlegada } from './llegada';
import { avisar } from './notificaciones';

export const TAREA_UBICACION = 'reynales-rastreo-ubicacion';

// Detenido: guardar como máximo una posición cada 5 minutos.
const INTERVALO_DETENIDO_MS = 5 * 60 * 1000;
const VELOCIDAD_DETENIDO_KMH = 3;
const DISTANCIA_MINIMA_M = 50;

TaskManager.defineTask<{ locations: LocationObject[] }>(TAREA_UBICACION, async ({ data, error }) => {
  if (error || !data?.locations?.length) return;

  const estado = await leerEstado();
  if (!estado.asignacionId) return;

  let ultimo = estado.ultimoGuardado;
  let velocidad = estado.ultimaVelocidadKmh;
  const aGuardar: PosicionCompacta[] = [];

  for (const l of data.locations) {
    const punto = { t: l.timestamp, lat: l.coords.latitude, lon: l.coords.longitude };
    const kmh = l.coords.speed != null && l.coords.speed >= 0 ? l.coords.speed * 3.6 : 0;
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

  const respuesta = await enviarPendientes();
  if (respuesta && !respuesta.rastrear) {
    // El viaje se cerró desde despacho: se apaga el GPS.
    const { detenerRastreo } = await import('./rastreo');
    await detenerRastreo();
  }
});
