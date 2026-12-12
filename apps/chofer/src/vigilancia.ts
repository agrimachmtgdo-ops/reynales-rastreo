import * as BackgroundTask from 'expo-background-task';
import * as TaskManager from 'expo-task-manager';
import { ETAPAS_CON_RASTREO } from '@reynales/shared';
import { leerEstado } from './estado';
import { enviarPendientes } from './envio';
import { contarPendientes } from './cola';
import { contarFotosPendientes, subirFotosPendientes } from './fotosEntrega';
import { avisar, quitarAviso } from './notificaciones';
import { ahorroActivo, problemaRastreo, revisarBateria } from './telefono';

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
      // Viaje cerrado: se siguen enviando los puntos, la entrega y las fotos que quedaron en el
      // teléfono (M2, APP-3). Cuando no queda nada, la revisión se apaga sola.
      if (await quedaAlgoPorEnviar()) {
        await enviarPendientes(true);
        // Las fotos tomadas fuera de Bolivia esperan Wi-Fi o la vuelta a Bolivia (se decide foto por foto).
        await subirFotosPendientes().catch(() => 0);
      }
      if (!(await quedaAlgoPorEnviar())) await detenerVigilancia();
      return BackgroundTask.BackgroundTaskResult.Success;
    }
    await revisarRastreo();
    await revisarBateria().catch(() => undefined);
    await revisarAhorro().catch(() => undefined);
    await enviarPendientes(true);
    return BackgroundTask.BackgroundTaskResult.Success;
  } catch {
    return BackgroundTask.BackgroundTaskResult.Failed;
  }
});

/** Revisa GPS y permiso; avisa o reenciende el rastreo. Devuelve el problema encontrado. */
export async function revisarRastreo(): Promise<'gps' | 'permiso' | 'detenido' | null> {
  const problema = await problemaRastreo();
  if (problema === 'gps') {
    await avisar(AVISO_GPS, 'El GPS está apagado', 'Despacho no ve su camión. Abra la app y toque «Encender GPS».');
  } else if (problema === 'permiso') {
    await avisar(AVISO_GPS, 'La app perdió el permiso de ubicación', 'Despacho no ve su camión. Abra la app y toque «Dar permiso».');
  } else {
    const { rastreoActivo, iniciarRastreo } = await import('./rastreo');
    if (await rastreoActivo()) {
      await quitarAviso(AVISO_GPS);
      return null;
    }
    // Android (12 o más) a veces no deja reencender el rastreo desde segundo plano:
    // si no se pudo, se avisa al chofer para que abra la app (al abrirla se reenciende solo).
    const resultado = await iniciarRastreo().catch(() => 'error' as const);
    if (resultado === 'ok' && (await rastreoActivo())) {
      await quitarAviso(AVISO_GPS);
    } else {
      await avisar(AVISO_GPS, 'El rastreo se detuvo', 'Despacho no ve su camión. Abra la app para reanudar el envío de ubicación.');
      return 'detenido';
    }
  }
  return problema;
}

export const AVISO_AHORRO = 'ahorro-bateria';

/** Si Android volvió a activar el ahorro de batería durante el viaje, avisa una vez por viaje. */
export async function revisarAhorro() {
  const { guardarEstado } = await import('./estado');
  const estado = await leerEstado();
  if (await ahorroActivo()) {
    if (estado.avisoAhorro) return;
    await guardarEstado({ avisoAhorro: true });
    await avisar(AVISO_AHORRO, 'El ahorro de batería está activo', 'Android puede cerrar la app y despacho dejaría de ver su camión. Abra la app y toque «Ajustes del teléfono».');
  } else if (estado.avisoAhorro) {
    await guardarEstado({ avisoAhorro: false });
    await quitarAviso(AVISO_AHORRO);
  }
}

export async function activarVigilancia() {
  try {
    await BackgroundTask.registerTaskAsync(TAREA_VIGILANCIA, { minimumInterval: 15 });
  } catch {
    /* el teléfono no lo permite: quedan la pantalla y el panel */
  }
}

/** ¿Quedan puntos, una entrega, avisos o fotos sin enviar? */
export async function quedaAlgoPorEnviar(): Promise<boolean> {
  const estado = await leerEstado();
  if (estado.entregaPendiente || estado.emergenciaPendiente || estado.demorasPendientes.length > 0) return true;
  if ((await contarPendientes().catch(() => 0)) > 0) return true;
  return (await contarFotosPendientes().catch(() => 0)) > 0;
}

/**
 * Al cerrar el viaje (rastreo detenido): si quedó algo sin enviar, la revisión en segundo plano
 * sigue encendida para enviarlo sin que el chofer abra la app (M2, APP-3).
 */
export async function mantenerVigilancia() {
  if (await quedaAlgoPorEnviar()) await activarVigilancia();
}

export async function detenerVigilancia() {
  try {
    if (await TaskManager.isTaskRegisteredAsync(TAREA_VIGILANCIA)) await BackgroundTask.unregisterTaskAsync(TAREA_VIGILANCIA);
  } catch {
    /* nada que detener */
  }
  await quitarAviso(AVISO_GPS);
}
