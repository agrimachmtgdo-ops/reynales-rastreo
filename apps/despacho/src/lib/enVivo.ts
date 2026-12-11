/**
 * Detalle de misión en vivo: qué cambios de un camión merecen volver a cargar la página (unas 30 consultas)
 * y cuáles son solo telemetría (posición, velocidad, estado del teléfono) que se dibuja en el mapa sin recargar.
 */

/** Columnas de asignaciones que cambian con cada posición o reporte del teléfono. */
const TELEMETRIA = /^(ultima_|tel_)/;
const IGNORADAS = new Set(['actualizado_en']);

export type Fila = Record<string, unknown>;

/** Columnas que cambiaron entre dos versiones de la fila (las dos que da el tiempo real). */
export function columnasCambiadas(previa: Fila, nueva: Fila): string[] {
  const claves = new Set([...Object.keys(previa), ...Object.keys(nueva)]);
  return [...claves].filter((k) => JSON.stringify(previa[k] ?? null) !== JSON.stringify(nueva[k] ?? null));
}

/**
 * ¿Hay que recargar la página por este cambio del camión?
 * - Sin versión previa conocida (primer aviso de ese camión): solo si cambió la etapa respecto de la que mostró la página.
 * - Con versión previa: si cambió algo que no sea telemetría (etapa, emergencia, demora, desvío, balanza, precinto…).
 */
export function cambioImportante(previa: Fila | undefined, nueva: Fila, etapaMostrada: string | undefined): boolean {
  if (!previa) return etapaMostrada !== undefined && nueva.etapa !== undefined && nueva.etapa !== etapaMostrada;
  return columnasCambiadas(previa, nueva).some((k) => !TELEMETRIA.test(k) && !IGNORADAS.has(k));
}

export interface PosicionViva {
  id: string;
  lat: number;
  lon: number;
  velocidad: number | null;
  senal: string | null;
}

/** Posición del camión en la fila del tiempo real (null si no tiene). */
export function posicionDe(fila: Fila): PosicionViva | null {
  const lat = fila.ultima_lat, lon = fila.ultima_lon;
  if (typeof fila.id !== 'string' || typeof lat !== 'number' || typeof lon !== 'number') return null;
  return {
    id: fila.id, lat, lon,
    velocidad: typeof fila.ultima_velocidad_kmh === 'number' ? fila.ultima_velocidad_kmh : null,
    senal: typeof fila.ultima_senal === 'string' ? fila.ultima_senal : null,
  };
}

/** Une a los camiones de la página las posiciones llegadas después (solo si son más recientes). */
export function conPosicionesVivas<T extends { id: string; ultima_lat: number | null; ultima_lon: number | null; ultima_senal: string | null; ultima_velocidad_kmh: number | null }>(
  camiones: T[], vivas: Record<string, PosicionViva>,
): T[] {
  return camiones.map((c) => {
    const v = vivas[c.id];
    if (!v || (c.ultima_senal && v.senal && Date.parse(v.senal) <= Date.parse(c.ultima_senal))) return c;
    return { ...c, ultima_lat: v.lat, ultima_lon: v.lon, ultima_senal: v.senal ?? c.ultima_senal, ultima_velocidad_kmh: v.velocidad };
  });
}

/** Nombre del aviso del navegador con el que el refresco en vivo pasa una posición al mapa. */
export const EVENTO_POSICION = 'reynales:posicion-camion';
