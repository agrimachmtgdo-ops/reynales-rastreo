import { nombrePresentacion } from './lotes';

/** Una fila de la lista de empaque: un lote cargado en el camión. */
export interface LineaEmpaque {
  lote: string; producto: string | null; presentacion: string; unidades: number | null; kg: number; vence: string | null;
}

/**
 * Lista de empaque de un camión (Fase C2b). La arma el panel con los lotes, el conteo de sacos, la balanza y
 * los precintos. El cliente ve la misma hoja con su PIN, pero sin chofer, ticket de balanza ni muestra testigo.
 */
export interface HojaEmpaque {
  asignacion_id: string;
  placa: string | null;
  salida: string | null;
  neto_kg: number | null;
  sacos: number | null;
  precintos: string[];
  lotes: LineaEmpaque[];
  // Solo en el panel:
  mision?: string | null;
  numero?: number;
  total?: number;
  cliente?: string | null;
  destino?: string | null;
  chofer?: string | null;
  ticket?: string | null;
  muestra?: string | null;
  factura?: string | null;
}

export const fechaCorta = (d: string | null) => (d ? d.slice(0, 10).split('-').reverse().join('/') : '—');

/** Totales de la hoja: unidades (sacos o big bags) y kilos de los lotes. */
export function totalesEmpaque(h: Pick<HojaEmpaque, 'lotes'>) {
  const unidades = h.lotes.reduce((s, l) => s + (l.presentacion === 'granel' ? 0 : Number(l.unidades ?? 0)), 0);
  const kg = h.lotes.reduce((s, l) => s + Number(l.kg), 0);
  return { unidades, kg, hayGranel: h.lotes.some((l) => l.presentacion === 'granel') };
}

export const textoProducto = (l: LineaEmpaque) => [l.producto, l.presentacion !== 'granel' ? nombrePresentacion(l.presentacion) : 'a granel'].filter(Boolean).join(' · ');
