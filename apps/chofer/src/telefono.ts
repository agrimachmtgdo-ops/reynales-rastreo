import * as Application from 'expo-application';
import * as Battery from 'expo-battery';
import * as Location from 'expo-location';
import * as Updates from 'expo-updates';

/** Versión visible de la app: la instalada (APK) y, si llegó una actualización a distancia, su código corto. */
export function versionApp(): string {
  const nativa = Application.nativeApplicationVersion ?? '0';
  const id = Updates.updateId;
  return id && !Updates.isEmbeddedLaunch ? `${nativa}+${id.slice(0, 8)}` : nativa;
}

export interface EstadoTelefono {
  v: string;
  bat?: number;
  carga?: boolean;
  gps?: boolean;
  perm?: boolean;
}

/**
 * Estado del teléfono que viaja junto a cada envío (unos 70 bytes): permite a despacho
 * distinguir «sin batería», «GPS apagado», «sin permiso» y «app vieja». Nada falla si
 * algún dato no se puede leer.
 */
export async function estadoTelefono(): Promise<EstadoTelefono> {
  const estado: EstadoTelefono = { v: versionApp() };
  const [nivel, carga, gps, permiso] = await Promise.all([
    Battery.getBatteryLevelAsync().catch(() => -1),
    Battery.getBatteryStateAsync().catch(() => Battery.BatteryState.UNKNOWN),
    Location.hasServicesEnabledAsync().catch(() => null),
    Location.getBackgroundPermissionsAsync().catch(() => null),
  ]);
  if (nivel >= 0) estado.bat = Math.round(nivel * 100);
  if (carga !== Battery.BatteryState.UNKNOWN) estado.carga = carga === Battery.BatteryState.CHARGING || carga === Battery.BatteryState.FULL;
  if (gps !== null) estado.gps = gps;
  if (permiso) estado.perm = permiso.status === 'granted';
  return estado;
}

/** ¿Puede rastrear ahora? null = no se pudo comprobar. */
export async function problemaRastreo(): Promise<'gps' | 'permiso' | null> {
  const gps = await Location.hasServicesEnabledAsync().catch(() => true);
  if (!gps) return 'gps';
  const permiso = await Location.getBackgroundPermissionsAsync().catch(() => null);
  if (permiso && permiso.status !== 'granted') return 'permiso';
  return null;
}
