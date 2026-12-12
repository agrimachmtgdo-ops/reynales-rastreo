import * as Notifications from 'expo-notifications';
import { Platform } from 'react-native';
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

/**
 * Solo iPhone: iOS no muestra ningún aviso sin permiso del usuario (en Android lo pide la
 * pantalla de ajustes con PermissionsAndroid). null = no aplica o no se pudo saber.
 */
export async function notificacionesPermitidasIos(): Promise<boolean | null> {
  if (Platform.OS !== 'ios') return null;
  try {
    const p = await Notifications.getPermissionsAsync();
    return p.granted || p.ios?.status === Notifications.IosAuthorizationStatus.PROVISIONAL;
  } catch {
    return null;
  }
}

/** Solo iPhone: pide el permiso de avisos. Devuelve false si el chofer lo negó antes (hay que ir a Ajustes). */
export async function pedirNotificacionesIos(): Promise<boolean> {
  try {
    const actual = await Notifications.getPermissionsAsync();
    if (actual.granted) return true;
    if (!actual.canAskAgain) return false;
    const p = await Notifications.requestPermissionsAsync({ ios: { allowAlert: true, allowSound: true, allowBadge: false } });
    return p.granted;
  } catch {
    return false;
  }
}
