// Precios → Mercado (M1): estado de la lectura semanal de la SUNAT, sin dependencias (pantalla y pruebas).

/** Lo que devuelve la función estado_mercado() de Supabase. */
export interface EstadoMercado {
  ultima_lectura: { leido_en: string; ok: boolean; archivo: string | null; mensaje: string | null } | null;
  ultima_lectura_ok: string | null;
  /** Semana del último archivo leído bien, «DDDDMMAA» (ej. 23291126 = 23 al 29/11/26). */
  ultima_semana: string | null;
  declaraciones: number;
  desde: string | null;
  hasta: string | null;
  alerta: boolean;
  /** C0: archivos crudos de la SUNAT guardados (null si la migración aún no está aplicada). */
  crudos: CrudosMercado | null;
}

/** Semanas de la SUNAT aseguradas: con sus dos archivos (ma y mb) guardados tal como los publica Aduanet. */
export interface CrudosMercado {
  semanas: number;
  parciales: number;
  mas_antigua: string | null;
  mas_reciente: string | null;
  ultimo_guardado: string | null;
  atrasado: boolean;
}

function leerCrudos(d: unknown): CrudosMercado | null {
  if (!d || typeof d !== 'object') return null;
  const c = d as Record<string, unknown>;
  return {
    semanas: Number(c.semanas ?? 0) || 0,
    parciales: Number(c.parciales ?? 0) || 0,
    mas_antigua: (c.mas_antigua as string | null) ?? null,
    mas_reciente: (c.mas_reciente as string | null) ?? null,
    ultimo_guardado: (c.ultimo_guardado as string | null) ?? null,
    atrasado: c.atrasado === true,
  };
}

/** Texto del indicador «Semanas SUNAT aseguradas». */
export function textoCrudos(c: CrudosMercado | null): { cifra: string; detalle: string; aviso: boolean } | null {
  if (!c) return null;
  const parciales = c.parciales ? ` · ${c.parciales} a medias` : '';
  if (!c.semanas) {
    return { cifra: '0', detalle: `Todavía no hay semanas guardadas${parciales}.`, aviso: c.atrasado };
  }
  const desde = c.mas_antigua ? `desde la del ${textoSemana(c.mas_antigua)}` : '';
  const atraso = c.atrasado ? ' · más de 9 días sin una semana nueva' : '';
  return { cifra: String(c.semanas), detalle: `${desde}${parciales}${atraso}`, aviso: c.atrasado };
}

export function leerEstadoMercado(d: unknown): EstadoMercado | null {
  if (!d || typeof d !== 'object') return null;
  const e = d as Record<string, unknown>;
  const ul = e.ultima_lectura as Record<string, unknown> | null | undefined;
  return {
    ultima_lectura: ul ? {
      leido_en: String(ul.leido_en ?? ''),
      ok: ul.ok === true,
      archivo: (ul.archivo as string | null) ?? null,
      mensaje: (ul.mensaje as string | null) ?? null,
    } : null,
    ultima_lectura_ok: (e.ultima_lectura_ok as string | null) ?? null,
    ultima_semana: (e.ultima_semana as string | null) ?? null,
    declaraciones: Number(e.declaraciones ?? 0) || 0,
    desde: (e.desde as string | null) ?? null,
    hasta: (e.hasta as string | null) ?? null,
    alerta: e.alerta === true,
    crudos: leerCrudos(e.crudos),
  };
}

/** «23291126» → «23 al 29/11/2026». */
export function textoSemana(s: string | null): string {
  if (!s || !/^\d{8}$/.test(s)) return '';
  return `${s.slice(0, 2)} al ${s.slice(2, 4)}/${s.slice(4, 6)}/20${s.slice(6, 8)}`;
}

/** Texto del aviso, o null si no hay que avisar. */
export function textoAvisoMercado(e: EstadoMercado | null): { titulo: string; detalle: string } | null {
  if (!e?.alerta) return null;
  const ult = e.ultima_semana ? ` La última semana guardada es la del ${textoSemana(e.ultima_semana)}.` : '';
  if (e.ultima_lectura && !e.ultima_lectura.ok) {
    const motivo = e.ultima_lectura.mensaje ? ` (${e.ultima_lectura.mensaje})` : '';
    return { titulo: 'Falló la lectura de importaciones de la SUNAT', detalle: `La última lectura no se completó${motivo}. Se reintenta sola el próximo martes.${ult}` };
  }
  return { titulo: 'No hay datos nuevos de la SUNAT', detalle: `Hace más de una semana que no entra un archivo semanal nuevo: la SUNAT no lo publicó o la lectura no corrió.${ult}` };
}

