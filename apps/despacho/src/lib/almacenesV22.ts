/**
 * Almacenes V2.2 · Cálculos de pantalla, puros y sin base de datos. La base manda: aquí solo se ordena lo que ella devuelve.
 * Cada unidad cae en una sola situación: disponible, apartada, parcial o en revisión. No se suman unidades con kilos.
 */
import { categoriaDe, detalleEnvases, kg, partesLote, type Categoria, type LoteExistencia, type ParteLote } from './almacenes.ts';

export interface ConteoAbierto { id: string; codigo: string; sectores: string[]; silos: string[]; sin_lugar: string[] }
export interface Panorama {
  corte: string; lotes: LoteExistencia[]; ocultos: number; con_sectores: boolean; conteo: ConteoAbierto | null;
  metodos: { lote_id: string; sector_id: string | null; metodo: string }[];
  entregas: { lote_id: string; kg: number; unidades: number; clase: string }[];
  apartados: { lote_id: string; sector_id: string | null; kg: number; unidades: number | null }[];
  patio: { lote_id: string; kg: number }[];
}
const r1 = (n: number) => Math.round(n * 10) / 10;
export const llano = (s: string) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

export const CATEGORIAS_V22: { id: Categoria; nombre: string }[] = [
  { id: 'terminado', nombre: 'Productos terminados' }, { id: 'materia', nombre: 'Materias primas' }, { id: 'ingrediente', nombre: 'Ingredientes' },
  { id: 'descarte', nombre: 'Subproductos y descartes' }, { id: 'empaque', nombre: 'Materiales de empaque' }, { id: 'auxiliar', nombre: 'Insumos y materiales auxiliares' },
];
export const METODO_CORTO: Record<string, string> = { individual: 'Pesado', nominal: 'Nominal', muestreo: 'Muestreo', registrado: 'Según libros', estimado: 'Estimado', vacio: 'Vacío comprobado', silo: 'Medición de silo',
  balanza: 'Balanza', volumetrico: 'Volumétrico', visual: 'Estimación visual', bascula: 'Báscula' };
const ENVASE: Record<string, string> = { saco_50: 'Saco de 50 kg', saco_40: 'Saco de 40 kg', big_bag_1200: 'Big bag de 1.200 kg' };
export const nombreEnvase = (presentacion: string) => (presentacion === 'granel' ? 'Granel' : ENVASE[presentacion] ?? 'Envase');

export type Situacion = 'conteo' | 'restringido' | 'sin_ubicar' | 'por_contar' | 'libre';
/** Un lote en un lugar. */
export interface Renglon {
  clave: string; lote_id: string; codigo: string; grupo: string; producto: string; categoria: Categoria; presentacion: string; kgUnidad: number | null;
  tipo: ParteLote['tipo']; lugar: string; lugarClave: string; sector_id: string | null; silo_id: string | null;
  kg: number; unidades: number | null; completos: number | null; parciales: { id: string; kg: number }[]; detalle: string; metodo: string;
  situacion: Situacion; impedimento: string | null; apartadoU: number; apartadoKg: number; libres: number; libreKg: number;
}
export interface Afuera { clave: string; texto: string; lugar: string; codigo: string; producto: string; categoria: Categoria; kg: number }

