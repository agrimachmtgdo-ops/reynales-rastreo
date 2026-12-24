/** Confiabilidad de producción, calidad e inventarios: qué parte de los saldos está comprobada y qué falta revisar. */
export type NivelControl = 'informativo' | 'advertencia' | 'bloqueo';
export interface CasoControl { referencia: string; detalle: string; kg: number | null; desde: string | null; enlace: string }
export interface ControlPreventivo { clave: string; nombre: string; nivel: NivelControl; hoy: string; efecto: string; casos: number; kg: number | null; detalle: CasoControl[] }
export interface SiloConfiable {
  silo_id: string; silo: string; producto: string | null; capacidad_kg: number | null; teorico_kg: number; exceso_kg: number | null;
  contado_en: string | null; control: string | null; fisico_kg: number | null; libros_kg: number | null; diferencia_kg: number | null; diferencia_pct: number | null; dias: number | null;
}
export interface Confiabilidad {
  corte: string; silos: SiloConfiable[]; controles: ControlPreventivo[];
  sacos: { lotes: number; unidades: number; teorico_kg: number; lotes_contados: number; fisico_kg: number | null; contado_en: string | null; diferencia_kg: number | null };
  produccion: { calculada_kg: number; sin_comprobar_kg: number; periodo_calculada_kg: number | null; comprobada_kg: number | null };
  cobertura: { teorico_kg: number; verificado_kg: number; pendientes: number; pct: number | null };
}
export interface PartidaConteo {
  id: string; categoria: string; silo_id: string | null; lote_id: string | null; nombre: string; producto: string | null; ubicacion: string | null; unidades: number | null;
  contado_kg: number; metodo: string; responsable: string; nota: string | null; registrado_en: string; teorico_kg: number | null; diferencia_kg: number | null;
}
export interface ConteoCorte {
  conteo: { id: string; corte: string; estado: 'abierto' | 'cerrado' | 'anulado'; nota: string | null; cerrado_en: string | null } | null;
  anteriores: { id: string; corte: string; estado: string }[]; partidas: PartidaConteo[];
  silos: { id: string; nombre: string; detalle: string | null }[];
  lotes: { id: string; nombre: string; detalle: string | null; presentacion: string; estado: string; ubicacion: string | null }[];
  aparte: { situacion: 'cargado' | 'transito'; mision: string; kg: number }[];
}

export const NIVEL_CONTROL: Record<NivelControl, { texto: string; clase: string }> = {
  bloqueo: { texto: 'Bloqueo', clase: 'rojo' }, advertencia: { texto: 'Advertencia', clase: 'oro' }, informativo: { texto: 'Informativo', clase: '' },
};
export const CATEGORIA_CONTEO: Record<string, string> = {
  materia_prima: 'Materia prima', ingrediente: 'Ingrediente', granel: 'Harina a granel', sacos: 'Producto en sacos', big_bag: 'Big bags', descarte: 'Descarte', retenido: 'Retenido',
};
export const METODO_CONTEO: Record<string, string> = { balanza: 'Pesado en balanza', altura: 'Altura medida del silo', unidades: 'Unidades contadas', visual: 'Estimado a la vista' };

/** Cómo leer el control físico de un silo: nunca lo da por seguro si no hubo conteo. */
export function estadoFisico(s: Pick<SiloConfiable, 'teorico_kg' | 'contado_en' | 'control' | 'dias'>): { texto: string; clase: string } {
  if (!s.contado_en) return { texto: 'Nunca se contó', clase: 'rojo' };
  if (s.control === 'cierre') return Number(s.teorico_kg) > 0 ? { texto: 'Sin contar desde que quedó vacío', clase: 'oro' } : { texto: 'Declarado vacío', clase: '' };
  if (s.control === 'conteo por aprobar') return { texto: 'Conteo por revisar', clase: 'oro' };
  if (s.control === 'a la vista') return { texto: 'Estimado a la vista', clase: 'oro' };
  return Number(s.dias ?? 0) > 7 ? { texto: `Conteo de hace ${s.dias} días`, clase: 'oro' } : { texto: 'Contado', clase: 'verde' };
}

/** Porcentaje de existencias verificadas. Con algo pendiente no llega a 100. */
export function textoCobertura(c: Confiabilidad['cobertura']): string {
  if (c.pct == null) return 'Sin existencias';
  return `${Math.min(Number(c.pct), Number(c.pendientes) > 0 || Number(c.verificado_kg) < Number(c.teorico_kg) ? 99 : 100)} %`;
}

/** Lo que falta contar en un conteo abierto. */
export function porContar(v: ConteoCorte): { silos: ConteoCorte['silos']; lotes: ConteoCorte['lotes'] } {
  const hechos = new Set(v.partidas.map((p) => p.silo_id ?? p.lote_id));
  return { silos: v.silos.filter((s) => !hechos.has(s.id)), lotes: v.lotes.filter((l) => !hechos.has(l.id)) };
}