// ---------------------------------------------------------------------------------------------
// Precios → Mercado (M3): pestaña Mercado. Lee mercado_resumen() y el análisis de la IA.
// ---------------------------------------------------------------------------------------------

export const SUBPARTIDA_HARINA = '1208100000';
export const SEMANAS_GRAFICO = [8, 13, 26] as const;

export interface SemanaMercado {
  subpartida: string;
  semana: string;
  toneladas: number;
  fob_t: number | null;
  fob_t_mercado: number | null;
  cif_t_mercado: number | null;
  toneladas_propias: number | null;
}
export interface VentanaMercado {
  subpartida: string;
  /** Competencia (solo entregas en Desaguadero, sin marcas del importador ni atípicos). */
  toneladas: number;
  fob_t: number | null;
  cif_t: number | null;
  fob_mediana: number | null;
  cif_mediana: number | null;
  declaraciones: number | null;
  /** Solo en la versión 1 del resumen (antes de M4b). */
  fca_competencia_t: number | null;
  propia_toneladas: number | null;
  propia_fob_t: number | null;
  propia_cif_t: number | null;
  propia_declaraciones: number | null;
}
/** Grupo de cada declaración en el resumen versión 2. */
export type GrupoMercado = 'competencia' | 'reynales' | 'otro_destino' | 'marca_importador' | 'atipico' | 'dudoso';
export const TEXTO_EXCLUSION: Record<string, string> = {
  otro_destino: 'Entrega en otra ciudad del Perú',
  marca_importador: 'Marca igual al importador (reventa)',
  atipico: 'Precio atípico',
  dudoso: 'Precio imposible (fuera de USD 150–1.500 por t)',
};
export interface ExclusionMercado {
  subpartida: string;
  motivo: string;
  declaraciones: number;
  toneladas: number;
  fob_prom: number | null;
  importadores: string | null;
}
export interface TendenciaMercado {
  subpartida: string;
  ultima_semana: string;
  fob_ultima: number | null;
  fob_anteriores: number | null;
  cambio_pct: number | null;
  sugerida: 'sube' | 'baja' | 'estable' | 'sin_datos';
}
export interface LecturaCpt {
  subpartida: string;
  /** (a) Lista CPT frente al CIF de la competencia. */
  a: { incoterm: string; lugar: string; lista: number | null; cif_competencia: number | null; diferencia_pct: number | null }[];
  /** (b) Mismo campo de la SUNAT: lo que declaran nuestros clientes frente a la competencia. */
  b: {
    declaraciones_reynales: number; toneladas_reynales: number;
    fob_reynales: number | null; fob_competencia: number | null; fob_diferencia_pct: number | null;
    cif_reynales: number | null; cif_competencia: number | null; cif_diferencia_pct: number | null;
  } | null;
}
export interface MarcaMercado {
  subpartida: string;
  marca: string;
  incoterm: string;
  lugar: string;
  propia: boolean;
  /** Versión 2: grupo de la declaración (null en la versión 1). */
  grupo: GrupoMercado | null;
  items: number;
  toneladas: number;
  precio_t: number;
  ultima_fecha: string;
}
export interface ImportadorMercado { subpartida: string; importador: string; ruc: string | null; toneladas: number; fob_t: number | null }
/** Punto de la SUNAT con el que se compara cada precio de lista. */
export type PuntoComparacion = 'CIF' | 'FOB' | 'FOB_FLETE';
export type EstadoComparacion = 'ok' | 'falta_tarifa' | 'sin_mercado' | 'no_comparable';
export interface ComparacionMercado {
  subpartida: string;
  producto: string;
  incoterm: string;
  lugar_id: string | null;
  lugar: string;
  pais: string | null;
  nuestro_precio: number | null;
  precio_piso: number | null;
  punto_comparacion: PuntoComparacion | null;
  frente_a: string;
  /** Flete del lugar a la frontera (solo FCA). */
  flete: { usd_t: number; bs_t: number | null; tarifa: number | null; tarifa_tipo: string | null; tipo_cambio: number | null; vigente_hasta: string | null } | null;
  /** Nuestro precio en el punto de comparación (FCA + flete). */
  comparable: number | null;
  mercado: number | null;
  mercado_mediana: number | null;
  diferencia_pct: number | null;
  rango_base_min: number | null;
  rango_base_max: number | null;
  estado: EstadoComparacion;
  aviso: boolean;
}
export interface ResumenMercado {
  /** 1 = M2 (promedio con Lima y Arequipa); 2 = M4b. */
  version: number;
  hasta: string;
  ventana_desde: string;
  ventanaSemanas: number;
  umbral: number;
  atipicoPct: number | null;
  desfase: string | null;
  subpartidas: { subpartida: string; nombre: string; producto_id: string | null }[];
  semanas: SemanaMercado[];
  ventana: VentanaMercado[];
  marcas: MarcaMercado[];
  importadores: ImportadorMercado[];
  comparacion: ComparacionMercado[];
  exclusiones: ExclusionMercado[];
  tendencia: TendenciaMercado[];
  lecturas: LecturaCpt[];
  dudosos: { series: number; items: number };
}