/** Todos los lotes, lugar por lugar, con cada unidad en una sola situación. Lo que está en entrega o en patio va aparte. */
export function renglones(p: Panorama): { dentro: Renglon[]; afuera: Afuera[] } {
  const dentro: Renglon[] = [], afuera: Afuera[] = [];
  for (const l of p.lotes) {
    // La soya para leche va por calibre: no se junta con otro calibre ni con la industrial.
    const producto = l.calibre ? l.producto : l.base, grupo = l.calibre ? l.producto_id : l.base_id, categoria = categoriaDe(l.tipo_material, l.clase), granel = l.presentacion === 'granel', un = l.kg_unidad ?? 0;
    const patio = p.patio.filter((x) => x.lote_id === l.lote_id).reduce((t, x) => t + Number(x.kg), 0);
    if (patio > 0) afuera.push({ clave: `patio:${l.lote_id}`, texto: 'Camión en patio', lugar: 'patio', codigo: l.codigo, producto, categoria, kg: r1(patio) });
    const filas: Renglon[] = [];
    // Una devolución que todavía nadie ubicó también espera su recepción: no se cuenta como existencia del almacén.
    const vuelve = p.entregas.find((x) => x.lote_id === l.lote_id && x.clase === 'ingreso');
    if (vuelve) afuera.push({ clave: `vuelve:${l.lote_id}`, texto: 'Devolución por ubicar', lugar: 'entrega', codigo: l.codigo, producto, categoria, kg: r1(Number(vuelve.kg)) });
    for (const q0 of partesLote(l)) {
      const q = vuelve && (q0.tipo === 'nave' || q0.tipo === 'sin') ? { ...q0, kg: r1(q0.kg - Number(vuelve.kg)), unidades: q0.unidades == null ? null : q0.unidades - vuelve.unidades } : q0;
      if (q.tipo === 'entrega') { afuera.push({ clave: `entrega:${l.lote_id}`, texto: 'En entrega', lugar: 'entrega', codigo: l.codigo, producto, categoria, kg: q.kg }); continue; }
      const sinLugar = p.con_sectores && !l.silo_id && !q.sector_id && q.tipo !== 'directa';
      const lugar = q.tipo === 'nave' ? (p.con_sectores ? `${q.nave} · Sector por confirmar` : q.nave!) : q.tipo === 'sin' ? (p.con_sectores ? 'Ubicación pendiente' : 'Nave sin anotar') : q.tipo === 'silo' ? l.silo! : q.lugar;
      const contando = !!p.conteo && (q.sector_id ? p.conteo.sectores.includes(q.sector_id) : l.silo_id ? p.conteo.silos.includes(l.silo_id) : p.conteo.sin_lugar.includes(l.lote_id));
      const completos = granel ? null : (q.unidades ?? 0) - q.parciales.length, parcKg = q.parciales.reduce((t, x) => t + Number(x.kg), 0);
      const mal = !granel && un > 0 && Math.abs(completos! * un + parcKg - q.kg) > 0.5;
      const ap = p.apartados.filter((x) => x.lote_id === l.lote_id && (x.sector_id ?? null) === q.sector_id);
      const base = detalleEnvases(l, q);
      filas.push({
        clave: `${l.lote_id}:${q.clave}`, lote_id: l.lote_id, codigo: l.codigo, grupo, producto, categoria, presentacion: l.presentacion, kgUnidad: l.kg_unidad, tipo: q.tipo, lugar, lugarClave: q.tipo === 'silo' ? `silo:${l.silo_id}` : q.clave,
        sector_id: q.sector_id, silo_id: l.silo_id, kg: q.kg, unidades: q.unidades, completos, parciales: q.parciales,
        detalle: granel ? 'Granel' : mal ? `${base} · ${nombreEnvase(l.presentacion)}`
          : `${completos} ${completos === 1 ? 'completo' : 'completos'}${q.parciales.length ? ` + ${q.parciales.length} ${q.parciales.length === 1 ? 'parcial' : 'parciales'} (${q.parciales.map((x) => kg(x.kg)).join(', ')})` : ''} · ${nombreEnvase(l.presentacion)}`,
        metodo: METODO_CORTO[p.metodos.find((x) => x.lote_id === l.lote_id && (x.sector_id ?? null) === q.sector_id)?.metodo ?? l.comprobado?.metodo ?? 'registrado'] ?? 'Según libros',
        situacion: contando ? 'conteo' : l.impedimento || q.tipo === 'directa' ? 'restringido' : sinLugar ? 'sin_ubicar' : mal || q.kg < 0 ? 'por_contar' : 'libre', impedimento: q.tipo === 'directa' ? 'Destinado a carga directa' : l.impedimento,
        apartadoU: granel ? 0 : ap.reduce((t, x) => t + Number(x.unidades ?? 0), 0), apartadoKg: r1(ap.reduce((t, x) => t + Number(x.kg), 0)), libres: 0, libreKg: 0,
      });
    }
    // La reserva comercial del lote no dice de qué lugar sale: se descuenta una sola vez, sin contar de nuevo lo que ya apartó su carga.
    let reserva = Math.max(0, r1(Number(l.reservado_kg ?? 0) - filas.reduce((t, x) => t + x.apartadoKg, 0)));
    let retenido = l.impedimento ? 0 : Number(l.retenido_kg ?? 0);
    for (const x of [...filas].sort((a, b) => Number(b.situacion === 'libre') - Number(a.situacion === 'libre'))) {
      const util = granel ? Math.max(0, x.kg - x.apartadoKg) : Math.max(0, (x.completos ?? 0) - x.apartadoU) * un;
      const toma = granel || !un ? Math.min(util, reserva) : Math.min(util, Math.ceil(reserva / un) * un);
      if (toma > 0) { x.apartadoKg = r1(x.apartadoKg + toma); if (!granel && un) x.apartadoU += Math.round(toma / un); reserva = Math.max(0, r1(reserva - toma)); }
      if (x.situacion !== 'libre') continue;
      const resto = Math.max(0, util - toma), freno = granel || !un ? Math.min(resto, retenido) : Math.min(resto, Math.ceil(retenido / un) * un);
      retenido = Math.max(0, retenido - freno);
      x.libreKg = r1(resto - freno); x.libres = granel || !un ? 0 : Math.round(x.libreKg / un);
    }
    dentro.push(...filas.filter((x) => Math.abs(x.kg) > 0.05 || (x.unidades ?? 0) !== 0));
  }
  return { dentro, afuera };
}

