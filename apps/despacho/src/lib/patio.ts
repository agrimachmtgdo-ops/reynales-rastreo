/** Patio de almacén (Fase A1): llegada a fábrica, tiempo en planta y semáforo. */

/** Umbrales por defecto del semáforo, en minutos (configurables en la base). */
export const ESPERA_AMARILLA_MIN = 120;
export const ESPERA_ROJA_MIN = 240;

export type Semaforo = 'verde' | 'amarillo' | 'rojo';

export function semaforo(minutos: number, amarilla = ESPERA_AMARILLA_MIN, roja = ESPERA_ROJA_MIN): Semaforo {
  return minutos >= roja ? 'rojo' : minutos >= amarilla ? 'amarillo' : 'verde';
}

/** Minutos entre dos instantes (o hasta ahora), nunca negativos. */
export function minutosEntre(desde: string, hasta: string | number = Date.now()): number {
  const fin = typeof hasta === 'number' ? hasta : Date.parse(hasta);
  return Math.max(0, Math.floor((fin - Date.parse(desde)) / 60_000));
}

/** «45 min», «2 h 05», «1 d 3 h». */
export function formatoEspera(minutos: number): string {
  if (minutos < 60) return `${minutos} min`;
  const h = Math.floor(minutos / 60);
  if (h >= 24) return `${Math.floor(h / 24)} d ${h % 24} h`;
  return `${h} h ${String(minutos % 60).padStart(2, '0')}`;
}

/**
 * Hora en que el camión llegó a fábrica: la registrada, o si nadie la marcó, la primera señal de
 * que ya estaba en planta (inspección o inicio de carga). null = todavía no llegó.
 */
export function llegadaEfectiva(c: { llegada_fabrica: string | null; inicio_carga?: string | null }, inspecciones: string[] = []): { hora: string; registrada: boolean } | null {
  if (c.llegada_fabrica) return { hora: c.llegada_fabrica, registrada: true };
  const señales = [c.inicio_carga, ...inspecciones].filter((x): x is string => !!x).sort();
  return señales.length ? { hora: señales[0]!, registrada: false } : null;
}

/** Hora (HH:MM) en Bolivia. */
export const horaBo = (iso: string) =>
  new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });

/** Fecha (AAAA-MM-DD) en Bolivia de un instante. */
export const diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