const n = (v: unknown): number | null => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v));
const n0 = (v: unknown) => n(v) ?? 0;
const lista = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? (v as Record<string, unknown>[]) : []);

/** Lee lo que devuelve mercado_resumen(). null si no hay permiso o todavía no hay datos. */
export function leerResumenMercado(d: unknown): ResumenMercado | null {
  if (!d || typeof d !== 'object') return null;
  const r = d as Record<string, unknown>;
  if (r.hay_datos !== true) return null;
  const par = (r.parametros ?? {}) as Record<string, unknown>;
  const dud = (r.dudosos ?? {}) as Record<string, unknown>;
  const obj = (v: unknown) => (v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null);
  return {
    version: n(r.version) ?? 1,
    hasta: String(r.hasta ?? ''),
    ventana_desde: String(r.ventana_desde ?? ''),
    ventanaSemanas: n(par.ventana_semanas) ?? 4,
    umbral: n(par.umbral_aviso) ?? 5,
    atipicoPct: n(par.atipico_pct),
    desfase: typeof par.desfase === 'string' ? par.desfase : null,
    subpartidas: lista(r.subpartidas).map((s) => ({ subpartida: String(s.subpartida), nombre: String(s.nombre ?? s.subpartida), producto_id: (s.producto_id as string | null) ?? null })),
    semanas: lista(r.semanas).map((s) => ({
      subpartida: String(s.subpartida), semana: String(s.semana), toneladas: n0(s.toneladas), fob_t: n(s.fob_t),
      fob_t_mercado: n(s.fob_t_mercado), cif_t_mercado: n(s.cif_t_mercado), toneladas_propias: n(s.toneladas_propias),
    })),
    ventana: lista(r.ventana).map((v) => ({
      subpartida: String(v.subpartida), toneladas: n0(v.toneladas), fob_t: n(v.fob_t), cif_t: n(v.cif_t),
      fob_mediana: n(v.fob_mediana), cif_mediana: n(v.cif_mediana), declaraciones: n(v.declaraciones),
      fca_competencia_t: n(v.fca_competencia_t), propia_toneladas: n(v.propia_toneladas), propia_fob_t: n(v.propia_fob_t),
      propia_cif_t: n(v.propia_cif_t), propia_declaraciones: n(v.propia_declaraciones),
    })),
    marcas: lista(r.marcas).map((m) => ({
      subpartida: String(m.subpartida), marca: String(m.marca ?? 'SIN MARCA'), incoterm: String(m.incoterm ?? ''), lugar: String(m.lugar ?? ''),
      propia: m.propia === true, grupo: typeof m.grupo === 'string' ? (m.grupo as GrupoMercado) : null, items: n0(m.items), toneladas: n0(m.toneladas), precio_t: n0(m.precio_t), ultima_fecha: String(m.ultima_fecha ?? ''),
    })),
    importadores: lista(r.importadores).map((i) => ({
      subpartida: String(i.subpartida), importador: String(i.importador ?? ''), ruc: (i.ruc as string | null) ?? null, toneladas: n0(i.toneladas), fob_t: n(i.fob_t),
    })),
    comparacion: lista(r.comparacion).map((c) => {
      const f = obj(c.flete);
      const punto = ['CIF', 'FOB', 'FOB_FLETE'].includes(String(c.punto_comparacion)) ? (c.punto_comparacion as PuntoComparacion) : null;
      return {
        subpartida: String(c.subpartida), producto: String(c.producto ?? ''), incoterm: String(c.incoterm ?? ''),
        lugar_id: (c.lugar_id as string | null) ?? null, lugar: String(c.lugar ?? ''), pais: (c.pais as string | null) ?? null,
        nuestro_precio: n(c.nuestro_precio), precio_piso: n(c.precio_piso), punto_comparacion: punto,
        frente_a: String(c.frente_a ?? ''),
        flete: f && n(f.usd_t) != null ? {
          usd_t: n0(f.usd_t), bs_t: n(f.bs_t), tarifa: n(f.tarifa), tarifa_tipo: (f.tarifa_tipo as string | null) ?? null,
          tipo_cambio: n(f.tipo_cambio), vigente_hasta: (f.vigente_hasta as string | null) ?? null,
        } : null,
        comparable: n(c.comparable) ?? (r.version == null ? n(c.nuestro_precio) : null),
        mercado: n(c.mercado), mercado_mediana: n(c.mercado_mediana), diferencia_pct: n(c.diferencia_pct),
        rango_base_min: n(c.rango_base_min), rango_base_max: n(c.rango_base_max),
        estado: (['ok', 'falta_tarifa', 'sin_mercado', 'no_comparable'].includes(String(c.estado)) ? c.estado
          : n(c.mercado) == null ? 'sin_mercado' : 'ok') as EstadoComparacion,
        aviso: c.aviso === true,
      };
    }),
    exclusiones: lista(r.exclusiones).map((x) => ({
      subpartida: String(x.subpartida), motivo: String(x.motivo ?? ''), declaraciones: n0(x.declaraciones), toneladas: n0(x.toneladas),
      fob_prom: n(x.fob_prom), importadores: (x.importadores as string | null) ?? null,
    })),
    tendencia: lista(r.tendencia).map((x) => ({
      subpartida: String(x.subpartida), ultima_semana: String(x.ultima_semana ?? ''), fob_ultima: n(x.fob_ultima),
      fob_anteriores: n(x.fob_anteriores), cambio_pct: n(x.cambio_pct),
      sugerida: (['sube', 'baja', 'estable'].includes(String(x.sugerida)) ? x.sugerida : 'sin_datos') as TendenciaMercado['sugerida'],
    })),
    lecturas: lista(r.lecturas).map((l) => {
      const b = obj(l.b);
      return {
        subpartida: String(l.subpartida),
        a: lista(l.a).map((x) => ({ incoterm: String(x.incoterm ?? ''), lugar: String(x.lugar ?? ''), lista: n(x.lista),
          cif_competencia: n(x.cif_competencia), diferencia_pct: n(x.diferencia_pct) })),
        b: b ? {
          declaraciones_reynales: n0(b.declaraciones_reynales), toneladas_reynales: n0(b.toneladas_reynales),
          fob_reynales: n(b.fob_reynales), fob_competencia: n(b.fob_competencia), fob_diferencia_pct: n(b.fob_diferencia_pct),
          cif_reynales: n(b.cif_reynales), cif_competencia: n(b.cif_competencia), cif_diferencia_pct: n(b.cif_diferencia_pct),
        } : null,
      };
    }),
    dudosos: { series: n0(dud.series), items: n0(dud.items) },
  };
}

