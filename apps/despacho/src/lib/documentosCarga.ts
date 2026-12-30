/** Documentos que un pedido de exportación necesita antes de cargar (los exige la base; aquí solo se muestran, sin importes). */
export type FaltaCarga = 'contrato' | 'anticipo';

export interface DocumentosCamion { faltan: FaltaCarga[]; autorizado: boolean }

type Cliente = { rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: unknown }> };

const NOMBRE: Record<FaltaCarga, string> = { contrato: 'el contrato firmado', anticipo: 'el anticipo' };

const soloFaltas = (v: unknown): FaltaCarga[] => (Array.isArray(v) ? v.filter((x): x is FaltaCarga => x === 'contrato' || x === 'anticipo') : []);

/** «el contrato firmado y el anticipo»; vacío si no falta nada. */
export const textoFaltaCarga = (faltan: FaltaCarga[]): string => faltan.map((f) => NOMBRE[f]).join(' y ');

/** «Falta contrato y anticipo», para una etiqueta corta. */
export const etiquetaFaltaCarga = (faltan: FaltaCarga[]): string => `Falta ${faltan.join(' y ')}`;

/** Lo que le falta a cada pedido; los que no tienen nada pendiente no aparecen. Sin la migración, ninguno. */
export async function leerFaltaCarga(supabase: Cliente, ids: string[]): Promise<Map<string, FaltaCarga[]>> {
  const r = new Map<string, FaltaCarga[]>();
  // De a 500: la base entrega hasta 1.000 filas por consulta y cortaría la lista sin avisar.
  for (let i = 0; i < ids.length; i += 500) {
    const { data, error } = await supabase.rpc('pedidos_faltan_carga', { p_pedidos: ids.slice(i, i + 500) });
    if (error || !Array.isArray(data)) return new Map();
    for (const x of data as { pedido_id: string; faltan: unknown }[]) r.set(x.pedido_id, soloFaltas(x.faltan));
  }
  return r;
}

/** Estado de un camión a partir de lo que devuelve la base (camion_documentos_carga o el control de salida). */
export function documentosCamion(j: unknown): DocumentosCamion {
  const o = (j ?? {}) as { documentos_faltan?: unknown; documentos_autorizado?: unknown };
  return { faltan: soloFaltas(o.documentos_faltan), autorizado: o.documentos_autorizado === true };
}

/** Mensaje al aprobar una proforma: qué pasó con su pedido. */
export function mensajePedidoAlAprobar(r: { error: string | null; varios: boolean; exportacion: boolean; pendientes: FaltaCarga[] }): string {
  if (r.error) return ` El pedido no se generó: ${r.error} Corríjalo y use «Generar pedido».`;
  const hecho = r.varios ? ' Se generaron sus pedidos.' : ' Se generó su pedido.';
  return r.exportacion && r.pendientes.length ? `${hecho} Antes de cargar falta ${textoFaltaCarga(r.pendientes)}.` : hecho;
}
