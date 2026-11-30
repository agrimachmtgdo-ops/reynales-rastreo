import * as Network from 'expo-network';
import * as Updates from 'expo-updates';
import { guardarEstado, leerEstado } from './estado';

let revisando = false;

/**
 * Busca y aplica una actualización a distancia (EAS Update) SOLO entre viajes:
 * nunca reinicia la app con el rastreo encendido.
 *  - Con Wi-Fi: siempre.
 *  - Con datos móviles: solo si el servidor marcó una actualización crítica.
 * Devuelve true si la app se va a reiniciar con la versión nueva.
 */
export async function actualizarEntreViajes(): Promise<boolean> {
  if (revisando || !Updates.isEnabled || __DEV__) return false;
  revisando = true;
  try {
    const estado = await leerEstado();
    const red = await Network.getNetworkStateAsync();
    if (!red.isConnected) return false;
    const wifi = red.type === Network.NetworkStateType.WIFI || red.type === Network.NetworkStateType.ETHERNET;
    if (!wifi && !estado.actualizacionCritica) return false;

    const hay = await Updates.checkForUpdateAsync();
    if (!hay.isAvailable) {
      if (estado.actualizacionCritica) await guardarEstado({ actualizacionCritica: false });
      return false;
    }
    const descarga = await Updates.fetchUpdateAsync();
    if (!descarga.isNew) return false;
    await guardarEstado({ actualizacionCritica: false });
    await Updates.reloadAsync();
    return true;
  } catch {
    return false; // sin señal o servidor ocupado: se vuelve a intentar la próxima vez
  } finally {
    revisando = false;
  }
}