const PAISES = /\s*(BOLIVIA|PER[UÚ])$/;
/** Une los lugares que la SUNAT escribe distinto: «SANTA CRUZ BOLIVIA» y «DESAGUADEROPERU» → «Santa Cruz», «Desaguadero». */
export function normalizarLugar(lugar: string): string {
  const t = lugar.toUpperCase().replace(/\s+/g, ' ').trim().replace(PAISES, '').trim();
  if (!t) return 'Sin lugar';
  return t.toLowerCase().replace(/(^|[\s-])(\p{L})/gu, (_, a: string, b: string) => a + b.toUpperCase());
}

/** Nombre de la marca para mostrar («S/M», «S/M.» y vacío = «Sin marca»). */
export function nombreMarca(marca: string): string {
  const t = marca.trim().toUpperCase();
  return !t || /^S\s*\/\s*M\.?$/.test(t) || t === 'SIN MARCA' ? 'SIN MARCA' : t;
}

/** Lugares de origen o de frontera: el precio se puede comparar con el nuestro. Lima o Arequipa son entrega en destino. */
const LUGARES_COMPARABLES = new Set(['Santa Cruz', 'Desaguadero', 'El Alto', 'La Paz', 'Cochabamba', 'Yacuiba', 'Arica', 'Puerto Suárez']);

