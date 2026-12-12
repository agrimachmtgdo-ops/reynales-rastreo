/** Comercial → Compradores del Perú (F1b): tipos y textos de la lista y la ficha (datos de mercado_compradores y mercado_comprador). */

export const SUBPARTIDA_HARINA = '1208100000';
export const SUBPARTIDA_GRANO = '1201900000';
export const ADUANAS = ['todas', 'desaguadero', 'otras'] as const;
export type FiltroAduanas = (typeof ADUANAS)[number];
export const RELACIONES = ['todos', 'cliente', 'prospecto', 'sin_contacto'] as const;
export type FiltroRelacion = (typeof RELACIONES)[number];
export type Relacion = 'cliente' | 'prospecto' | 'sin_contacto';
export type TipoOportunidad = 'nuevo' | 'crece' | 'cliente_bajo';

export const TEXTO_ADUANAS: Record<FiltroAduanas, string> = { todas: 'Todas las aduanas', desaguadero: 'Desaguadero', otras: 'Por mar y Tacna' };
export const TEXTO_RELACION: Record<FiltroRelacion, string> = { todos: 'Todos', cliente: 'Clientes', prospecto: 'Prospectos', sin_contacto: 'Sin contacto' };
export const TEXTO_OPORTUNIDAD: Record<TipoOportunidad, string> = { cliente_bajo: 'Cliente que bajó su compra', crece: 'Crece rápido', nuevo: 'Comprador nuevo' };
/** Cuántas filas se ven antes de «Ver los N restantes». */
export const FILAS_VISIBLES = 15;
/** Toneladas de un camión (para pasar volumen a camiones). */
export const T_CAMION = 29;

export type Marca = { marca: string; toneladas: number; propia: boolean; pct?: number };
export type Oportunidad = { id: string; tipo: TipoOportunidad; ruc?: string; importador?: string | null; semana?: string; detalle: string; estado?: string; detectada_en?: string };

export type Comprador = {
  ruc: string;
  importador: string | null;
  toneladas: number;
  declaraciones: number;
  compra_mes: number;
  t_30: number;
  t_30_previos: number;
  tendencia_pct: number | null;
  fob_t: number | null;
  cif_t: number | null;
  comparable: boolean;
  primera: string | null;
  ultima: string | null;
  propia_t: number;
  marcas: Marca[];
  aduanas: { codigo: string; nombre: string }[] | null;
  relacion: Relacion;
  es_cliente_registrado: boolean;
  cliente_id: string | null;
  cliente: string | null;
  prospecto_id: string | null;
  oportunidad: Oportunidad | null;
};

export type ListaCompradores = {
  hay_datos: boolean;
  subpartida: string;
  aduanas: FiltroAduanas;
  desde?: string;
  hasta?: string;
  meses?: number;
  ultima_lectura?: string | null;
  resumen?: {
    compradores: number; toneladas: number; top10_pct: number | null; camiones_mes: number | null;
    propia_t: number; propia_pct: number | null; compradores_propia: number;
    oportunidades: number; oportunidades_por_tipo: Partial<Record<TipoOportunidad, number>>;
  };
  compradores?: Comprador[];
  oportunidades?: Oportunidad[];
};

export type Borrador = {
  id: number;
  contenido: { resumen: string; argumentos: string[]; preguntas: string[]; oferta: { titulo: string; detalle: string }; cuidados: string[] };
  datos_al: string | null;
  modelo: string | null;
  costo_usd: number | null;
  creado_en: string;
};

export type FichaComprador = {
  hay_datos: boolean;
  ruc: string;
  subpartida: string;
  subpartida_nombre?: string;
  otras_subpartidas?: unknown;
  desde?: string;
  hasta?: string;
  importador?: string | null;
  toneladas?: number;
  declaraciones?: number;
  camiones?: number;
  t_30?: number;
  t_30_previos?: number;
  tendencia_pct?: number | null;
  fob_t?: number | null;
  cif_t?: number | null;
  comparable?: boolean;
  fob_t_3sem?: number | null;
  cif_t_3sem?: number | null;
  primera?: string | null;
  ultima?: string | null;
  propia_t?: number;
  marcas?: Marca[];
  paises_origen?: { pais: string; toneladas: number }[];
  entregas?: { incoterm: string; lugar: string; toneladas: number }[];
  aduanas?: { codigo: string; nombre: string }[];
  semanas?: { semana: string; toneladas: number | null; fob_t: number | null }[];
  nuestra_lista?: { punto: 'FOB' | 'CIF'; incoterm: string; lugar: string; nuestro_precio: number | null }[];
  relacion?: Relacion;
  es_cliente_registrado?: boolean;
  cliente?: { id: string; razon_social: string } | null;
  prospecto?: { id: string; empresa: string | null; estado: string } | null;
  conversaciones?: number;
  cotizaciones?: number;
  oportunidades?: Oportunidad[];
  borrador?: Borrador | null;
};

const SIGLAS = new Set(['SAC', 'S.A.C.', 'SA', 'S.A.', 'SRL', 'S.R.L.', 'EIRL', 'E.I.R.L.', 'S.R.LTDA.', 'SRLTDA', 'SAA', 'S.A.A.', 'Y', 'E']);

