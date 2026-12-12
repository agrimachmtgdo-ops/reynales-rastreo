/** Bloqueos de ruta (Misiones M3c): textos y cálculos sin base de datos. */

export const CAUSA_BLOQUEO: Record<string, string> = {
  social: 'Bloqueo social',
  clima: 'Clima o camino cerrado',
  frontera: 'Frontera o aduana cerrada',
  otro: 'Otra causa',
};
export const textoCausa = (causa: string | null | undefined) => CAUSA_BLOQUEO[causa ?? ''] ?? 'Bloqueo';

export interface Bloqueo {
  id: string;
  lugar: string;
  causa: string;
  nota: string | null;
  lat: number;
  lon: number;
  inicio: string;
  fin: string | null;
  cierre_nota?: string | null;
}

export interface CamionBloqueo {
  id: string;
  bloqueo_id: string;
  asignacion_id: string;
  desde: string;
  hasta: string | null;
  nota?: string | null;
}

/** Horas entre dos momentos (el fin abierto cuenta hasta ahora). */
export function horasEntre(desde: string, hasta: string | null, ahora = Date.now()): number {
  const fin = hasta ? Date.parse(hasta) : ahora;
  return Math.max(0, (fin - Date.parse(desde)) / 3_600_000);
}

/** «45 min», «3 h 20 min», «1 d 4 h». */
export function textoHoras(horas: number): string {
  const min = Math.round(horas * 60);
  if (min < 60) return `${min} min`;
  if (min < 24 * 60) {
    const h = Math.floor(min / 60);
    const m = min % 60;
    return m ? `${h} h ${m} min` : `${h} h`;
  }
  const d = Math.floor(min / 1440);
  const h = Math.round((min % 1440) / 60);
  return h ? `${d} d ${h} h` : `${d} d`;
}

/**
 * Lee coordenadas pegadas de Google Maps o del WhatsApp del chofer:
 * «-17.5, -67.5», «-17,5 -67,5» (coma decimal), o un enlace con «@-17.5,-67.5» o «q=-17.5,-67.5».
 */
export function leerCoordenadas(textoLibre: string | null | undefined): { lat: number; lon: number } | null {
  const t = (textoLibre ?? '').trim();
  if (!t) return null;
  const enlace = t.match(/[@=](-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)/);
  const conPunto = t.match(/^(-?\d{1,2}(?:\.\d+)?)\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)$/);
  const conComa = t.match(/^(-?\d{1,2}(?:,\d+)?)\s+(-?\d{1,3}(?:,\d+)?)$/);
  const m = enlace ?? conPunto ?? conComa;
  const par = m && m[1] && m[2] ? [m[1].replace(',', '.'), m[2].replace(',', '.')] : null;
  if (!par) return null;
  const lat = Number(par[0]);
  const lon = Number(par[1]);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
  return { lat, lon };
}

/** Texto local «AAAA-MM-DDTHH:MM» de un campo datetime-local (hora de Bolivia) → ISO con -04:00. */
export function isoBolivia(local: string | null | undefined): string | null {
  const v = (local ?? '').trim();
  return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) ? `${v}:00-04:00` : null;
}
