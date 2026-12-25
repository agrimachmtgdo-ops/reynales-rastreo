/** Rechazo y reproceso de producto terminado: decisiones de Calidad con responsable, evidencia, cantidad y ubicación. */
export interface PasoCaso { accion: string; detalle: Record<string, unknown>; usuario: string | null; en: string }
export interface CasoCalidad {
  id: string; tipo: 'rechazo' | 'reproceso'; lote_id: string; lote: string; separado_de: string | null; separado_de_id: string | null;
  kg: number; unidades: number | null; ubicacion: string; motivo: string; evidencias: string[]; responsable: string | null; abierto_por: string | null; abierto_en: string;
  exige_analisis: boolean; resultado: 'recuperado' | 'rechazado' | null; kg_resultado: number | null; diferencia_kg: number | null; nota_cierre: string | null; evidencias_cierre: string[];
  cerrado_por: string | null; cerrado_en: string | null; historial: PasoCaso[];
}
export interface AlcanceLote {
  lotes: { id: string; codigo: string; estado: string; saldo_kg: number; propio: boolean }[];
  salidas: { lote: string; mision: string; etapa: string; en_planta: boolean; kg: number; fecha: string | null }[];
  ventas: { lote: string; nota: string | number; kg: number }[];
  responsables: { id: string; nombre: string }[];
}

const kg = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;

/** Situación del caso en una frase. */
export function situacionCaso(c: Pick<CasoCalidad, 'tipo' | 'resultado' | 'cerrado_en'>): { texto: string; clase: string } {
  if (c.tipo === 'rechazo') return { texto: 'Rechazado', clase: 'pendiente' };
  if (!c.cerrado_en) return { texto: 'En reproceso', clase: 'alerta' };
  return c.resultado === 'recuperado' ? { texto: 'Reproceso terminado', clase: 'ok' } : { texto: 'Reproceso sin recuperar', clase: 'pendiente' };
}

/** La diferencia de peso nunca se llama merma: queda por investigar. */
export function textoDiferencia(c: Pick<CasoCalidad, 'diferencia_kg'>): string | null {
  const d = c.diferencia_kg == null ? null : Number(c.diferencia_kg);
  if (d == null) return null;
  return d === 0 ? 'Sin diferencia de peso' : `Diferencia de ${d < 0 ? '−' : '+'}${kg(Math.abs(d))}, por investigar`;
}

/** Avisa lo que ya salió o está cargado: el cambio de estado no lo detiene solo. */
export function avisoAlcance(a: AlcanceLote): string[] {
  const suma = (f: (x: AlcanceLote['salidas'][number]) => boolean) => a.salidas.filter(f).reduce((s, x) => s + Number(x.kg), 0);
  const patio = suma((x) => x.en_planta), fuera = suma((x) => !x.en_planta), ventas = a.ventas.reduce((s, x) => s + Number(x.kg), 0);
  return [
    patio > 0 ? `${kg(patio)} están cargados en un camión que no salió: avise a Almacén y Portería.` : '',
    fuera > 0 ? `${kg(fuera)} ya salieron en camión.` : '',
    ventas > 0 ? `${kg(ventas)} se entregaron en ventas locales.` : '',
  ].filter(Boolean);
}
