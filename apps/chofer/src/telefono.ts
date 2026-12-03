import * as Application from 'expo-application';
import * as Battery from 'expo-battery';
import * as Location from 'expo-location';
import * as Network from 'expo-network';
import * as Updates from 'expo-updates';
import { Platform } from 'react-native';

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
  /** Puntos que quedaron sin enviar (incluido este envío, antes de confirmarse). */
  cola?: number;
  /** true = el ahorro de batería está activo (Android: puede cerrar la app; iPhone: modo de bajo consumo). */
  ahorro?: boolean;
  /** false = el teléfono no tiene conexión a internet. */
  red?: boolean;
}

/** ¿El teléfono tiene internet? null = no se pudo saber. */
export async function hayInternet(): Promise<boolean | null> {
  try {
    const r = await Network.getNetworkStateAsync();
    if (r.isConnected === false) return false;
    return r.isInternetReachable ?? r.isConnected ?? null;
  } catch {
    return null;
  }
}

/**
 * ¿El ahorro de batería está activo? En Android: la optimización de batería para la app.
 * En iPhone: el «Modo de bajo consumo», que espacia la ubicación en segundo plano.
 * null = no se puede comprobar.
 */
export async function ahorroActivo(): Promise<boolean | null> {
  try {
    if (Platform.OS === 'ios') return await Battery.isLowPowerModeEnabledAsync();
    return await Battery.isBatteryOptimizationEnabledAsync();
  } catch {
    return null;
  }
}

/**
 * Estado del teléfono que viaja junto a cada envío (unos 70 bytes): permite a despacho
 * distinguir «sin batería», «GPS apagado», «sin permiso» y «app vieja». Nada falla si
 * algún dato no se puede leer.
 */
export async function estadoTelefono(pendientes?: number): Promise<EstadoTelefono> {
  const estado: EstadoTelefono = { v: versionApp() };
  const [nivel, carga, gps, permiso, ahorro, red] = await Promise.all([
    Battery.getBatteryLevelAsync().catch(() => -1),
    Battery.getBatteryStateAsync().catch(() => Battery.BatteryState.UNKNOWN),
    Location.hasServicesEnabledAsync().catch(() => null),
    Location.getBackgroundPermissionsAsync().catch(() => null),
    ahorroActivo(),
    hayInternet(),
  ]);
  if (pendientes !== undefined && pendientes >= 0) estado.cola = pendientes;
  if (ahorro !== null) estado.ahorro = ahorro;
  if (red !== null) estado.red = red;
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

/** Umbrales de batería baja (decisión de Ronald, 2026-12-03): aviso al 30 % y de nuevo al 15 %. */
export const BATERIA_AVISO = 30;
export const BATERIA_CRITICA = 15;
export const AVISO_BATERIA = 'bateria-baja';

/**
 * Durante el viaje: avisa al chofer que conecte el cargador cuando la batería baja del 30 %
 * sin cargar, y otra vez al bajar del 15 %. Al cargar se quita el aviso y se puede repetir.
 */
export async function revisarBateria() {
  const { leerEstado, guardarEstado } = await import('./estado');
  const { avisar, quitarAviso } = await import('./notificaciones');
  const [nivel, carga] = await Promise.all([
    Battery.getBatteryLevelAsync().catch(() => -1),
    Battery.getBatteryStateAsync().catch(() => Battery.BatteryState.UNKNOWN),
  ]);
  if (nivel < 0) return;
  const pct = Math.round(nivel * 100);
  const cargando = carga === Battery.BatteryState.CHARGING || carga === Battery.BatteryState.FULL;
  const estado = await leerEstado();
  if (cargando || pct >= BATERIA_AVISO) {
    if (estado.avisoBateria !== null) {
      await guardarEstado({ avisoBateria: null });
      await quitarAviso(AVISO_BATERIA);
    }
    return;
  }
  const umbral = pct < BATERIA_CRITICA ? BATERIA_CRITICA : BATERIA_AVISO;
  if (estado.avisoBateria !== null && estado.avisoBateria <= umbral) return;
  await guardarEstado({ avisoBateria: umbral });
  if (umbral === BATERIA_CRITICA) {
    await avisar(AVISO_BATERIA, `Batería muy baja: ${pct} %`, 'El teléfono puede apagarse y despacho dejará de ver su camión. Cárguelo ahora.');
  } else {
    await avisar(AVISO_BATERIA, `Batería al ${pct} %`, 'Conecte el teléfono al cargador del camión para que despacho siga viendo su ubicación.');
  }
}
