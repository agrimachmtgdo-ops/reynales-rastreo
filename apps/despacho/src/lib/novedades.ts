/** R3a: quién responde por una novedad de entrega o de recepción en el transbordo. Sin dependencias en tiempo de ejecución. */
import type { Responsable } from './evaluacion';

export type OrigenNovedad = 'entrega' | 'transbordo';

export const NOMBRE_RESPONSABLE_NOVEDAD: Record<Responsable, string> = {
  transportista: 'Transportista', fabrica: 'Fábrica', cliente: 'Cliente', por_determinar: 'Por determinar',
};
export const AYUDA_RESPONSABLE_NOVEDAD: Record<Responsable, string> = {
  transportista: 'Resta en su puntaje (faltante atribuible).',
  fabrica: 'Va al control de calidad de fábrica; no resta al transportista.',
  cliente: 'Lo causó el cliente (descarga, almacén); no resta al transportista.',
  por_determinar: 'No cuenta contra nadie mientras se averigua.',
};
export const RESPONSABLES: Responsable[] = ['transportista', 'fabrica', 'cliente', 'por_determinar'];

export interface NovedadEntrega {
  origen: OrigenNovedad;
  asignacion_id: string;
  mision_id: string;
  mision_codigo: string;
  cliente: string;
  tramo: number;
  placa: string | null;
  transportista_id: string;
  transportista: string;
  novedad: string;
  nota: string | null;
  kg_esperados: number | null;
  kg_recibidos: number | null;
  faltante_pct: number | null;
  precinto_estado: string | null;
  registrada_en: string;
  sugerido: Responsable | null;
  responsable: Responsable | null;
  motivo: string | null;
  confirmado_por: string | null;
  confirmado_en: string | null;
  cuenta: Responsable | null;
}

/** Razón de la sugerencia, en palabras. */
export function razonSugerencia(n: Pick<NovedadEntrega, 'novedad' | 'precinto_estado' | 'faltante_pct' | 'sugerido'>): string {
  if (n.precinto_estado === 'roto') return 'Precinto roto';
  if (n.precinto_estado === 'no_coincide') return 'El precinto no coincide';
  if (n.novedad === 'dano') return 'Daño en la carga';
  if (n.novedad === 'humedad') return 'Humedad (origen en la carga)';
  if (n.sugerido === 'transportista' && n.faltante_pct != null) return `Faltante de ${n.faltante_pct.toLocaleString('es-BO')} %, sobre la tolerancia`;
  if (n.novedad === 'faltante') return 'Faltante dentro de la tolerancia';
  return 'Otra novedad';
}
