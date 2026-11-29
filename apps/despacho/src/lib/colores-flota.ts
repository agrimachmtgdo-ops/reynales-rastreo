// Colores de los camiones en los mapas (Leaflet y Google), sin depender de ninguna librería de mapas.
import { MARCA } from '@reynales/shared';
import { estaDetenido, minutosSinSenal, type AsignacionEnVivo } from './tipos';

export const AZUL = '#1d4f80';
/** Color propio para «Detenido» (en ruta pero sin moverse). */
export const MORADO_DETENIDO = '#7d3c98';
export const GRIS_SIN_SENAL = '#8a8a8a';
export const CAFE_POR_INICIAR = '#c9b79c';
/** Un color por camión en el detalle de misión. */
export const COLORES_RECORRIDO = [MARCA.cafe, '#1d4f80', '#8e44ad', '#d35400', '#16a085'];

export function colorCamion(a: AsignacionEnVivo, minDetenido: number): string {
  if (a.emergencia_en) return MARCA.rojo;
  if (a.etapa === 'programado') return CAFE_POR_INICIAR;
  if (a.etapa === 'entregado' || a.etapa === 'cancelado') return MARCA.verdeOscuro;
  const min = minutosSinSenal(a.ultima_senal);
  if (min === null || min > 30) return GRIS_SIN_SENAL;
  if (estaDetenido(a, Date.now(), minDetenido)) return MORADO_DETENIDO;
  if (a.etapa === 'en_frontera') return MARCA.dorado;
  if (a.etapa === 'cruzo_frontera') return AZUL;
  return MARCA.verde;
}

export const LEYENDA_FLOTA = [
  { c: MARCA.verde, t: 'En ruta' },
  { c: MARCA.dorado, t: 'En frontera' },
  { c: AZUL, t: 'Cruzó la frontera' },
  { c: MORADO_DETENIDO, t: 'Detenido' },
  { c: GRIS_SIN_SENAL, t: 'Sin señal +30 min' },
  { c: CAFE_POR_INICIAR, t: 'Por iniciar' },
  { c: MARCA.rojo, t: 'Emergencia' },
];

/** Distancia aproximada en metros entre dos puntos [lat, lon] (suficiente para agrupar). */
export function metros(a: [number, number], b: [number, number]) {
  const rad = Math.PI / 180;
  const x = (b[1] - a[1]) * rad * Math.cos(((a[0] + b[0]) / 2) * rad);
  const y = (b[0] - a[0]) * rad;
  return Math.sqrt(x * x + y * y) * 6_371_000;
}

/** Camiones a menos de esta distancia se muestran juntos (si no, un marcador tapa al otro). */
const RADIO_GRUPO_M = 500;

export interface GrupoCamiones {
  centro: [number, number];
  camiones: AsignacionEnVivo[];
}

/** Agrupa los camiones con posición que están casi en el mismo lugar. */
export function agrupar(lista: AsignacionEnVivo[]): GrupoCamiones[] {
  const grupos: GrupoCamiones[] = [];
  for (const a of lista) {
    if (a.ultima_lat === null || a.ultima_lon === null) continue;
    const p: [number, number] = [a.ultima_lat, a.ultima_lon];
    const g = grupos.find((x) => metros(x.centro, p) <= RADIO_GRUPO_M);
    if (g) {
      g.camiones.push(a);
      const n = g.camiones.length;
      g.centro = [(g.centro[0] * (n - 1) + p[0]) / n, (g.centro[1] * (n - 1) + p[1]) / n];
    } else {
      grupos.push({ centro: p, camiones: [a] });
    }
  }
  return grupos;
}
