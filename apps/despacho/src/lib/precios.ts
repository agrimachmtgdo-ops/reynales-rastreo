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

/** Fase 2 · precio propuesto por el comercial, que administración o gerencia aprueba o devuelve. */
export interface PropuestaPrecio {
  id: string;
  producto_id: string;
  incoterm: string;
  precio_lista: number | null;
  precio_piso: number | null;
  vigente_desde: string;
  vigente_hasta: string | null;
  motivo: string;
  estado: 'pendiente' | 'aprobada' | 'devuelta' | 'retirada';
  propuesto_por: string | null;
  propuesto_en: string;
  resuelto_por: string | null;
  resuelto_en: string | null;
  comentario: string | null;
}

export const COLUMNAS_PROPUESTA = 'id, producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, motivo, estado, propuesto_por, propuesto_en, resuelto_por, resuelto_en, comentario';

/** Cambio en porcentaje de `nuevo` frente a `actual` (null si falta alguno). */
export const cambioPct = (actual: number | null | undefined, nuevo: number | null | undefined) =>
  actual != null && nuevo != null && actual > 0 ? ((nuevo - actual) / actual) * 100 : null;

export interface AvisoPrecio {
  producto_id: string;
  incoterm: string;
  /** vence: rige hoy y termina pronto sin otro precio después; vencio: terminó hace poco y no hay otro. */
  tipo: 'vence' | 'vencio';
  fecha: string;
}

/**
 * Precios que dejan (o dejaron hace poco) a un producto sin lista ni piso: los que vencen en DIAS_AVISO días
 * sin un precio siguiente y los que vencieron en los últimos DIAS_AVISO días sin reemplazo.
 */
export function avisosPrecio(precios: PrecioRef[], hoy: string): AvisoPrecio[] {
  const grupos = new Map<string, PrecioRef[]>();
  for (const p of precios) grupos.set(`${p.producto_id}|${p.incoterm}`, [...(grupos.get(`${p.producto_id}|${p.incoterm}`) ?? []), p]);
  const avisos: AvisoPrecio[] = [];
  for (const lista of grupos.values()) {
    const c = celdaPrecio(lista, hoy);
    if (c.estado === 'vence') {
      avisos.push({ producto_id: c.precio!.producto_id, incoterm: c.precio!.incoterm, tipo: 'vence', fecha: c.precio!.vigente_hasta! });
    } else if (c.estado === 'sin') {
      const ultimo = c.historial.find((p) => p.vigente_hasta && p.vigente_hasta < hoy);
      if (ultimo && ultimo.vigente_hasta! >= sumarDias(hoy, -DIAS_AVISO)) {
        avisos.push({ producto_id: ultimo.producto_id, incoterm: ultimo.incoterm, tipo: 'vencio', fecha: ultimo.vigente_hasta! });
      }
    }
  }
  return avisos.sort((a, b) => a.fecha.localeCompare(b.fecha));
}

/** Una línea de cotización emitida, con lo necesario para compararla con la lista (precios en USD/t). */
export interface LineaCotizada {
  cotizacion_id: string;
  comercial_id: string | null;
  aprobada: boolean;
  incoterm: string;
  /** Día de emisión «AAAA-MM-DD» (hora de La Paz). */
  fecha: string;
  producto_id: string;
  toneladas: number;
  /** Precio neto por tonelada (base menos descuentos). */
  neto: number;
  /** Piso congelado al emitir. */
  piso: number | null;
}

export interface GrupoCotizado {
  clave: string;
  cotizaciones: number;
  toneladas: number;
  /** Lista promedio (ponderada por toneladas) de las líneas que tenían lista. */
  lista: number | null;
  neto: number | null;
  /** Neto frente a lista, en %, ponderado por toneladas (negativo = descuento). */
  descuentoPct: number | null;
  /** USD que se dejaron bajo la lista (solo diferencias a favor del cliente). */
  usdBajoLista: number;
  /** Cotizaciones con alguna línea bajo el piso. */
  bajoPiso: number;
  sinLista: number;
  aprobadas: number;
}

/** Lista que regía para el producto e Incoterm el día indicado (null si no había). */
export function listaEnFecha(precios: PrecioRef[], producto: string, incoterm: string, fecha: string): number | null {
  const vig = precios
    .filter((p) => p.producto_id === producto && p.incoterm === incoterm && p.precio_lista != null && estaVigente(p, fecha))
    .sort((a, b) => b.vigente_desde.localeCompare(a.vigente_desde) || b.creado_en.localeCompare(a.creado_en))[0];
  return vig ? Number(vig.precio_lista) : null;
}

/** Agrupa las líneas cotizadas (por producto·Incoterm, por comercial o en total) frente a la lista vigente al emitir. */
export function cotizadoFrenteALista(lineas: LineaCotizada[], precios: PrecioRef[], clave: (l: LineaCotizada) => string): GrupoCotizado[] {
  const grupos = new Map<string, LineaCotizada[]>();
  for (const l of lineas) grupos.set(clave(l), [...(grupos.get(clave(l)) ?? []), l]);
  return [...grupos.entries()].map(([k, ls]) => {
    let tConLista = 0; let sumaLista = 0; let sumaNetoConLista = 0; let usdBajoLista = 0; let sinLista = 0;
    const bajoPiso = new Set<string>();
    for (const l of ls) {
      const lista = listaEnFecha(precios, l.producto_id, l.incoterm, l.fecha);
      if (lista == null) sinLista += 1;
      else {
        tConLista += l.toneladas;
        sumaLista += lista * l.toneladas;
        sumaNetoConLista += l.neto * l.toneladas;
        usdBajoLista += Math.max(lista - l.neto, 0) * l.toneladas;
      }
      if (l.piso != null && l.neto < l.piso) bajoPiso.add(l.cotizacion_id);
    }
    const toneladas = ls.reduce((t, l) => t + l.toneladas, 0);
    const cotiz = new Set(ls.map((l) => l.cotizacion_id));
    const aprob = new Set(ls.filter((l) => l.aprobada).map((l) => l.cotizacion_id));
    return {
      clave: k,
      cotizaciones: cotiz.size,
      toneladas,
      lista: tConLista > 0 ? sumaLista / tConLista : null,
      neto: toneladas > 0 ? ls.reduce((t, l) => t + l.neto * l.toneladas, 0) / toneladas : null,
      descuentoPct: sumaLista > 0 ? ((sumaNetoConLista - sumaLista) / sumaLista) * 100 : null,
      usdBajoLista,
      bajoPiso: bajoPiso.size,
      sinLista,
      aprobadas: aprob.size,
    };
  });
}