export const situacionTexto = (x: Renglon): string => {
  switch (x.situacion) {
    case 'conteo': return 'En conteo';
    case 'restringido': return x.impedimento ? `Restringido · ${x.impedimento}` : 'Restringido';
    case 'sin_ubicar': return 'Ubicación pendiente';
    case 'por_contar': return 'Conteo pendiente';
    default: return x.apartadoU > 0 ? `${x.apartadoU} ${x.apartadoU === 1 ? 'apartado' : 'apartados'} · ${x.libres} completos libres` : x.apartadoKg > 0 ? `${kg(x.apartadoKg)} apartados` : 'Sin restricciones';
  }
};
/** Barra del producto: solo envases. La suma de las cuatro cifras es el envasado del producto. */
export function disponibilidad(filas: Renglon[]): { libre: number; apartado: number; parciales: number; revision: number } | null {
  const e = filas.filter((x) => x.presentacion !== 'granel');
  if (!e.length) return null;
  const s = (f: (x: Renglon) => number) => r1(e.reduce((t, x) => t + f(x), 0));
  const total = s((x) => x.kg), libre = s((x) => x.libreKg), apartado = s((x) => x.apartadoKg), parciales = s((x) => x.parciales.reduce((t, y) => t + Number(y.kg), 0));
  return { libre, apartado, parciales, revision: r1(total - libre - apartado - parciales) };
}
export interface ProductoV22 { id: string; nombre: string; categoria: Categoria; filas: Renglon[]; granel: number; envasado: number; total: number; lotes: number }
export function porProducto(filas: Renglon[], f: { q: string; categoria: string; lugar: string }): ProductoV22[] {
  const q = llano(f.q.trim()), m = new Map<string, ProductoV22>();
  for (const x of filas) {
    if ((f.categoria && x.categoria !== f.categoria) || (f.lugar && x.lugarClave !== f.lugar) || (q && !llano(`${x.producto} ${x.codigo}`).includes(q))) continue;
    const g = m.get(x.grupo) ?? { id: x.grupo, nombre: x.producto, categoria: x.categoria, filas: [], granel: 0, envasado: 0, total: 0, lotes: 0 };
    m.set(x.grupo, g); g.filas.push(x);
  }
  const orden = CATEGORIAS_V22.map((c) => c.id as string), s = (a: Renglon[]) => r1(a.reduce((t, x) => t + x.kg, 0));
  return [...m.values()].map((g) => ({ ...g, filas: g.filas.sort((a, b) => Number(b.presentacion === 'granel') - Number(a.presentacion === 'granel') || a.codigo.localeCompare(b.codigo, 'es', { numeric: true })),
    granel: s(g.filas.filter((x) => x.presentacion === 'granel')), envasado: s(g.filas.filter((x) => x.presentacion !== 'granel')), total: s(g.filas), lotes: new Set(g.filas.map((x) => x.lote_id)).size }))
    .sort((a, b) => orden.indexOf(a.categoria) - orden.indexOf(b.categoria) || b.lotes - a.lotes || a.nombre.localeCompare(b.nombre, 'es'));
}

/** Kilos escritos a la boliviana: «1.250,5» o «1250.5». Nulo si no es un número. */
export function leerKilos(t: string): number | null {
  const s = t.trim().replace(/\s/g, '');
  if (!s) return null;
  const n = /^\d{1,3}(\.\d{3})+(,\d+)?$/.test(s) ? Number(s.replaceAll('.', '').replace(',', '.')) : /^\d+([.,]\d+)?$/.test(s) ? Number(s.replace(',', '.')) : NaN;
  return Number.isFinite(n) ? n : null;
}
/** «20; 18,5» → [20, 18.5]. Nulo si alguno no se entiende. */
export function leerParciales(t: string): number[] | null {
  const v = t.split(';').map((x) => x.trim()).filter(Boolean).map(leerKilos);
  return v.every((x): x is number => x != null && x > 0) ? v : null;
}
