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

/** Recorrido de las últimas 2 h de un camión en curso (función estelas_en_vivo). Puntos [lat, lon]. */
export interface EstelaCamion {
  asignacion_id: string;
  puntos: [number, number][];
}
