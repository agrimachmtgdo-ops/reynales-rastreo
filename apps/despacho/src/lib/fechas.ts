/**
 * Fechas visibles: siempre DD/MM/AAAA, en hora de Bolivia. Es el único formato de fecha para el operador; las cabeceras
 * de grillas y ejes de gráficos, donde cada columna es un día, pueden mostrar solo el día.
 */
export const ZONA_BOLIVIA = 'America/La_Paz';

/** «22/12/2026» a partir de «2026-12-22» (sin mover el día) o de un instante, en la zona dada. */
export function fechaBo(iso: string | null | undefined, zona = ZONA_BOLIVIA): string {
  if (!iso) return '—';
  const dia = /^\d{4}-\d{2}-\d{2}$/.test(iso) ? iso : new Intl.DateTimeFormat('en-CA', { timeZone: zona }).format(new Date(iso));
  return `${dia.slice(8, 10)}/${dia.slice(5, 7)}/${dia.slice(0, 4)}`;
}

/** «22/12/2026 14:05». */
export function fechaHoraBo(iso: string | null | undefined, zona = ZONA_BOLIVIA): string {
  if (!iso) return '—';
  const hora = new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: zona }).format(new Date(iso));
  return `${fechaBo(iso, zona)} ${hora}`;
}

const DIAS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const diaDe = (iso: string, zona: string) => {
  const [d, m, a] = fechaBo(iso, zona).split('/').map(Number);
  return DIAS[new Date(Date.UTC(a!, m! - 1, d!)).getUTCDay()]!;
};
/** «martes 22/12/2026». */
export const diaFechaBo = (iso: string, zona = ZONA_BOLIVIA) => `${diaDe(iso, zona)} ${fechaBo(iso, zona)}`;
/** «Mar 22/12/2026», para tarjetas y celdas. */
export function diaCortoBo(iso: string, zona = ZONA_BOLIVIA): string {
  const d = diaDe(iso, zona).slice(0, 3);
  return `${d.charAt(0).toUpperCase()}${d.slice(1)} ${fechaBo(iso, zona)}`;
}
