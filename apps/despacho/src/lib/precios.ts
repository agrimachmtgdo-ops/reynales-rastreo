/** Módulo Precios · lista de precio y piso por producto, Incoterm y lugar de entrega, en USD por tonelada. */

export interface PrecioRef {
  id: string;
  producto_id: string;
  incoterm: string;
  /** Lugar convenido del Incoterm (CPT Desaguadero (Perú), FCA Planta Yacuiba…). Vacío solo antes de la migración M4a. */
  lugar_id?: string | null;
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

/** Columna de la lista: un Incoterm en un lugar («CPT · Desaguadero (Perú)»). */
export interface ColumnaPrecio {
  /** «CPT@<id del lugar>» (o «CPT@» si el Incoterm todavía no tiene lugar con precio). */
  clave: string;
  incoterm: string;
  lugar_id: string | null;
}

export const clavePrecio = (incoterm: string, lugar: string | null | undefined) => `${incoterm}@${lugar ?? ''}`;

/** Separa «CPT@<id>» en Incoterm y lugar. */
export function leerClavePrecio(clave: string | undefined | null): { incoterm: string; lugar_id: string | null } | null {
  if (!clave) return null;
  const [incoterm, lugar] = clave.split('@');
  return incoterm ? { incoterm, lugar_id: lugar || null } : null;
}

/**
 * Columnas Incoterm + lugar: una por cada par con algún precio cargado, en el orden de Incoterms 2020 y luego por nombre del lugar.
 * Los Incoterms de uso diario sin ningún precio salen como una columna sin lugar (al cargar se elige el lugar).
 */
export function columnasPrecio(precios: PrecioRef[], nombreLugar: (id: string) => string = (id) => id): ColumnaPrecio[] {
  const pares = new Map<string, ColumnaPrecio>();
  for (const p of precios) {
    const c = clavePrecio(p.incoterm, p.lugar_id);
    if (!pares.has(c)) pares.set(c, { clave: c, incoterm: p.incoterm, lugar_id: p.lugar_id ?? null });
  }
  for (const i of INCOTERMS_BASE) {
    if (![...pares.values()].some((c) => c.incoterm === i)) pares.set(clavePrecio(i, null), { clave: clavePrecio(i, null), incoterm: i, lugar_id: null });
  }
  const orden = (i: string) => { const k = ORDEN_INCOTERMS.indexOf(i); return k < 0 ? 99 : k; };
  return [...pares.values()].sort((a, b) => orden(a.incoterm) - orden(b.incoterm)
    || (a.lugar_id ? nombreLugar(a.lugar_id) : '').localeCompare(b.lugar_id ? nombreLugar(b.lugar_id) : '', 'es'));
}

/** Ubicación de Catálogos usada como lugar de entrega de un precio. */
export type Lugar = { id: string; nombre: string; ciudad: string | null; pais: string; tipo: string; activo: boolean };
const PAISES: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay' };
// Nombre en español de otros países (por ejemplo, el destino final del barco): lo da el propio entorno.
const nombreRegion = (c: string) => {
  try { return new Intl.DisplayNames(['es'], { type: 'region' }).of(c.toUpperCase()) ?? c; } catch { return c; }
};
/** «Paso fronterizo Desaguadero (Bolivia)»: en un paso de frontera se aclara de qué lado es. */
export const etiquetaLugar = (l: Pick<Lugar, 'nombre' | 'pais' | 'tipo'> | undefined) =>
  !l ? 'Lugar no encontrado' : l.tipo === 'frontera' && !l.nombre.includes('(') ? `${l.nombre} (${PAISES[l.pais] ?? nombreRegion(l.pais)})` : l.nombre;

/** Precios de una columna (mismo Incoterm y lugar). */
export const deColumna = (precios: PrecioRef[], c: Pick<ColumnaPrecio, 'incoterm' | 'lugar_id'>) =>
  precios.filter((x) => x.incoterm === c.incoterm && (x.lugar_id ?? null) === c.lugar_id);

/** Lugar que más se usa hoy para cada Incoterm (para proponerlo al cargar un precio nuevo). */
export function lugaresHabituales(precios: PrecioRef[]): Record<string, string> {
  const cuenta = new Map<string, Map<string, number>>();
  for (const p of precios) {
    if (!p.lugar_id) continue;
    const m = cuenta.get(p.incoterm) ?? new Map<string, number>();
    m.set(p.lugar_id, (m.get(p.lugar_id) ?? 0) + 1);
    cuenta.set(p.incoterm, m);
  }
  return Object.fromEntries([...cuenta.entries()].map(([i, m]) => [i, [...m.entries()].sort((a, b) => b[1] - a[1])[0]![0]]));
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
export const diaMes = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;

/** Fase 2 · precio propuesto por el comercial, que administración o gerencia aprueba o devuelve. */
export interface PropuestaPrecio {
  id: string;
  producto_id: string;
  incoterm: string;
  lugar_id?: string | null;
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

export const COLUMNAS_PROPUESTA = 'id, producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, motivo, estado, propuesto_por, propuesto_en, resuelto_por, resuelto_en, comentario';

/** Cambio en porcentaje de `nuevo` frente a `actual` (null si falta alguno). */
export const cambioPct = (actual: number | null | undefined, nuevo: number | null | undefined) =>
  actual != null && nuevo != null && actual > 0 ? ((nuevo - actual) / actual) * 100 : null;

export interface AvisoPrecio {
  producto_id: string;
  incoterm: string;
  lugar_id?: string | null;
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
  for (const p of precios) {
    const k = `${p.producto_id}|${clavePrecio(p.incoterm, p.lugar_id)}`;
    grupos.set(k, [...(grupos.get(k) ?? []), p]);
  }
  const avisos: AvisoPrecio[] = [];
  for (const lista of grupos.values()) {
    const c = celdaPrecio(lista, hoy);
    if (c.estado === 'vence') {
      avisos.push({ producto_id: c.precio!.producto_id, incoterm: c.precio!.incoterm, lugar_id: c.precio!.lugar_id ?? null, tipo: 'vence', fecha: c.precio!.vigente_hasta! });
    } else if (c.estado === 'sin') {
      const ultimo = c.historial.find((p) => p.vigente_hasta && p.vigente_hasta < hoy);
      if (ultimo && ultimo.vigente_hasta! >= sumarDias(hoy, -DIAS_AVISO)) {
        avisos.push({ producto_id: ultimo.producto_id, incoterm: ultimo.incoterm, lugar_id: ultimo.lugar_id ?? null, tipo: 'vencio', fecha: ultimo.vigente_hasta! });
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
  /** Lugar de entrega de la cotización (la lista se busca en ese lugar). */
  lugar_id?: string | null;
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

/** Lista que regía para el producto, Incoterm y lugar el día indicado (null si no había). Sin lugar, cualquiera del Incoterm. */
export function listaEnFecha(precios: PrecioRef[], producto: string, incoterm: string, fecha: string, lugar?: string | null): number | null {
  const vig = precios
    .filter((p) => p.producto_id === producto && p.incoterm === incoterm && (!lugar || !p.lugar_id || p.lugar_id === lugar)
      && p.precio_lista != null && estaVigente(p, fecha))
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
      const lista = listaEnFecha(precios, l.producto_id, l.incoterm, l.fecha, l.lugar_id);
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
