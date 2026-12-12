/**
 * Reportes R7a: detalle de viajes con su costo, por fecha de carga (public.viajes_costos).
 * Un viaje es un camión en un tramo. Costos en bolivianos y en dólares, ya calculados por la base.
 */
export interface ViajeCosto {
  asignacion_id: string;
  mision_id: string;
  mision_codigo: string;
  cliente: string;
  origen: string;
  destino: string;
  tramo: number;
  ultimo_tramo: number;
  /** R3a (LOG-R7): origen y destino del tramo del camión y la distancia de su ruta aprobada. */
  tramo_origen?: string | null;
  tramo_destino?: string | null;
  distancia_km?: number | null;
  transportista_id: string;
  transportista: string;
  placa: string | null;
  chofer: string | null;
  etapa: string;
  salida: string;
  entrega: string | null;
  toneladas: number | null;
  tarifa: number | null;
  tarifa_tipo: string | null;
  moneda: 'BOB' | 'USD' | null;
  origen_tarifa: 'directo' | 'solicitud' | null;
  ajuste: number | null;
  ajuste_moneda: 'BOB' | 'USD';
  ajuste_motivo: string | null;
  costo_bs: number | null;
  costo_usd: number | null;
}

export type EstadoViaje = 'todos' | 'entregados' | 'en_camino';
export const ESTADOS_VIAJE: { id: EstadoViaje; nombre: string }[] = [
  { id: 'todos', nombre: 'Todos' },
  { id: 'entregados', nombre: 'Entregados' },
  { id: 'en_camino', nombre: 'En camino' },
];
export const esEstadoViaje = (v: unknown): v is EstadoViaje => ESTADOS_VIAJE.some((e) => e.id === v);

const n = (v: unknown) => (v === null || v === undefined ? null : Number(v));

export function leerViajes(valor: unknown): ViajeCosto[] {
  return (Array.isArray(valor) ? valor : []).map((x) => {
    const v = x as ViajeCosto;
    return {
      ...v, tramo: Number(v.tramo ?? 1), ultimo_tramo: Number(v.ultimo_tramo ?? 1),
      toneladas: n(v.toneladas), distancia_km: n(v.distancia_km), tarifa: n(v.tarifa), ajuste: n(v.ajuste), costo_bs: n(v.costo_bs), costo_usd: n(v.costo_usd),
      ajuste_moneda: v.ajuste_moneda ?? 'BOB', origen_tarifa: v.origen_tarifa ?? null,
    };
  });
}

/** Costo por tonelada de un viaje (null sin costo o sin peso). */
export const porTonelada = (costo: number | null, tn: number | null) => (costo === null || !tn ? null : costo / tn);

export interface TotalViajes {
  id: string;
  nombre: string;
  viajes: number;
  conCosto: number;
  toneladas: number;
  costoBs: number;
  costoUsd: number;
  porViajeBs: number | null;
  porViajeUsd: number | null;
  porTnBs: number | null;
  porTnUsd: number | null;
}

/** Totales de un grupo de viajes. Los promedios usan solo los viajes con costo (y peso, para la tonelada). */
export function totalViajes(viajes: ViajeCosto[], id = 'total', nombre = 'Total'): TotalViajes {
  const con = viajes.filter((v) => v.costo_bs !== null);
  const conPeso = con.filter((v) => v.toneladas);
  const tnCon = conPeso.reduce((s, v) => s + v.toneladas!, 0);
  const suma = (lista: ViajeCosto[], k: 'costo_bs' | 'costo_usd') => lista.reduce((s, v) => s + (v[k] ?? 0), 0);
  const costoBs = suma(con, 'costo_bs');
  const costoUsd = suma(con, 'costo_usd');
  return {
    id, nombre,
    viajes: viajes.length,
    conCosto: con.length,
    toneladas: viajes.reduce((s, v) => s + (v.toneladas ?? 0), 0),
    costoBs, costoUsd,
    porViajeBs: con.length ? costoBs / con.length : null,
    porViajeUsd: con.length ? costoUsd / con.length : null,
    porTnBs: tnCon ? suma(conPeso, 'costo_bs') / tnCon : null,
    porTnUsd: tnCon ? suma(conPeso, 'costo_usd') / tnCon : null,
  };
}

/** Un total por transportista, de mayor a menor costo. */
export function totalesPorTransportista(viajes: ViajeCosto[]): TotalViajes[] {
  const grupos = new Map<string, ViajeCosto[]>();
  for (const v of viajes) grupos.set(v.transportista_id, [...(grupos.get(v.transportista_id) ?? []), v]);
  return [...grupos.entries()]
    .map(([id, lista]) => totalViajes(lista, id, lista[0]!.transportista))
    .sort((a, b) => b.costoBs - a.costoBs || a.nombre.localeCompare(b.nombre, 'es'));
}

export const textoEstado = (etapa: string) => (etapa === 'entregado' ? 'Entregado' : etapa === 'programado' ? 'Programado' : 'En camino');
