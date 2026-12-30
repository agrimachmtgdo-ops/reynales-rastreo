/**
 * Almacenes v2.0 · Existencias por producto y lugar, y cálculo de lo recibido. Funciones puras, sin base de datos.
 * Reglas del diseño: no se suman kilos con unidades, lo que nadie ubicó se dice, y un lugar vacío no es un dato que falta.
 */
export interface LugarLote { sector_id: string; nave: string; sector: string; kg: number; unidades: number; parciales: { id: string; kg: number }[] }
export interface LoteExistencia {
  lote_id: string; codigo: string; producto_id: string; producto: string; base_id: string; base: string; calibre: string | null;
  clase: string; tipo_material: string | null; presentacion: string; kg_unidad: number | null; estado: string; vence: string | null; fecha_produccion: string | null;
  silo: string | null; silo_id: string | null; nave: string | null; kg: number; unidades: number | null;
  lugares: LugarLote[]; parciales_sin_lugar: { id: string; kg: number }[];
  entrega_kg: number; entrega_unidades: number; directa_kg: number; directa_unidades: number; origen_por_confirmar: boolean;
  patio_kg: number | null; retenido_kg: number | null; reservado_kg: number | null; disponible_kg: number | null; impedimento: string | null;
  comprobado: { en: string; metodo: string } | null;
}
export interface RespuestaExistencias { corte: string; actual: boolean; inicio: string | null; lotes: LoteExistencia[] }

const r1 = (n: number) => Math.round(n * 10) / 10;
const n1 = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });
export const kg = (n: number) => `${n1(r1(n))} kg`;
const UNIDADES: Record<string, [string, string]> = { saco_50: ['saco de 50 kg', 'sacos de 50 kg'], saco_40: ['saco de 40 kg', 'sacos de 40 kg'], big_bag_1200: ['big bag', 'big bags'] };
export const envases = (presentacion: string, n: number) => `${Number(n).toLocaleString('es-BO')} ${(UNIDADES[presentacion] ?? ['envase', 'envases'])[n === 1 ? 0 : 1]}`;

// ─── Categorías ───────────────────────────────────────────────────────────────────────────────────────────────────
export const CATEGORIAS = [
  { id: 'materia', nombre: 'Materias primas' }, { id: 'ingrediente', nombre: 'Ingredientes' }, { id: 'terminado', nombre: 'Productos terminados' },
  { id: 'descarte', nombre: 'Subproductos y descartes' }, { id: 'empaque', nombre: 'Materiales de empaque' }, { id: 'auxiliar', nombre: 'Insumos auxiliares' },
] as const;
export type Categoria = (typeof CATEGORIAS)[number]['id'];
/** El ERP todavía no lleva existencias de estas dos: se dice, no se muestra cero. */
export const SIN_LIBRO: Categoria[] = ['empaque', 'auxiliar'];
export function categoriaDe(tipo: string | null, clase: string): Categoria {
  switch (tipo ?? clase) {
    case 'materia_prima': return 'materia';
    case 'aditivo': case 'ingrediente': return 'ingrediente';
    case 'subproducto': case 'merma': case 'descarte': return 'descarte';
    case 'empaque': return 'empaque';
    case 'auxiliar': case 'insumo': return 'auxiliar';
    default: return 'terminado';
  }
}

// ─── Partes de un lote: cada kilo en un solo lugar ────────────────────────────────────────────────────────────────
export type TipoParte = 'silo' | 'sector' | 'nave' | 'entrega' | 'directa' | 'sin';
export interface ParteLote { tipo: TipoParte; clave: string; lugar: string; nave: string | null; sector_id: string | null; kg: number; unidades: number | null; parciales: { id: string; kg: number }[] }