/** «MUNPEC S.A.C.» → «Munpec S.A.C.»: los nombres de la SUNAT vienen en mayúsculas. */
export function nombreEmpresa(n: string | null | undefined): string {
  if (!n) return 'Sin nombre';
  return n.trim().split(/\s+/).map((p) => {
    const u = p.toUpperCase();
    if (SIGLAS.has(u)) return u === 'Y' || u === 'E' ? u.toLowerCase() : u;
    if (/^[A-Z]\.$/.test(u)) return u;
    return u.charAt(0) + u.slice(1).toLowerCase();
  }).join(' ');
}

/** «GRAN ALIMENTO» → «Gran Alimento». */
/** «S/M», «S/MARCA», «SIN MARCA», «NO TIENE», «N/A»… se muestran como «Sin marca». */
const SIN_MARCA = new Set(['SM', 'SMARCA', 'SINMARCA', 'SINMARCAS', 'NOTIENE', 'NOTIENEMARCA', 'NA', 'NINGUNA', 'GENERICO', 'GENERICA']);
export const esSinMarca = (m: string | null | undefined) => !m || SIN_MARCA.has(m.toUpperCase().normalize('NFD').replace(/[^A-Z]/g, ''));
export const nombreMarca = (m: string) => (esSinMarca(m) ? 'Sin marca' : nombreEmpresa(m));

export const toneladas = (x: number | null | undefined) => (x == null ? '—' : `${Math.round(x).toLocaleString('es-BO')} t`);
export const usd = (x: number | null | undefined) => (x == null ? '—' : Math.round(x).toLocaleString('es-BO'));
/** «2026-12-03» → «03/12». */
export const ddmm = (f: string | null | undefined) => (f ? `${f.slice(8, 10)}/${f.slice(5, 7)}` : '—');
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
/** «2026-10-05» → «5 oct». */
export const diaMes = (f: string | null | undefined) => (f ? `${Number(f.slice(8, 10))} ${MESES[Number(f.slice(5, 7)) - 1]}` : '—');

/** Tendencia de 30 días frente a los 30 anteriores: texto y sentido. */
export function tendencia(pct: number | null | undefined, t30?: number, previos?: number): { texto: string; sentido: 'sube' | 'baja' | 'igual' | 'nuevo' } {
  if (pct == null) return (t30 ?? 0) > 0 && !(previos ?? 0) ? { texto: 'Nuevo', sentido: 'nuevo' } : { texto: '—', sentido: 'igual' };
  if (Math.abs(pct) < 5) return { texto: `= ${Math.abs(Math.round(pct))} %`, sentido: 'igual' };
  return pct > 0 ? { texto: `▲ ${Math.round(pct)} %`, sentido: 'sube' } : { texto: `▼ ${Math.abs(Math.round(pct))} %`, sentido: 'baja' };
}

export const textoRelacion = (r: Relacion) => (r === 'cliente' ? 'Nos compra' : r === 'prospecto' ? 'Prospecto' : 'Sin contacto');

/** Marcas que compra, en texto corto (las 3 primeras). */
export const textoMarcas = (m: Marca[]) => m.slice(0, 3).map((x) => nombreMarca(x.marca)).join(', ') || '—';

/** Diferencia de nuestra lista frente a lo que paga: «+5 (+1,0 %)». */
export function diferencia(lista: number | null | undefined, paga: number | null | undefined): { texto: string; pct: number | null } {
  if (lista == null || paga == null || paga <= 0) return { texto: '—', pct: null };
  const d = lista - paga;
  const pct = (d / paga) * 100;
  const signo = (x: number) => (x > 0 ? '+' : x < 0 ? '−' : '');
  return { texto: `${signo(d)}${Math.abs(Math.round(d))} (${signo(pct)}${Math.abs(pct).toLocaleString('es-BO', { maximumFractionDigits: 1, minimumFractionDigits: 1 })} %)`, pct };
}

/** Producto vigilado en la SUNAT (tabla mercado_subpartidas). */
export type ProductoVigilado = { subpartida: string; nombre: string; vendemos?: boolean };

/** Subpartida pedida en la dirección (10 dígitos); sin ella, harina de soya. La base rechaza las no vigiladas. */
export const elegirSubpartida = (sub: string | null | undefined) => (sub && /^\d{10}$/.test(sub) ? sub : SUBPARTIDA_HARINA);

/** Nombre del producto en minúsculas para frases («harina de soya»). */
export const nombreProducto = (productos: ProductoVigilado[], sub: string) => {
  const n = productos.find((p) => p.subpartida === sub)?.nombre ?? sub;
  return n.charAt(0).toLowerCase() + n.slice(1);
};

/** Normaliza los parámetros de la lista. */
export function filtrosLista(sp: Record<string, string | undefined>) {
  const sub = elegirSubpartida(sp.sub);
  const aduanas: FiltroAduanas = ADUANAS.includes(sp.ad as FiltroAduanas) ? (sp.ad as FiltroAduanas) : 'desaguadero';
  const relacion: FiltroRelacion = RELACIONES.includes(sp.rel as FiltroRelacion) ? (sp.rel as FiltroRelacion) : 'todos';
  const q = (sp.q ?? '').trim();
  return { sub, aduanas, relacion, q, todos: sp.ver === 'todos' };
}

/** Filtra por relación y por nombre o RUC. */
export function filtrar(lista: Comprador[], relacion: FiltroRelacion, q: string): Comprador[] {
  const texto = q.toLowerCase();
  const dig = q.replace(/\D/g, '');
  return lista.filter((c) => (relacion === 'todos' || c.relacion === relacion)
    && (!texto || (c.importador ?? '').toLowerCase().includes(texto) || (dig.length >= 4 && c.ruc.includes(dig))));
}
