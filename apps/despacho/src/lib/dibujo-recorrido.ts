// Dibujo del recorrido GPS en tramos sobre un mapa de Google (precisión del GPS, opción 2).
// «ruta» y «gps» van con línea continua; «hueco» (sin datos), punteado y más tenue.
import type { TramoRecorrido } from './mapa-google';

interface Estilo {
  color: string;
  peso: number;
  opacidad: number;
  zIndex: number;
}

export function dibujarTramos(mapa: google.maps.Map, tramos: TramoRecorrido[], e: Estilo): google.maps.Polyline[] {
  const lineas: google.maps.Polyline[] = [];
  for (const t of tramos) {
    if (t.puntos.length < 2) continue;
    const path = t.puntos.map(([lat, lng]) => ({ lat, lng }));
    if (t.tipo === 'hueco') {
      lineas.push(new google.maps.Polyline({
        map: mapa, path, strokeOpacity: 0, zIndex: e.zIndex, clickable: false,
        icons: [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: Math.min(e.opacidad, 0.7), strokeColor: e.color, strokeWeight: Math.max(e.peso - 0.5, 2), scale: 2.5 }, offset: '0', repeat: '12px' }],
      }));
    } else {
      lineas.push(new google.maps.Polyline({ map: mapa, path, strokeColor: e.color, strokeWeight: e.peso, strokeOpacity: e.opacidad, zIndex: e.zIndex, clickable: false }));
    }
  }
  return lineas;
}

/** ¿Hay algún tramo sin datos? (para mostrar la leyenda «Sin señal»). */
export const hayHuecos = (tramos: (TramoRecorrido[] | null | undefined)[]) => tramos.some((t) => t?.some((x) => x.tipo === 'hueco'));