export function partesLote(l: LoteExistencia): ParteLote[] {
  const granel = l.presentacion === 'granel', un = (n: number) => (granel ? null : n);
  if (l.silo) return [{ tipo: 'silo', clave: `silo:${l.silo}`, lugar: `Silo ${l.silo}`, nave: null, sector_id: null, kg: r1(l.kg), unidades: un(l.unidades ?? 0), parciales: [] }];
  const p: ParteLote[] = l.lugares.map((x) => ({ tipo: 'sector', clave: `sector:${x.sector_id}`, lugar: `${x.nave} · ${x.sector}`, nave: x.nave, sector_id: x.sector_id, kg: r1(x.kg), unidades: un(x.unidades), parciales: x.parciales }));
  const hay = (k: number, u: number) => Math.abs(k) > 0.05 || (!granel && u !== 0);
  if (hay(l.entrega_kg, l.entrega_unidades)) p.push({ tipo: 'entrega', clave: 'entrega', lugar: 'En entrega de Producción', nave: null, sector_id: null, kg: r1(l.entrega_kg), unidades: un(l.entrega_unidades), parciales: [] });
  if (hay(l.directa_kg, l.directa_unidades)) p.push({ tipo: 'directa', clave: 'directa', lugar: 'Destinado a carga directa', nave: null, sector_id: null, kg: r1(l.directa_kg), unidades: un(l.directa_unidades), parciales: [] });
  const resto = r1(l.kg - p.reduce((t, x) => t + x.kg, 0)), ru = (l.unidades ?? 0) - p.reduce((t, x) => t + (x.unidades ?? 0), 0);
  // La nave escrita al envasar o liberar se respeta; el sector no se supone.
  if (hay(resto, ru)) {
    p.push(l.nave ? { tipo: 'nave', clave: `nave:${l.nave}`, lugar: `${l.nave}, sector por confirmar`, nave: l.nave, sector_id: null, kg: resto, unidades: un(ru), parciales: l.parciales_sin_lugar }
      : { tipo: 'sin', clave: 'sin', lugar: 'Ubicación por confirmar', nave: null, sector_id: null, kg: resto, unidades: un(ru), parciales: l.parciales_sin_lugar });
  }
  return p;
}

/** ¿Los kilos de esa parte son los de sus envases completos más sus parciales? A granel no hay envases que contrastar. */
const cuadra = (l: LoteExistencia, p: ParteLote): boolean => l.presentacion === 'granel' || !l.kg_unidad || p.unidades == null
  || Math.abs((p.unidades - p.parciales.length) * l.kg_unidad + p.parciales.reduce((t, x) => t + Number(x.kg), 0) - p.kg) <= 0.5;

/** Por qué una cifra no se puede dar por cierta. Vacío = nada que verificar. */
export function porVerificar(l: LoteExistencia): string[] {
  const m: string[] = [];
  if (l.kg < -0.05 || (l.unidades ?? 0) < 0) m.push('Saldo negativo en libros');
  const partes = partesLote(l);
  for (const p of partes.filter((x) => !cuadra(l, x))) {
    m.push(`Conteo pendiente: ${kg(p.kg)}${partes.length > 1 ? ` en ${p.tipo === 'entrega' ? 'entrega' : p.lugar}` : ''} no corresponden a ${envases(l.presentacion, p.unidades ?? 0)}`);
  }
  if (l.origen_por_confirmar) m.push('Una salida sin sector de origen');
  return m;
}
/** Completos y parciales de una parte. Con conteo pendiente no se afirman envases completos. */
export function detalleEnvases(l: LoteExistencia, p: ParteLote): string {
  if (l.presentacion === 'granel' || p.unidades == null) return 'Granel';
  const np = p.parciales.length, texto = `${envases(l.presentacion, p.unidades - np)}${np ? ` + ${np} ${np === 1 ? 'parcial' : 'parciales'} (${p.parciales.map((x) => kg(x.kg)).join(', ')})` : ''}`;
  return !cuadra(l, p) ? `${envases(l.presentacion, p.unidades)} en libros, por contar` : texto;
}

