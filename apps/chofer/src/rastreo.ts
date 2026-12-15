import * as Location from 'expo-location';
import { INTERVALOS, MARCA } from '@reynales/shared';
import { TAREA_UBICACION } from './tareaUbicacion';
import { activarVigilancia, detenerVigilancia } from './vigilancia';
import { actualizarEmpresaSinEsperar, nombreEmpresaLocal, tituloViaje } from './empresa';

export type ResultadoPermisos = 'ok' | 'sin_permiso' | 'sin_segundo_plano' | 'gps_apagado';

/** Pide permisos: primero "mientras se usa", luego "todo el tiempo" (Android y iPhone lo piden en dos pasos). */
export async function pedirPermisos(): Promise<ResultadoPermisos> {
  if (!(await Location.hasServicesEnabledAsync())) return 'gps_apagado';
  const primerPlano = await Location.requestForegroundPermissionsAsync();
  if (primerPlano.status !== 'granted') return 'sin_permiso';
  const segundoPlano = await Location.requestBackgroundPermissionsAsync();
  if (segundoPlano.status !== 'granted') return 'sin_segundo_plano';
  return 'ok';
}

export async function iniciarRastreo(): Promise<ResultadoPermisos> {
  const permisos = await pedirPermisos();
  if (permisos !== 'ok') return permisos;
  await activarVigilancia();
  if (await Location.hasStartedLocationUpdatesAsync(TAREA_UBICACION)) return 'ok';
  // El rastreo no espera a la red: usa el nombre guardado en el teléfono (o el de la instalación)
  // y lo actualiza aparte para el próximo viaje.
  const empresa = nombreEmpresaLocal();
  actualizarEmpresaSinEsperar();

  await Location.startLocationUpdatesAsync(TAREA_UBICACION, {
    accuracy: Location.Accuracy.High,
    timeInterval: INTERVALOS.capturaEnMovimientoS * 1000,
    distanceInterval: 0, // también se reciben puntos detenido; la tarea los raléa
    deferredUpdatesInterval: 60_000, // Android entrega los puntos agrupados: ahorra batería
    pausesUpdatesAutomatically: false,
    activityType: Location.ActivityType.AutomotiveNavigation,
    // Solo iPhone: barra azul de ubicación mientras dura el viaje (Android lo ignora).
    showsBackgroundLocationIndicator: true,
    foregroundService: {
      notificationTitle: tituloViaje(empresa),
      notificationBody: 'Se registra la ubicación del camión hasta que marque "Entregado".',
      notificationColor: MARCA.verde,
      killServiceOnDestroy: false,
    },
  });
  return 'ok';
}

export async function detenerRastreo() {
  await detenerVigilancia();
  if (await Location.hasStartedLocationUpdatesAsync(TAREA_UBICACION)) {
    await Location.stopLocationUpdatesAsync(TAREA_UBICACION);
  }
}

export async function rastreoActivo() {
  return Location.hasStartedLocationUpdatesAsync(TAREA_UBICACION);
}
