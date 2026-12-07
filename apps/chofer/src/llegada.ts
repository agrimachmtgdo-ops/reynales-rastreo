import { Linking } from 'react-native';
import type { Etapa } from '@reynales/shared';
import type { Viaje } from './tipos';

/** Distancia en metros entre dos puntos (fórmula del haversine). */
export function distanciaM(a: { lat: number; lon: number }, b: { lat: number; lon: number }) {
  const r = 6371000;
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad;
  const dLon = (b.lon - a.lon) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * r * Math.asin(Math.sqrt(h));
}

const EN_CAMINO: Etapa[] = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'];

/** ¿El camión está a menos de 2 km del destino (o del transbordo)? false si no hay coordenadas. */
export function estaLlegando(viaje: Viaje | null, etapa: Etapa | null, punto: { lat: number; lon: number } | null): boolean {
  const l = viaje?.llegar;
  if (!l || l.lat == null || l.lon == null || !punto || !etapa || !EN_CAMINO.includes(etapa)) return false;
  return distanciaM(punto, { lat: l.lat, lon: l.lon }) <= (viaje?.llegada_m ?? 2000);
}

/** Texto del aviso «Está llegando». */
export function textoLlegada(viaje: Viaje) {
  const lugar = viaje.transbordo ? 'el transbordo' : viaje.llegar?.texto ?? viaje.destino;
  return viaje.transbordo
    ? { titulo: `Está llegando a ${lugar}`, cuerpo: 'Al llegar, toque «Llegué al transbordo». Su viaje se cierra cuando el operador reciba la carga.' }
    : { titulo: `Está llegando a ${lugar}`, cuerpo: 'Al descargar, toque «Entregado».' };
}

/** Km en línea recta hasta el destino (o el transbordo); null si no hay coordenadas o ubicación. */
export function kmAlDestino(viaje: Viaje, punto: { lat: number; lon: number } | null): number | null {
  const l = viaje.llegar;
  if (!l || l.lat == null || l.lon == null || !punto) return null;
  return distanciaM(punto, { lat: l.lat, lon: l.lon }) / 1000;
}

/**
 * Abre Google Maps con la ruta en auto hasta el punto (o buscando el texto). Si Google Maps
 * no está instalado, Android abre el mismo enlace en el navegador. Sin costo de API.
 */
export function abrirComoLlegar(viaje: Viaje) {
  const l = viaje.llegar;
  if (!l) return;
  const destino = l.lat != null && l.lon != null ? `${l.lat},${l.lon}` : l.texto;
  void Linking.openURL(`https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=${encodeURIComponent(destino)}`);
}