// ─── Filtros y filas por producto ─────────────────────────────────────────────────────────────────────────────────
export interface FiltrosExistencias { q: string; categoria: Categoria | ''; ubicacion: string; presentacion: string; corte: string }
export function leerFiltrosExistencias(p: Record<string, string | undefined>): FiltrosExistencias {
  const cat = CATEGORIAS.find((c) => c.id === p.categoria)?.id ?? '';
  return {
    q: (p.q ?? '').replace(/[^\p{L}\p{N} ./:-]/gu, '').trim().slice(0, 40), categoria: cat,
    ubicacion: p.ubicacion && /^(sin|entrega|directa|sector:[0-9a-f-]{36}|silo:.{1,30}|nave:.{1,40})$/i.test(p.ubicacion) ? p.ubicacion : '',
    presentacion: ['saco_50', 'saco_40', 'big_bag_1200', 'granel'].includes(p.presentacion ?? '') ? p.presentacion! : '',
    corte: p.corte && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(p.corte) ? p.corte : '',
  };
}
export function consultaExistencias(f: FiltrosExistencias, mas: Record<string, string> = {}): string {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries({ ...f, ...mas })) if (v) q.set(k, v);
  return q.toString();
}
const llano = (s: string) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
const enLugar = (p: ParteLote, u: string) => !u || p.clave === u || (u.startsWith('nave:') && p.nave != null && llano(p.nave) === llano(u.slice(5)));

export interface LoteFila { l: LoteExistencia; partes: ParteLote[]; kg: number; unidades: number | null; verificar: string[] }
export interface FilaProducto {
  id: string; nombre: string; calibre: boolean; categoria: Categoria; granelKg: number; envasadoKg: number; totalKg: number;
  /** Envases por presentación; nunca se suman entre sí ni con kilos. */
  envases: { presentacion: string; unidades: number }[]; sinUbicarKg: number; verificar: number; lotes: LoteFila[];
}
export interface ResumenExistencias { filas: FilaProducto[]; granelKg: number; envasadoKg: number; totalKg: number; entregaKg: number; directaKg: number; patioKg: number | null; sinUbicarKg: number; lotes: number; verificar: number }

export function resumirExistencias(lotes: LoteExistencia[], f: FiltrosExistencias): ResumenExistencias {
  const q = llano(f.q), filas = new Map<string, FilaProducto>();
  let patio: number | null = null, entrega = 0, directa = 0;
  for (const l of lotes) {
    const categoria = categoriaDe(l.tipo_material, l.clase);
    if (f.categoria && categoria !== f.categoria) continue;
    if (f.presentacion && l.presentacion !== f.presentacion) continue;
    if (q && ![l.codigo, l.producto, l.base].some((x) => llano(x).includes(q))) continue;
    // Lo cargado sin salida ya no está en ningún lugar de la planta: solo se suma sin filtro de lugar.
    if (l.patio_kg != null && !f.ubicacion) patio = r1((patio ?? 0) + Number(l.patio_kg));
    const partes = partesLote(l).filter((p) => enLugar(p, f.ubicacion));
    if (!partes.length) continue;
    // La soya para leche va por calibre: no se junta con la soya de otro calibre ni con la industrial.
    const id = l.calibre ? l.producto_id : l.base_id, nombre = l.calibre ? l.producto : l.base;
    const x = filas.get(id) ?? { id, nombre, calibre: !!l.calibre, categoria, granelKg: 0, envasadoKg: 0, totalKg: 0, envases: [], sinUbicarKg: 0, verificar: 0, lotes: [] };
    filas.set(id, x);
    const k = r1(partes.reduce((t, p) => t + p.kg, 0)), u = l.presentacion === 'granel' ? null : partes.reduce((t, p) => t + (p.unidades ?? 0), 0);
    if (u == null) x.granelKg = r1(x.granelKg + k);
    else {
      x.envasadoKg = r1(x.envasadoKg + k);
      const e = x.envases.find((y) => y.presentacion === l.presentacion);
      if (e) e.unidades += u; else x.envases.push({ presentacion: l.presentacion, unidades: u });
    }
    x.totalKg = r1(x.granelKg + x.envasadoKg);
    x.sinUbicarKg = r1(x.sinUbicarKg + partes.filter((p) => p.tipo === 'nave' || p.tipo === 'sin').reduce((t, p) => t + p.kg, 0));
    entrega = r1(entrega + partes.filter((p) => p.tipo === 'entrega').reduce((t, p) => t + p.kg, 0));
    directa = r1(directa + partes.filter((p) => p.tipo === 'directa').reduce((t, p) => t + p.kg, 0));
    const verificar = porVerificar(l);
    if (verificar.length) x.verificar += 1;
    x.lotes.push({ l, partes, kg: k, unidades: u, verificar });
  }
  const orden = CATEGORIAS.map((c) => c.id as string), v = [...filas.values()].sort((a, b) => orden.indexOf(a.categoria) - orden.indexOf(b.categoria) || a.nombre.localeCompare(b.nombre, 'es'));
  const suma = (k: 'granelKg' | 'envasadoKg' | 'totalKg' | 'sinUbicarKg' | 'verificar') => r1(v.reduce((t, x) => t + x[k], 0));
  return { filas: v, granelKg: suma('granelKg'), envasadoKg: suma('envasadoKg'), totalKg: suma('totalKg'), sinUbicarKg: suma('sinUbicarKg'), verificar: suma('verificar'), entregaKg: entrega, directaKg: directa, patioKg: patio, lotes: v.reduce((t, x) => t + x.lotes.length, 0) };
}

