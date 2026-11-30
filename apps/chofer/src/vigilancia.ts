import * as BackgroundTask from 'expo-background-task';
import * as TaskManager from 'expo-task-manager';
import { ETAPAS_CON_RASTREO } from '@reynales/shared';
import { leerEstado } from './estado';
import { enviarPendientes } from './envio';
import { avisar, quitarAviso } from './notificaciones';
import { problemaRastreo } from './telefono';

/**
 * Revisión periódica en segundo plano (Android la corre cada 15 minutos o más, cuando
 * puede: es «mejor esfuerzo»). Durante un viaje abierto:
 *  - avisa al chofer si el GPS se apagó o se quitó el permiso de ubicación;
 *  - vuelve a encender el rastreo si Android lo detuvo y el permiso sigue;
 *  - reintenta los envíos pendientes (ubicaciones y aviso de emergencia).
 * Si nada de esto funciona, el panel igual marca el camión «Sin señal» a los 30 minutos.
 */
export const TAREA_VIGILANCIA = 'reynales-vigilancia';
export const AVISO_GPS = 'gps-rastreo';

TaskManager.defineTask(TAREA_VIGILANCIA, async () => {
  try {
    const estado = await leerEstado();
    if (!estado.asignacionId || estado.sinAcceso || !estado.etapa || !ETAPAS_CON_RASTREO.includes(estado.etapa)) {
      return BackgroundTask.BackgroundTaskResult.Success;
    }
    await revisarRastreo();
    await enviarPendientes(true);
    return BackgroundTask.BackgroundTaskResult.Success;
  } catch {
    return BackgroundTask.BackgroundTaskResult.Failed;
  }
});

/** Revisa GPS y permiso; avisa o reenciende el rastreo. Devuelve el problema encontrado. */
export async function revisarRastreo(): Promise<'gps' | 'permiso' | null> {
  const problema = await problemaRastreo();
  if (problema === 'gps') {
    await avisar(AVISO_GPS, 'El GPS está apagado', 'Despacho no ve su camión. Abra la app y toque «Encender GPS».');
  } else if (problema === 'permiso') {
    await avisar(AVISO_GPS, 'La app perdió el permiso de ubicación', 'Despacho no ve su camión. Abra la app y toque «Dar permiso».');
  } else {
    await quitarAviso(AVISO_GPS);
    const { rastreoActivo, iniciarRastreo } = await import('./rastreo');
    if (!(await rastreoActivo())) await iniciarRastreo();
  }
  return problema;
}

export async function activarVigilancia() {
  try {
    await BackgroundTask.registerTaskAsync(TAREA_VIGILANCIA, { minimumInterval: 15 });
  } catch {
    /* el teléfono no lo permite: quedan la pantalla y el panel */
  }
}

export async function detenerVigilancia() {
  try {
    if (await TaskManager.isTaskRegisteredAsync(TAREA_VIGILANCIA)) await BackgroundTask.unregisterTaskAsync(TAREA_VIGILANCIA);
  } catch {
    /* nada que detener */
  }
  await quitarAviso(AVISO_GPS);
}
