/** Almacenes · Inventario físico: textos de apertura y comparación por sector. Funciones puras. */
export interface PendienteCorte { orden: number; clase: string; documento: string | null; desde: string | null; ruta: string }
export interface DetalleSector { id: string; lote_id: string; codigo: string; producto: string; nave: string | null; sector: string | null; completos: number; parciales: number[]; unidades: number; kg: number; metodo: string; responsable: string; registrado_en: string }
export interface SectorComparado { nave: string | null; sector: string | null; contado_unidades: number | null; contado_kg: number | null; libro_unidades: number | null; libro_kg: number | null }
export interface LoteComparado {
  lote_id: string; codigo: string; producto: string; contado_unidades: number | null; libro_unidades: number; diferencia_unidades: number | null; contado_kg: number | null; libro_kg: number; diferencia_kg: number | null;
  reconteo_unidades: number | null; reconteo_kg: number | null; sectores: SectorComparado[];
}
export interface ConteoPorSector { ve_libros: boolean; detalle: DetalleSector[]; comparacion: LoteComparado[] }

/** La apertura guarda el alcance, quién cuenta y qué se decidió con lo pendiente, en la nota del conteo (300 letras). */
export function notaApertura(x: { alcance: string; contadores: string; pendientes: number; tratamiento: string }): { nota: string } | { error: string; campo: string } {
  const t = (s: string) => s.replace(/\s+/g, ' ').trim();
  if (t(x.alcance).length < 3) return { error: 'Escriba qué se va a contar.', campo: 'alcance' };
  if (t(x.contadores).length < 3) return { error: 'Escriba quiénes cuentan.', campo: 'contadores' };
  if (x.pendientes > 0 && t(x.tratamiento).length < 5) return { error: 'Hay operaciones en curso: escriba qué se hará con ellas.', campo: 'tratamiento' };
  const nota = [`Alcance: ${t(x.alcance)}`, `Cuentan: ${t(x.contadores)}`, x.pendientes > 0 ? `En curso (${x.pendientes}): ${t(x.tratamiento)}` : 'Sin operaciones en curso'].join('. ');
  return nota.length > 300 ? { error: 'Es demasiado largo: abrevie los textos.', campo: 'tratamiento' } : { nota };
}

/** Qué dice la diferencia de un lote. Un lugar comprobado vacío es un cero contado; lo que nadie contó no es cero ni prueba un faltante. */
export function resultadoLote(c: LoteComparado): { texto: string; clase: 'verde' | 'oro' | '' } {
  if (c.contado_kg == null) return { texto: 'Sin peso', clase: 'oro' };
  const du = c.diferencia_unidades ?? 0, dk = c.diferencia_kg ?? 0;
  if (du === 0 && Math.abs(dk) <= 0.05) return { texto: 'Coincide', clase: 'verde' };
  if ((du < 0 || dk < 0) && c.sectores.some((x) => x.contado_unidades == null && (x.libro_unidades ?? 0) > 0)) return { texto: 'Conteo incompleto', clase: 'oro' };
  return { texto: du === 0 ? 'Diferencia de peso' : 'Diferencia de envases', clase: 'oro' };
}
/** El lote coincide en total, pero está en otro sector. */
export const cambioDeLugar = (c: LoteComparado) => c.sectores.some((s) => s.sector != null) && c.diferencia_unidades === 0
  && c.sectores.some((s) => (s.contado_unidades ?? 0) !== (s.libro_unidades ?? 0));