/** Lugares que existen en la respuesta más los sectores registrados, para el filtro. */
export function lugaresFiltro(lotes: LoteExistencia[], sectores: { id: string; nave: string; sector: string }[]): { grupo: string; opciones: { id: string; nombre: string }[] }[] {
  const partes = lotes.flatMap(partesLote), u = (x: string[]) => [...new Set(x)].sort((a, b) => a.localeCompare(b, 'es'));
  return [
    { grupo: 'Silos', opciones: u(partes.filter((p) => p.tipo === 'silo').map((p) => p.clave)).map((id) => ({ id, nombre: `Silo ${id.slice(5)}` })) },
    { grupo: 'Naves', opciones: u([...partes.map((p) => p.nave).filter((x): x is string => !!x), ...sectores.map((s) => s.nave)]).map((n) => ({ id: `nave:${n}`, nombre: n })) },
    { grupo: 'Sectores', opciones: sectores.map((s) => ({ id: `sector:${s.id}`, nombre: `${s.nave} · ${s.sector}` })) },
    { grupo: 'Sin nave', opciones: [{ id: 'sin', nombre: 'Ubicación por confirmar' }, { id: 'entrega', nombre: 'En entrega de Producción' }] },
  ].filter((g) => g.opciones.length);
}

// ─── Documentos pendientes y operaciones ──────────────────────────────────────────────────────────────────────────
export interface LotePendiente { lote_id: string; codigo: string; unidades: number; kg: number; origen: string | null }
export interface DocumentoPendiente {
  clase: 'ingreso' | 'embodegamiento'; documento_tipo: 'envasado' | 'evento' | 'movimiento'; documento_id: string; documento: string; creado_en: string; ocurrido_en: string;
  unidades: number; kg: number; producto_id: string; producto: string; presentacion: string; kg_unidad: number | null; entrego_id: string | null; entrego: string | null; nave: string | null; lotes: LotePendiente[];
}
export interface OrigenPendiente { movimiento_id: string; lote_id: string; codigo: string; producto: string; presentacion: string; tipo: string; unidades: number | null; kg: number; creado_en: string; documento: string }
export interface BasculaReciente { id: string; ticket: string | null; salida_en: string | null; fecha: string; neto_kg: number | null; lote: string; lote_id: string; producto: string; silo: string | null }
export interface PendientesAlmacen { inicio: string | null; documentos: DocumentoPendiente[]; origenes: OrigenPendiente[]; basculas: BasculaReciente[]; destinos: { tipo: 'camion' | 'nota'; id: string; texto: string }[] }

