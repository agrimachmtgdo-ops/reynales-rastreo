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
  toneladas: number;
  fob_t: number | null;
  cif_t: number | null;
  fca_competencia_t: number | null;
  propia_toneladas: number | null;
  propia_fob_t: number | null;
}
export interface MarcaMercado {
  subpartida: string;
  marca: string;
  incoterm: string;
  lugar: string;
  propia: boolean;
  items: number;
  toneladas: number;
  precio_t: number;
  ultima_fecha: string;
}
export interface ImportadorMercado { subpartida: string; importador: string; ruc: string | null; toneladas: number; fob_t: number | null }
export interface ComparacionMercado {
  subpartida: string;
  producto: string;
  incoterm: string;
  nuestro_precio: number | null;
  frente_a: string;
  mercado: number | null;
  diferencia_pct: number | null;
  aviso: boolean;
}
export interface ResumenMercado {
  hasta: string;
  ventana_desde: string;
  ventanaSemanas: number;
  umbral: number;
  subpartidas: { subpartida: string; nombre: string; producto_id: string | null }[];
  semanas: SemanaMercado[];
  ventana: VentanaMercado[];
  marcas: MarcaMercado[];
  importadores: ImportadorMercado[];
  comparacion: ComparacionMercado[];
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
  return {
    hasta: String(r.hasta ?? ''),
    ventana_desde: String(r.ventana_desde ?? ''),
    ventanaSemanas: n(par.ventana_semanas) ?? 4,
    umbral: n(par.umbral_aviso) ?? 5,
    subpartidas: lista(r.subpartidas).map((s) => ({ subpartida: String(s.subpartida), nombre: String(s.nombre ?? s.subpartida), producto_id: (s.producto_id as string | null) ?? null })),
    semanas: lista(r.semanas).map((s) => ({
      subpartida: String(s.subpartida), semana: String(s.semana), toneladas: n0(s.toneladas), fob_t: n(s.fob_t),
      fob_t_mercado: n(s.fob_t_mercado), cif_t_mercado: n(s.cif_t_mercado), toneladas_propias: n(s.toneladas_propias),
    })),
    ventana: lista(r.ventana).map((v) => ({
      subpartida: String(v.subpartida), toneladas: n0(v.toneladas), fob_t: n(v.fob_t), cif_t: n(v.cif_t),
      fca_competencia_t: n(v.fca_competencia_t), propia_toneladas: n(v.propia_toneladas), propia_fob_t: n(v.propia_fob_t),
    })),
    marcas: lista(r.marcas).map((m) => ({
      subpartida: String(m.subpartida), marca: String(m.marca ?? 'SIN MARCA'), incoterm: String(m.incoterm ?? ''), lugar: String(m.lugar ?? ''),
      propia: m.propia === true, items: n0(m.items), toneladas: n0(m.toneladas), precio_t: n0(m.precio_t), ultima_fecha: String(m.ultima_fecha ?? ''),
    })),
    importadores: lista(r.importadores).map((i) => ({
      subpartida: String(i.subpartida), importador: String(i.importador ?? ''), ruc: (i.ruc as string | null) ?? null, toneladas: n0(i.toneladas), fob_t: n(i.fob_t),
    })),
    comparacion: lista(r.comparacion).map((c) => ({
      subpartida: String(c.subpartida), producto: String(c.producto ?? ''), incoterm: String(c.incoterm ?? ''), nuestro_precio: n(c.nuestro_precio),
      frente_a: String(c.frente_a ?? ''), mercado: n(c.mercado), diferencia_pct: n(c.diferencia_pct), aviso: c.aviso === true,
    })),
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
  /** Más barato que la competencia por más del umbral, con al menos 100 t. */
  vigilar: boolean;
}

/** Competencia por marca de una subpartida: une lugares escritos distinto, Reynales primero y luego por toneladas. */
export function filasMarcas(r: ResumenMercado, subpartida: string): FilaMarca[] {
  const ref = r.ventana.find((v) => v.subpartida === subpartida)?.fca_competencia_t ?? null;
  const grupos = new Map<string, FilaMarca & { usd: number }>();
  for (const m of r.marcas.filter((x) => x.subpartida === subpartida)) {
    const marca = nombreMarca(m.marca);
    const lugar = normalizarLugar(m.lugar);
    const clave = `${marca}|${m.incoterm}|${lugar}`;
    const g = grupos.get(clave) ?? { clave, marca, incoterm: m.incoterm, lugar, propia: false, items: 0, toneladas: 0, precio_t: 0, ultima_fecha: '', otroDestino: false, vigilar: false, usd: 0 };
    g.propia ||= m.propia;
    g.items += m.items;
    g.toneladas += m.toneladas;
    g.usd += m.precio_t * m.toneladas;
    if (m.ultima_fecha > g.ultima_fecha) g.ultima_fecha = m.ultima_fecha;
    grupos.set(clave, g);
  }
  return [...grupos.values()].map(({ usd, ...g }) => {
    const precio = g.toneladas > 0 ? Math.round((usd / g.toneladas) * 100) / 100 : 0;
    const otroDestino = !LUGARES_COMPARABLES.has(g.lugar) && !['FCA', 'EXW'].includes(g.incoterm);
    const vigilar = !g.propia && !otroDestino && ref != null && g.toneladas >= 100 && precio < ref * (1 - r.umbral / 100);
    return { ...g, toneladas: Math.round(g.toneladas * 10) / 10, precio_t: precio, otroDestino, vigilar };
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
  estado: 'borrador' | 'revisado' | 'error';
  modelo: string | null;
  resumen: string | null;
  tendencia: 'sube' | 'baja' | 'estable' | 'sin_datos' | null;
  tendencia_detalle: string | null;
  competidores: { marca: string; incoterm: string; lugar: string; precio_t: number | null; comentario: string }[];
  sugerencias: { incoterm: string; precio_minimo: number; precio_maximo: number; justificacion: string }[];
  riesgos: string[];
  confianza: 'alta' | 'media' | 'baja' | null;
  error: string | null;
  creado_en: string;
  actualizado_en: string;
  revisado_por: string | null;
  revisado_en: string | null;
  comentario: string | null;
}
export const COLUMNAS_ANALISIS = 'id, semana_hasta, estado, modelo, resumen, tendencia, tendencia_detalle, competidores, sugerencias, riesgos, confianza, error, creado_en, actualizado_en, revisado_por, revisado_en, comentario';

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
