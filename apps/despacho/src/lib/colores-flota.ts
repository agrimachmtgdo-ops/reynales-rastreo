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
