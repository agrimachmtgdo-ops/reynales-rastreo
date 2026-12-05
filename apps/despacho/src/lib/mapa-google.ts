/** Clave del mapa de Google (navegador, limitada al dominio del panel). Vacía = se usa OpenStreetMap. */
export const CLAVE_MAPA_GOOGLE = process.env.NEXT_PUBLIC_GOOGLE_MAPS_KEY ?? '';

/** Ruta de referencia de una misión y avance de cada camión (función ruta_mision de la base de datos). */
export interface RutaDeMision {
  id: string;
  nombre: string;
  perfil: string;
  trazado_vencido: boolean;
  distancia_km: number;
  duracion_min: number;
  /**
   * directa: ruta aprobada del mismo origen y destino; aproximada: sus extremos están a menos de 30 km;
   * encadenada: dos rutas aprobadas unidas en una ubicación (el id no existe en la tabla de rutas).
   */
  tipo?: 'directa' | 'aproximada' | 'encadenada';
  /** Rutas aprobadas que la forman, en orden. */
  partes?: string[];
  /** [[lon, lat]] (GeoJSON). */
  coordenadas: [number, number][] | null;
}
export interface AvanceCamion {
  asignacion_id: string;
  ruta_id: string | null;
  recorrido_km: number | null;
  restante_km: number | null;
  avance_pct: number | null;
  fuera_ruta_km: number | null;
}
export interface RutaMision {
  rutas: RutaDeMision[];
  avance: AvanceCamion[];
}

/** Más de esta distancia a la ruta aprobada se muestra como aviso (solo informativo). */
export const KM_FUERA_DE_RUTA = 3;

/**
 * Parte del recorrido GPS (función recorrido_por_tramos). Puntos [lat, lon].
 * «ruta»: iba por la ruta aprobada y se dibuja sobre ella; «gps»: con los puntos GPS;
 * «hueco»: sin datos (se dibuja punteado).
 */
export interface TramoRecorrido {
  tipo: 'ruta' | 'gps' | 'hueco';
  puntos: [number, number][];
}

/** Recorrido de las últimas 2 h de un camión en curso (función estelas_en_vivo). Puntos [lat, lon]. */
export interface EstelaCamion {
  asignacion_id: string;
  puntos: [number, number][];
  /** Lo mismo, en tramos (si la base ya tiene la función nueva). */
  tramos?: TramoRecorrido[];
}
