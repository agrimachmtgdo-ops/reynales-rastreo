import type { Etapa } from '@reynales/shared';

/** Resumen del viaje que devuelven activar_invitacion, mi_viaje y aceptar_politica. */
export interface Viaje {
  asignacion_id: string;
  mision_codigo: string;
  etapa: Etapa;
  origen: string;
  destino: string;
  destino_pais: 'BO' | 'PE' | 'CL';
  /** Tramo del viaje (1 = desde fábrica). Servidor con transbordo (2026-12). */
  tramo?: number;
  /** true si este camión termina en un transbordo y no en el destino final. */
  transbordo?: boolean;
  placa: string;
  conductor: string;
  telefono_coordinador: string | null;
  requiere_consentimiento: boolean;
  /** resumen: frases que se muestran antes del texto (desde la política v2; null en la v1). */
  politica: { version: string; texto: string; resumen?: string[] | null } | null;
  /** A dónde lleva «Cómo llegar» (servidor con la entrega A3). Sin coordenadas: se busca el texto en Google Maps. */
  llegar?: { lat: number | null; lon: number | null; texto: string } | null;
  /** Distancia a la que se avisa «Está llegando» (metros). */
  llegada_m?: number;
  /** M3a: hora en que el chofer marcó (o el GPS registró) la llegada al transbordo. */
  llegada_transbordo?: string | null;
}
