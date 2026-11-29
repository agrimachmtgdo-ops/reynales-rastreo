// M3 «En vivo mejorado»: dirección de marcha y movimiento suave de los camiones en el mapa de Google.
import { metros } from './colores-flota';

/** Rumbo en grados (0 = norte, 90 = este) para ir de «desde» a «hacia», ambos [lat, lon]. */
export function rumbo(desde: [number, number], hacia: [number, number]): number {
  const rad = Math.PI / 180;
  const [la1, lo1] = [desde[0] * rad, desde[1] * rad];
  const [la2, lo2] = [hacia[0] * rad, hacia[1] * rad];
  const y = Math.sin(lo2 - lo1) * Math.cos(la2);
  const x = Math.cos(la1) * Math.sin(la2) - Math.sin(la1) * Math.cos(la2) * Math.cos(lo2 - lo1);
  return ((Math.atan2(y, x) / rad) + 360) % 360;
}

/** Último punto de la lista a más de «minimo» metros de «actual» (para sacar la dirección). */
export function puntoAnterior(puntos: [number, number][], actual: [number, number], minimo = 80): [number, number] | null {
  for (let i = puntos.length - 1; i >= 0; i--) {
    if (metros(puntos[i]!, actual) >= minimo) return puntos[i]!;
  }
  return null;
}

/** Saltos mayores que esto (p. ej. al volver la señal tras horas) se muestran sin animar. */
const SALTO_SIN_ANIMAR_M = 30_000;

/**
 * Desliza el marcador hasta la nueva posición en «ms» milisegundos.
 * Devuelve una función que cancela la animación en curso.
 */
export function deslizar(marcador: google.maps.Marker, hacia: google.maps.LatLngLiteral, ms = 1500): () => void {
  const actual = marcador.getPosition();
  const reducir = typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
  if (!actual || reducir || metros([actual.lat(), actual.lng()], [hacia.lat, hacia.lng]) > SALTO_SIN_ANIMAR_M) {
    marcador.setPosition(hacia);
    return () => undefined;
  }
  const desde = { lat: actual.lat(), lng: actual.lng() };
  if (desde.lat === hacia.lat && desde.lng === hacia.lng) return () => undefined;
  const inicio = performance.now();
  let cuadro = 0;
  const paso = (t: number) => {
    const f = Math.min(1, (t - inicio) / ms);
    const e = f < 0.5 ? 2 * f * f : 1 - (-2 * f + 2) ** 2 / 2; // suave al empezar y al terminar
    marcador.setPosition({ lat: desde.lat + (hacia.lat - desde.lat) * e, lng: desde.lng + (hacia.lng - desde.lng) * e });
    if (f < 1) cuadro = requestAnimationFrame(paso);
  };
  cuadro = requestAnimationFrame(paso);
  return () => {
    cancelAnimationFrame(cuadro);
    marcador.setPosition(hacia);
  };
}
