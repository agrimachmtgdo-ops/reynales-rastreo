// Colores de los camiones en los mapas (Leaflet y Google), sin depender de ninguna librería de mapas.
import { MARCA } from '@reynales/shared';
import { estaDetenido, minutosSinSenal, type AsignacionEnVivo } from './tipos';

/**
 * «Cruzó la frontera»: verde azulado oscuro. Antes era azul (#1d4f80) y se confundía con el azul de las rutas de Google
 * (#1a73e8 / #0b57d0). Revisión 12-dic-2026.
 */
export const AZUL = '#0f6e6e';
/** Color propio para «Detenido» (en ruta pero sin moverse). */
export const MORADO_DETENIDO = '#7d3c98';
export const GRIS_SIN_SENAL = '#8a8a8a';
export const CAFE_POR_INICIAR = '#c9b79c';
/** Un color por camión en el detalle de misión. */
export const COLORES_RECORRIDO = [MARCA.cafe, '#1d4f80', '#8e44ad', '#d35400', '#16a085'];

/** Estado del camión en el mapa (una entrada de la leyenda por estado). */
export type EstadoMapa = 'en_ruta' | 'en_frontera' | 'cruzo_frontera' | 'detenido' | 'sin_senal' | 'programado' | 'emergencia' | 'cerrado';

export function estadoMapa(a: AsignacionEnVivo, minDetenido: number, ahora = Date.now()): EstadoMapa {
  if (a.emergencia_en) return 'emergencia';
  if (a.etapa === 'programado') return 'programado';
  if (a.etapa === 'entregado' || a.etapa === 'cancelado') return 'cerrado';
  const min = minutosSinSenal(a.ultima_senal, ahora);
  if (min === null || min > 30) return 'sin_senal';
  if (estaDetenido(a, ahora, minDetenido)) return 'detenido';
  if (a.etapa === 'en_frontera') return 'en_frontera';
  if (a.etapa === 'cruzo_frontera') return 'cruzo_frontera';
  return 'en_ruta';
}

const COLOR_ESTADO: Record<EstadoMapa, string> = {
  emergencia: MARCA.rojo, programado: CAFE_POR_INICIAR, cerrado: MARCA.verdeOscuro, sin_senal: GRIS_SIN_SENAL,
  detenido: MORADO_DETENIDO, en_frontera: MARCA.dorado, cruzo_frontera: AZUL, en_ruta: MARCA.verde,
};

export function colorCamion(a: AsignacionEnVivo, minDetenido: number): string {
  return COLOR_ESTADO[estadoMapa(a, minDetenido)];
}

export const LEYENDA_FLOTA: { c: string; t: string; e: EstadoMapa }[] = [
  { c: MARCA.verde, t: 'En ruta', e: 'en_ruta' },
  { c: MARCA.dorado, t: 'En frontera', e: 'en_frontera' },
  { c: AZUL, t: 'Cruzó la frontera', e: 'cruzo_frontera' },
  { c: MORADO_DETENIDO, t: 'Detenido', e: 'detenido' },
  { c: GRIS_SIN_SENAL, t: 'Sin señal +30 min', e: 'sin_senal' },
  { c: CAFE_POR_INICIAR, t: 'Por iniciar', e: 'programado' },
  { c: MARCA.rojo, t: 'Emergencia', e: 'emergencia' },
];

/** Solo los estados que hay en el mapa ahora (la leyenda del tablero no muestra lo que no está). */
export function leyendaPresente(lista: AsignacionEnVivo[], minDetenido: number, ahora = Date.now()) {
  const presentes = new Set(lista.filter((a) => a.ultima_lat !== null && a.ultima_lon !== null).map((a) => estadoMapa(a, minDetenido, ahora)));
  return LEYENDA_FLOTA.filter((i) => presentes.has(i.e));
}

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
