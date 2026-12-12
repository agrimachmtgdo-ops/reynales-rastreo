/** Conteo en el transbordo (ola 2, entrega 1): tipos y cálculos compartidos. */
import type { Novedad } from './entrega';

/** Lo que el operador recibió de un camión del tramo anterior. */
export interface Recepcion {
  asignacion_id: string;
  presentacion: string | null;
  unidades: number | null;
  kg_recibidos: number;
  kg_esperados: number | null;
  novedad: Novedad;
  nota: string | null;
  fotos: string[];
  registrada_en: string;
  operador?: string | null;
  enlaces?: (string | null)[];
  /** M3a: precinto al llegar, ticket de balanza (granel), quién registró y la respuesta del chofer. */
  precinto_estado?: string | null;
  precinto_leido?: string | null;
  precinto_foto?: string | null;
  ticket_balanza?: string | null;
  ticket_foto?: string | null;
  origen?: 'operador' | 'despacho' | null;
  conforme_chofer?: boolean | null;
  conforme_nota?: string | null;
  enlace_precinto?: string | null;
  enlace_ticket?: string | null;
}

/** Lo que el operador cargó en un camión suyo. */
export interface Conteo {
  asignacion_id: string;
  presentacion: string | null;
  unidades: number | null;
  kg: number;
  fotos: string[];
  actualizado_en: string;
  operador?: string | null;
  enlaces?: (string | null)[];
}

/** Lote que llegó al transbordo (suma de los camiones del tramo anterior). */
export interface LoteDisponible {
  producto_id: string;
  producto: string;
  lote: string;
  fecha_produccion: string | null;
  presentacion: string;
  unidades: number | null;
  kg: number;
}

export interface LoteCamionTransbordo {
  producto_id: string;
  producto: string;
  lote: string;
  presentacion: string;
  unidades: number | null;
  kg: number;
}

/** Respuesta de operador_conteos(): todo lo que necesita la pantalla del operador. */
export interface VistaConteos {
  tolerancia_pct: number;
  recepciones: Record<string, Omit<Recepcion, 'asignacion_id' | 'fotos' | 'kg_recibidos'> & { kg: number }>;
  esperado: Record<string, { presentacion: string | null; unidades: number | null; kg: number | null; estimado: boolean } | null>;
  conteos: Record<string, { presentacion: string | null; unidades: number | null; kg: number; registrado_en: string }>;
  lotes_disponibles: LoteDisponible[];
  lotes_camion: Record<string, LoteCamionTransbordo[]>;
}

/** Diferencia en % (negativa = falta) o null si no hay base de comparación. */
export function diferenciaPct(kg: number | null | undefined, base: number | null | undefined): number | null {
  if (kg == null || base == null || Number(base) <= 0) return null;
  return ((Number(kg) - Number(base)) / Number(base)) * 100;
}

/** Unidades de cada lote ya repartidas a otros camiones del mismo tramo. */
export function unidadesRepartidas(lotes: Record<string, LoteCamionTransbordo[]>, excepto: string): Map<string, { unidades: number; kg: number }> {
  const out = new Map<string, { unidades: number; kg: number }>();
  for (const [camion, lista] of Object.entries(lotes)) {
    if (camion === excepto) continue;
    for (const l of lista) {
      const k = `${l.producto_id}|${l.lote}`;
      const prev = out.get(k) ?? { unidades: 0, kg: 0 };
      out.set(k, { unidades: prev.unidades + (l.unidades ?? 0), kg: prev.kg + Number(l.kg) });
    }
  }
  return out;
}