export interface FilaMarca {
  clave: string;
  marca: string;
  incoterm: string;
  lugar: string;
  propia: boolean;
  items: number;
  toneladas: number;
  precio_t: number;
  ultima_fecha: string;
  /** Precio con entrega en destino (Lima, Arequipa…): no se compara con el nuestro. */
  otroDestino: boolean;
  /** Fuera del promedio de mercado por otro motivo (marca del importador o atípico); null si entra. */
  excluida: string | null;
  /** Más barato que la competencia por más del umbral, con al menos 100 t. */
  vigilar: boolean;
}

/** Competencia por marca de una subpartida: une lugares escritos distinto, Reynales primero y luego por toneladas. */
export function filasMarcas(r: ResumenMercado, subpartida: string): FilaMarca[] {
  // Referencia para «vigilar»: el FOB de la competencia (versión 2) o el FCA de la competencia (versión 1).
  const v = r.ventana.find((x) => x.subpartida === subpartida);
  const ref = r.version >= 2 ? v?.fob_t ?? null : v?.fca_competencia_t ?? null;
  const grupos = new Map<string, FilaMarca & { usd: number; grupo: string }>();
  for (const m of r.marcas.filter((x) => x.subpartida === subpartida)) {
    const marca = nombreMarca(m.marca);
    const lugar = normalizarLugar(m.lugar);
    const grupo = m.grupo && !['competencia', 'reynales'].includes(m.grupo) ? m.grupo : '';
    const clave = `${marca}|${m.incoterm}|${lugar}|${grupo}`;
    const g = grupos.get(clave) ?? { clave, marca, incoterm: m.incoterm, lugar, propia: false, items: 0, toneladas: 0, precio_t: 0, ultima_fecha: '', otroDestino: false, excluida: null, vigilar: false, usd: 0, grupo };
    g.propia ||= m.propia;
    g.items += m.items;
    g.toneladas += m.toneladas;
    g.usd += m.precio_t * m.toneladas;
    if (m.ultima_fecha > g.ultima_fecha) g.ultima_fecha = m.ultima_fecha;
    grupos.set(clave, g);
  }
  return [...grupos.values()].map(({ usd, grupo, ...g }) => {
    const precio = g.toneladas > 0 ? Math.round((usd / g.toneladas) * 100) / 100 : 0;
    const otroDestino = r.version >= 2 ? grupo === 'otro_destino' : !LUGARES_COMPARABLES.has(g.lugar) && !['FCA', 'EXW'].includes(g.incoterm);
    const excluida = r.version >= 2 && grupo && grupo !== 'otro_destino' ? grupo : null;
    const vigilar = !g.propia && !otroDestino && !excluida && ref != null && g.toneladas >= 100 && precio < ref * (1 - r.umbral / 100);
    return { ...g, toneladas: Math.round(g.toneladas * 10) / 10, precio_t: precio, otroDestino, excluida, vigilar };
  }).sort((a, b) => Number(b.propia) - Number(a.propia) || b.toneladas - a.toneladas);
}

export interface BarraSemana {
  semana: string;
  valor: number | null;
  toneladas: number;
  /** Alto de la barra en % del gráfico. */
  alto: number;
  enVentana: boolean;
  atipica: boolean;
}

