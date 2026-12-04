/** Módulo Precios · lista de precio y piso por producto e Incoterm, en USD por tonelada. */

export interface PrecioRef {
  id: string;
  producto_id: string;
  incoterm: string;
  precio_lista: number | null;
  precio_piso: number | null;
  vigente_desde: string;
  vigente_hasta: string | null;
  nota: string | null;
  creado_en: string;
  creado_por: string | null;
}

/** Orden de Incoterms 2020 (el mismo de INCOTERMS en lib/pedidos; sin importarlo para que las pruebas corran sin alias). */
const ORDEN_INCOTERMS = ['EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF'];

/** Incoterms que siempre se muestran como columnas (los de uso diario); se suman los que tengan precios cargados. */
export const INCOTERMS_BASE = ['FCA', 'CPT', 'FOB'];
/** Días antes del fin de vigencia en que un precio se marca «por vencer». */
export const DIAS_AVISO = 15;

export type EstadoCelda = 'vigente' | 'vence' | 'proximo' | 'sin';

export interface Celda {
  estado: EstadoCelda;
  /** Precio que rige hoy (o, en «proximo», el que empieza a regir). */
  precio: PrecioRef | null;
  /** Todos los precios de la celda, del más nuevo al más antiguo. */
  historial: PrecioRef[];
}

/** Suma días a una fecha «AAAA-MM-DD». */
export function sumarDias(fecha: string, dias: number): string {
  const d = new Date(`${fecha}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

/** Columnas de la tabla: las de uso diario y las que tengan algún precio, en el orden de Incoterms 2020. */
export function columnasIncoterm(precios: PrecioRef[]): string[] {
  const usados = new Set([...INCOTERMS_BASE, ...precios.map((p) => p.incoterm)]);
  return ORDEN_INCOTERMS.filter((i) => usados.has(i));
}

export const estaVigente = (p: PrecioRef, hoy: string) => p.vigente_desde <= hoy && (!p.vigente_hasta || p.vigente_hasta >= hoy);

/** Estado de una celda producto × Incoterm. */
export function celdaPrecio(precios: PrecioRef[], hoy: string): Celda {
  const historial = [...precios].sort((a, b) => b.vigente_desde.localeCompare(a.vigente_desde) || b.creado_en.localeCompare(a.creado_en));
  const vigente = historial.find((p) => estaVigente(p, hoy)) ?? null;
  if (vigente) {
    const vence = !!vigente.vigente_hasta && vigente.vigente_hasta <= sumarDias(hoy, DIAS_AVISO);
    // Si ya hay un precio cargado para después del fin, no se avisa: la lista sigue cubierta.
    const sigue = vence && historial.some((p) => p.vigente_desde > hoy && p.vigente_desde <= sumarDias(vigente.vigente_hasta!, 1));
    return { estado: vence && !sigue ? 'vence' : 'vigente', precio: vigente, historial };
  }
  const proximo = [...historial].reverse().find((p) => p.vigente_desde > hoy) ?? null;
  return { estado: proximo ? 'proximo' : 'sin', precio: proximo, historial };
}

/** Margen para negociar: lista menos piso. */
export const margen = (p: Pick<PrecioRef, 'precio_lista' | 'precio_piso'> | null) =>
  p && p.precio_lista != null && p.precio_piso != null ? p.precio_lista - p.precio_piso : null;

/** «520» o «520,50» (sin la moneda). */
export const montoUsd = (n: number | null | undefined) =>
  n == null ? '—' : Number(n).toLocaleString('es-BO', { minimumFractionDigits: Number.isInteger(Number(n)) ? 0 : 2, maximumFractionDigits: 2 });

/** «01/12» (día y mes). */
export const diaMes = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}`;