export type MetodoRecepcion = 'individual' | 'nominal' | 'muestreo';
export const METODOS_RECEPCION: { id: MetodoRecepcion; nombre: string; ayuda: string }[] = [
  { id: 'individual', nombre: 'Individual', ayuda: 'Se pesa cada envase o todo el lote en la balanza.' },
  { id: 'nominal', nombre: 'Nominal', ayuda: 'Se cuentan los envases. No mide los kilos.' },
  { id: 'muestreo', nombre: 'Muestreo', ayuda: 'Se pesan algunos envases y se calcula el resto.' },
];
export interface Recibido { metodo: MetodoRecepcion; completos: number; parciales: number[]; pesos: number[]; totalKg: number | null; muestraN: number | null; muestraKg: number | null }

/** Lo que se va a confirmar, antes de enviarlo. La base repite el cálculo y manda. */
export function calcularRecibido(r: Recibido, kgUnidad: number, esperado?: { unidades: number; kg: number }): { unidades: number; kg: number | null; error: string | null } {
  const unidades = r.completos + r.parciales.length, parc = r1(r.parciales.reduce((t, x) => t + x, 0));
  const mal = (error: string) => ({ unidades, kg: null, error });
  if (!Number.isInteger(r.completos) || r.completos < 0) return mal('Los envases completos van en números enteros.');
  if (unidades === 0) return mal('Escriba cuántos envases recibió.');
  if (r.metodo === 'nominal') {
    const nominal = r1(r.completos * kgUnidad + parc);
    return { unidades, kg: esperado && unidades === esperado.unidades && !r.parciales.length ? r1(esperado.kg) : nominal, error: null };
  }
  if (r.metodo === 'muestreo') {
    if (r.completos === 0) return { unidades, kg: parc, error: null };
    if (!r.muestraN || !Number.isInteger(r.muestraN) || r.muestraN > r.completos) return mal(`La muestra va de 1 a ${r.completos} envases completos.`);
    if (!r.muestraKg || r.muestraKg <= 0) return mal('Escriba el peso neto de la muestra.');
    return { unidades, kg: r1(parc + (r.completos * r.muestraKg) / r.muestraN), error: null };
  }
  if (r.pesos.length) return r.pesos.length === unidades ? { unidades, kg: r1(r.pesos.reduce((t, x) => t + x, 0)), error: null } : mal(`Hay ${r.pesos.length} pesos y ${unidades} envases: deben coincidir.`);
  return r.totalKg && r.totalKg > 0 ? { unidades, kg: r1(r.totalKg), error: null } : mal('Escriba el peso neto total o el peso de cada envase.');
}

/** Lista de pesos escrita con espacios, punto y coma o renglones: «49,8 50 50,2». null si algo no es un número. */
export function leerPesos(texto: string): number[] | null {
  const v = texto.trim().split(/[\s;]+/).filter(Boolean).map((x) => Number(x.replace(',', '.')));
  return v.some((x) => !Number.isFinite(x) || x <= 0) ? null : v;
}

/** Diferencia entre lo recibido y lo declarado, en palabras. */
export function textoDiferencia(presentacion: string, du: number, dkg: number): string | null {
  const p: string[] = [];
  if (du) p.push(`${du > 0 ? 'sobran' : 'faltan'} ${envases(presentacion, Math.abs(du))}`);
  if (Math.abs(dkg) > 0.05) p.push(`${dkg > 0 ? 'sobran' : 'faltan'} ${kg(Math.abs(dkg))}`);
  return p.length ? p.join(' y ') : null;
}
export const NOMBRE_OPERACION: Record<string, string> = { ingreso: 'Ingreso', transferencia: 'Transferencia', embodegamiento: 'Embodegamiento', origen: 'Origen confirmado' };
/** Se registró más de dos horas después de ocurrir. */
export const esTardia = (ocurrido: string, registrado: string) => Date.parse(registrado) - Date.parse(ocurrido) > 2 * 3_600_000;
