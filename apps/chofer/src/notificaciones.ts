import * as Notifications from 'expo-notifications';
import { MARCA } from '@reynales/shared';

/**
 * Notificaciones LOCALES (las crea el propio teléfono; no usan Firebase ni internet).
 * El canal «avisos» se crea con importancia alta desde la 0.2.0: Android no deja cambiarlo
 * después, ni siquiera con una actualización a distancia.
 */
export const CANAL_AVISOS = 'avisos';

let listo: Promise<void> | null = null;

export function prepararNotificaciones(): Promise<void> {
  if (!listo) {
    listo = (async () => {
      Notifications.setNotificationHandler({
        handleNotification: async () => ({
          shouldShowBanner: true,
          shouldShowList: true,
          shouldPlaySound: true,
          shouldSetBadge: false,
        }),
      });
      await Notifications.setNotificationChannelAsync(CANAL_AVISOS, {
        name: 'Avisos del viaje',
        description: 'GPS apagado, permiso de ubicación y avisos de despacho.',
        importance: Notifications.AndroidImportance.HIGH,
        sound: 'default',
        vibrationPattern: [0, 300, 200, 300],
        lightColor: MARCA.dorado,
        lockscreenVisibility: Notifications.AndroidNotificationVisibility.PUBLIC,
      });
    })().catch(() => {
      listo = null;
    });
  }
  return listo ?? Promise.resolve();
}

/** Muestra (o reemplaza) un aviso con el mismo identificador. Nunca lanza error. */
export async function avisar(id: string, titulo: string, cuerpo: string) {
  try {
    await prepararNotificaciones();
    await Notifications.scheduleNotificationAsync({
      identifier: id,
      content: { title: titulo, body: cuerpo, sound: 'default', color: MARCA.dorado },
      trigger: { channelId: CANAL_AVISOS },
    });
  } catch {
    /* sin permiso de notificaciones: la pantalla y el panel siguen avisando */
  }
}

export async function quitarAviso(id: string) {
  try {
    await Notifications.dismissNotificationAsync(id);
  } catch {
    /* no estaba */
  }
}