/** Barras del FOB de mercado (sin Reynales) por semana, y la altura de una línea de referencia (nuestra lista). */
export function barrasSemanas(r: ResumenMercado, subpartida: string, referencia: number | null): { barras: BarraSemana[]; lineaRef: number | null } {
  const semanas = r.semanas.filter((s) => s.subpartida === subpartida).sort((a, b) => a.semana.localeCompare(b.semana));
  const valores = semanas.map((s) => s.fob_t_mercado).filter((v): v is number => v != null);
  if (!valores.length) return { barras: [], lineaRef: null };
  const orden = [...valores].sort((a, b) => a - b);
  const mediana = orden[Math.floor(orden.length / 2)] ?? valores[0]!;
  const todos = referencia != null ? [...valores, referencia] : valores;
  const piso = Math.max(0, Math.min(...todos) - 40);
  const techo = Math.max(...todos) + 10;
  const alto = (v: number) => Math.round(((v - piso) / (techo - piso)) * 1000) / 10;
  return {
    barras: semanas.map((s) => ({
      semana: s.semana,
      valor: s.fob_t_mercado != null ? Math.round(s.fob_t_mercado) : null,
      toneladas: s.toneladas,
      alto: s.fob_t_mercado != null ? alto(s.fob_t_mercado) : 0,
      enVentana: s.semana >= r.ventana_desde,
      atipica: s.fob_t_mercado != null && Math.abs(s.fob_t_mercado - mediana) / mediana > 0.08,
    })),
    lineaRef: referencia != null ? alto(referencia) : null,
  };
}

/** Análisis semanal de la IA (tabla mercado_analisis). */
export interface AnalisisMercado {
  id: string;
  semana_hasta: string;
  estado: 'borrador' | 'revisado' | 'error' | 'reemplazado' | 'prueba';
  /** 1 = M2; 2 = M4b (sugerencias por lugar y lecturas del CPT). */
  version: number;
  modelo: string | null;
  resumen: string | null;
  tendencia: 'sube' | 'baja' | 'estable' | 'sin_datos' | null;
  tendencia_detalle: string | null;
  competidores: { marca: string; incoterm: string; lugar: string; tipo_valor?: 'FOB' | 'CIF'; precio_t: number | null; comentario: string }[];
  sugerencias: SugerenciaMercado[];
  lecturas: { a?: string; b?: string } | null;
  riesgos: string[];
  confianza: 'alta' | 'media' | 'baja' | null;
  error: string | null;
  creado_en: string;
  actualizado_en: string;
  revisado_por: string | null;
  revisado_en: string | null;
  comentario: string | null;
  /** Versión 3 (C0): una sección por producto, con datos de todas las aduanas del Perú. */
  productos?: SeccionProductoMercado[];
  /** C0: costo estimado de las consultas a la IA, en USD (vacío si respondió un modelo sin precio conocido). */
  costo_usd?: number | null;
  /** C0: false si el costo quedó incompleto (respondió un modelo sin precio conocido). */
  costo_completo?: boolean | null;
}
/** Sección por producto del análisis (cifras del programa y textos de la IA). Los campos opcionales son de C0 revisado. */
export interface SeccionProductoMercado {
  subpartida: string;
  producto: string;
  planta: string | null;
  /** Ventana de la sección (la misma fecha final que la soya). */
  desde?: string | null;
  hasta?: string | null;
  toneladas: number;
  declaraciones: number;
  fob_t: number | null;
  cif_t: number | null;
  /** Toneladas de nuestras propias ventas (declaraciones con nuestra marca) dentro de «toneladas». */
  toneladas_nuestras?: number;
  /** Precio FOB del mercado sin nuestras ventas. */
  fob_t_sin_nuestras?: number | null;
  toneladas_anterior: number | null;
  fob_t_anterior: number | null;
  importadores: { nombre: string; toneladas: number; participacion_pct: number | null; es_cliente?: boolean }[];
  origenes: { pais: string; toneladas: number; participacion_pct: number | null; fob_t: number | null }[];
  bolivia: { aparece: boolean; toneladas: number; participacion_pct: number | null; fob_t: number | null; toneladas_nuestras?: number };
  /** Bolivia como origen sin contar nuestras ventas. */
  bolivia_sin_nuestras?: { aparece: boolean; toneladas: number; participacion_pct: number | null; fob_t: number | null };
  punto_comparacion: { aduana: string; nombre: string; fob_t: number | null; cif_t: number | null } | null;
  comentario: string;
  comentario_bolivia: string;
  comentario_punto: string;
  oportunidad: string;
}
/** Columnas de C0 (se piden aparte: si la migración no está aplicada, la página sigue funcionando). */
export const COLUMNAS_ANALISIS_C0 = 'id, productos, costo_usd, costo_completo';

