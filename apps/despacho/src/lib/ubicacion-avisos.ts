// Ayudas del formulario de Ubicaciones: leer coordenadas de un enlace de Google Maps,
// radio sugerido por tipo y avisos (punto fuera del país elegido, geocercas que se cruzan).
import CONTORNOS from './contorno-paises.json';

/** Radio de geocerca sugerido según el tipo de ubicación (metros). */
export const RADIO_POR_TIPO: Record<string, number> = {
  fabrica: 800,
  frontera: 1500,
  destino: 3000,
  punto_ruta: 2000,
};

export const NOMBRE_PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile' };

const enRango = (lat: number, lon: number) => Math.abs(lat) <= 90 && Math.abs(lon) <= 180;

/**
 * Coordenadas [lat, lon] dentro de un texto: enlace de Google Maps (…/@lat,lon,…, ?q=lat,lon,
 * !3dlat!4dlon, ll=lat,lon) o dos números «lat, lon». null si no hay.
 */
export function coordenadasDeTexto(texto: string): [number, number] | null {
  const t = decodeURIComponent(texto.trim()).replace(/\+/g, ' ');
  const num = '(-?\\d{1,3}(?:\\.\\d+)?)';
  const patrones = [
    new RegExp(`!3d${num}!4d${num}`), // lugar exacto (tiene prioridad sobre la vista del mapa)
    new RegExp(`[?&](?:q|query|ll|destination|center)=(?:loc:)?\\s*${num}\\s*,\\s*${num}`),
    new RegExp(`@${num},${num}`),
    new RegExp(`^${num}\\s*[,; ]\\s*${num}$`),
  ];
  for (const p of patrones) {
    const m = t.match(p);
    if (m) {
      const lat = Number(m[1]);
      const lon = Number(m[2]);
      if (enRango(lat, lon)) return [lat, lon];
    }
  }
  return null;
}

/** Enlaces cortos de Google Maps que hay que abrir para conocer la ubicación. */
export function esEnlaceCorto(texto: string): boolean {
  try {
    const u = new URL(texto.trim());
    return ['maps.app.goo.gl', 'goo.gl'].includes(u.hostname);
  } catch {
    return false;
  }
}

/** Distancia aproximada en metros entre dos puntos [lat, lon]. */
export function distanciaM(a: [number, number], b: [number, number]): number {
  const rad = Math.PI / 180;
  const dLat = (b[0] - a[0]) * rad;
  const dLon = (b[1] - a[1]) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(h));
}

type Anillo = [number, number][]; // [lon, lat]
const contornos = CONTORNOS as unknown as Record<string, Anillo[]>;

function dentro(lon: number, lat: number, anillo: Anillo): boolean {
  let adentro = false;
  for (let i = 0, j = anillo.length - 1; i < anillo.length; j = i++) {
    const [xi, yi] = anillo[i]!;
    const [xj, yj] = anillo[j]!;
    if (yi > lat !== yj > lat && lon < ((xj - xi) * (lat - yi)) / (yj - yi) + xi) adentro = !adentro;
  }
  return adentro;
}

/** Distancia (m) del punto al borde del país; 0 si está dentro. null si el país no tiene contorno. */
export function distanciaAlPais(lat: number, lon: number, pais: string): number | null {
  const anillos = contornos[pais];
  if (!anillos) return null;
  if (anillos.some((a) => dentro(lon, lat, a))) return 0;
  let minimo = Infinity;
  const kx = Math.cos((lat * Math.PI) / 180);
  for (const a of anillos) {
    for (let i = 0; i < a.length - 1; i++) {
      const [x1, y1] = a[i]!;
      const [x2, y2] = a[i + 1]!;
      // Proyección del punto sobre el segmento (en grados, corrigiendo la longitud por la latitud).
      const dx = (x2 - x1) * kx;
      const dy = y2 - y1;
      const px = (lon - x1) * kx;
      const py = lat - y1;
      const largo = dx * dx + dy * dy;
      const f = largo > 0 ? Math.max(0, Math.min(1, (px * dx + py * dy) / largo)) : 0;
      const cx = x1 + (f * dx) / (kx || 1);
      const cy = y1 + f * dy;
      minimo = Math.min(minimo, distanciaM([lat, lon], [cy, cx]));
    }
  }
  return minimo;
}

/** Tolerancia junto a la frontera: el contorno es aproximado y los pasos fronterizos están en el límite. */
export const TOLERANCIA_FRONTERA_M = 10_000;

/** País (de los conocidos) que contiene el punto, si no es el elegido. */
export function paisDelPunto(lat: number, lon: number): string | null {
  for (const [codigo, anillos] of Object.entries(contornos)) {
    if (anillos.some((a) => dentro(lon, lat, a))) return codigo;
  }
  return null;
}

export interface UbicacionCercana {
  id: string;
  nombre: string;
  lat: number;
  lon: number;
  radio_m: number;
}

/** Ubicaciones cuya geocerca se cruza con la nueva (círculos que se tocan). */
export function geocercasQueSeCruzan(punto: [number, number], radio: number, otras: UbicacionCercana[]) {
  return otras
    .map((o) => ({ ...o, distancia: distanciaM(punto, [o.lat, o.lon]) }))
    .filter((o) => o.distancia < radio + o.radio_m)
    .sort((a, b) => a.distancia - b.distancia);
}