const PAISES_SUNAT: Record<string, string> = {
  BO: 'Bolivia', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay', CN: 'China', US: 'EE. UU.', IN: 'India', CA: 'Canadá',
  MM: 'Myanmar', ET: 'Etiopía', NI: 'Nicaragua', MX: 'México', CL: 'Chile', EC: 'Ecuador', CO: 'Colombia', UY: 'Uruguay',
};
/** Código de país de la SUNAT (ISO) → nombre corto. */
export const nombrePaisSunat = (c: string) => PAISES_SUNAT[c] ?? c;

/** «US$ 0,18»; vacío si no hay costo; «incompleto…» si respondió un modelo sin precio conocido. */
export function textoCosto(c: number | null | undefined, completo?: boolean | null): string {
  if (completo === false) return 'incompleto (respondió un modelo sin precio conocido)';
  if (c == null || !Number.isFinite(Number(c))) return '';
  const n = Number(c);
  return `US$ ${n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: n < 0.1 ? 3 : 2 })}`;
}

const entero = (x: number) => Math.round(x).toLocaleString('es-BO');
const pct = (x: number | null | undefined) => (x ?? 0).toLocaleString('es-BO', { maximumFractionDigits: 1 });

/**
 * Línea corta de una sección: «75 t (10 nuestras) · FOB sin nuestras 1.167 · Bolivia sin nuestras 40 %»,
 * «65 t · FOB 1.167 · sin Bolivia» o «Sin importaciones en la ventana».
 */
export function lineaSeccion(s: SeccionProductoMercado): string {
  if (!s.toneladas) return 'Sin importaciones en la ventana';
  const nuestras = s.toneladas_nuestras ?? 0;
  const partes = [nuestras > 0 ? `${entero(s.toneladas)} t (${entero(nuestras)} nuestras)` : `${entero(s.toneladas)} t`];
  const fob = nuestras > 0 && s.fob_t_sin_nuestras !== undefined ? s.fob_t_sin_nuestras : s.fob_t;
  if (fob != null) partes.push(nuestras > 0 ? `FOB sin nuestras ${entero(fob)}` : `FOB ${entero(fob)}`);
  const bsn = s.bolivia_sin_nuestras;
  if (nuestras > 0 && bsn) {
    partes.push(bsn.aparece ? `Bolivia sin nuestras ${pct(bsn.participacion_pct)} %` : s.bolivia.aparece ? 'Bolivia: solo nuestras ventas' : 'sin Bolivia');
  } else {
    partes.push(s.bolivia.aparece ? `Bolivia ${entero(s.bolivia.participacion_pct ?? 0)} %` : 'sin Bolivia');
  }
  return partes.join(' · ');
}

/** «Bolivia sin nuestras ventas: 30 t (40 %), FOB 1.233 USD/t · nuestras desde Bolivia: 10 t»; vacío en análisis viejos. */
export function lineaBolivia(s: SeccionProductoMercado): string {
  const b = s.bolivia_sin_nuestras;
  if (!b) return '';
  const base = b.aparece
    ? `Bolivia sin nuestras ventas: ${entero(b.toneladas)} t (${pct(b.participacion_pct)} %)${b.fob_t != null ? `, FOB ${entero(b.fob_t)} USD/t` : ''}`
    : 'Bolivia sin nuestras ventas: no aparece como origen';
  const nuestras = s.bolivia.toneladas_nuestras ?? 0;
  return nuestras > 0 ? `${base} · nuestras desde Bolivia: ${entero(nuestras)} t` : base;
}

export interface SugerenciaMercado {
  incoterm: string;
  /** Versión 2: lugar del precio de lista. */
  lugar?: string;
  lugar_id?: string;
  precio_lista?: number | null;
  punto_comparacion?: PuntoComparacion;
  referencia_mercado?: number | null;
  precio_minimo: number;
  precio_maximo: number;
  justificacion: string;
}
/** Estados que se muestran como análisis de la semana (los reemplazados y las pruebas solo con enlace). */
export const ESTADOS_ANALISIS_VIGENTES = ['borrador', 'revisado', 'error'] as const;
export const COLUMNAS_ANALISIS = 'id, semana_hasta, estado, version, lecturas, modelo, resumen, tendencia, tendencia_detalle, competidores, sugerencias, riesgos, confianza, error, creado_en, actualizado_en, revisado_por, revisado_en, comentario';

export const TEXTO_TENDENCIA: Record<string, string> = { sube: 'Sube', baja: 'Baja', estable: 'Estable', sin_datos: 'Sin datos' };
export const TEXTO_CONFIANZA: Record<string, string> = { alta: 'Alta', media: 'Media', baja: 'Baja' };

/** Orden fijo de los Incoterms en tarjetas y rangos. */
export const ORDEN_INCOTERM = ['CPT', 'FOB', 'FCA'];
export const ordenIncoterm = (a: string, b: string) => (ORDEN_INCOTERM.indexOf(a) + 99) % 99 - (ORDEN_INCOTERM.indexOf(b) + 99) % 99;

/** Diferencia con signo y coma decimal: «+5,7 %», «−18,1 %». */
export function textoPct(p: number | null): string {
  if (p == null) return '—';
  const s = Math.abs(p).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  return `${p > 0 ? '+' : p < 0 ? '−' : ''}${s} %`;
}

/** Párrafos del resumen de la IA (separa por oraciones en grupos de 2 a 3). */
export function parrafos(texto: string | null): string[] {
  if (!texto) return [];
  const oraciones = texto.split(/(?<=[.!?])\s+(?=[A-ZÁÉÍÓÚÑ0-9])/);
  const out: string[] = [];
  for (let i = 0; i < oraciones.length; i += 3) out.push(oraciones.slice(i, i + 3).join(' '));
  return out;
}

/** Comparación de una sugerencia de la IA: por lugar (versión 2) o por Incoterm (versión 1). */
export function comparacionDeSugerencia(s: SugerenciaMercado, comparaciones: ComparacionMercado[]): ComparacionMercado | undefined {
  if (s.lugar_id) return comparaciones.find((c) => c.incoterm === s.incoterm && c.lugar_id === s.lugar_id);
  if (s.lugar) return comparaciones.find((c) => c.incoterm === s.incoterm && c.lugar.toUpperCase() === s.lugar!.toUpperCase());
  return comparaciones.find((c) => c.incoterm === s.incoterm);
}

/** Título de la tarjeta de comparación: «CPT Desaguadero (Perú) frente al CIF». */
export function tituloComparacion(c: Pick<ComparacionMercado, 'incoterm' | 'lugar' | 'punto_comparacion'>): string {
  const lugar = c.lugar ? ` ${c.lugar}` : '';
  switch (c.punto_comparacion) {
    case 'CIF': return `${c.incoterm}${lugar} frente al CIF`;
    case 'FOB': return `${c.incoterm}${lugar} frente al FOB`;
    case 'FOB_FLETE': return `${c.incoterm}${lugar} + flete frente al FOB`;
    default: return `${c.incoterm}${lugar}`;
  }
}

/** Texto bajo las cifras de la tarjeta según su estado. */
export function detalleComparacion(c: ComparacionMercado, umbral: number): string {
  if (c.estado === 'falta_tarifa') return `Falta tarifa de flete de ${c.lugar || 'este lugar'} a la frontera de Desaguadero: cárguela en Catálogos → Tarifas.`;
  if (c.estado === 'no_comparable') return 'La SUNAT no tiene un valor en este punto: sin comparación.';
  if (c.mercado == null || c.comparable == null) return 'Sin datos de mercado en la ventana';
  const dif = Math.round(c.comparable - c.mercado);
  if (!c.aviso) return `Dentro del margen del ${umbral} %`;
  return dif > 0 ? `Aviso: estamos ${dif.toLocaleString('es-BO')} USD/t por encima del mercado` : `Aviso: estamos ${(-dif).toLocaleString('es-BO')} USD/t por debajo; revisar la lista`;
}
