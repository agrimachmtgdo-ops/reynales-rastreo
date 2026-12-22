/**
 * L2 · Kardex general de lotes: todos los movimientos de todos los lotes, con el saldo del lote después de cada
 * movimiento, totales del período y aviso de ajustes que repiten una carga. Funciones puras, sin base de datos.
 */
// Copia de saldoTexto (lotesProducidos) para que este archivo no importe valores y se pruebe con node --test.
const UNIDAD: Record<string, string> = { saco_50: 'sacos', saco_40: 'sacos', big_bag_1200: 'big bags' };
function saldoTexto(presentacion: string, unidades: number | null, kg: number): string {
  if (presentacion === 'granel' || unidades == null) return `${Number(kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
  const unidad = unidades === 1 ? (presentacion === 'big_bag_1200' ? 'big bag' : 'saco') : (UNIDAD[presentacion] ?? 'unidades');
  return `${unidades.toLocaleString('es-BO')} ${unidad}`;
}

export type ClaseKardex = 'terminado' | 'materia' | 'todos';

export interface FiltrosKardex {
  desde: string;
  hasta: string;
  clase: ClaseKardex;
  producto: string | null;
  lote: string;
  tipo: string | null;
  usuario: string | null;
  soloAjustes: boolean;
}

export interface MovimientoKardex {
  id: string;
  lote_id: string;
  tipo: string;
  motivo_tipo: string | null;
  unidades: number | null;
  kg: number;
  motivo: string | null;
  creado_en: string;
  registrado_por: string | null;
  usuario: { nombre: string | null } | null;
  lote: { codigo: string; presentacion: string; clase: string; producto_id: string; producto: { nombre: string } | null } | null;
  asignacion: { mision: { codigo: string; etapa: string } | null } | null;
  evento: { turno: { fecha: string; plantilla: { nombre: string } | null; linea: { nombre: string } | null } | null } | null;
}

export interface FilaKardex {
  m: MovimientoKardex;
  /** Saldo del lote justo después de este movimiento. */
  saldoKg: number;
  saldoUnidades: number | null;
  /** Ajuste negativo con los mismos kg que una carga del mismo lote: posible doble descuento. */
  dobleDescuento: boolean;
}

export interface TotalesKardex {
  entradasKg: number; entradas: number;
  salidasKg: number; salidas: number;
  ajustes: number; ajustesMasKg: number; ajustesMenosKg: number; ajustesError: number;
  saldoCierreKg: number; saldoCierreUnidades: number; lotesConSaldo: number;
}

const r1 = (n: number) => Math.round(n * 10) / 10;

/** Inicio del día en La Paz (UTC−4, sin horario de verano) como instante ISO. */
export const inicioDiaBolivia = (d: string) => new Date(`${d}T04:00:00.000Z`).toISOString();
export const finDiaBolivia = (d: string) => new Date(Date.parse(`${d}T04:00:00.000Z`) + 86_400_000).toISOString();

/** «MAL LLENADO», «Error»…: ajustes que corrigen un registro y no una pérdida o ganancia física. */
const PALABRAS_ERROR = /\b(error|erro|equivoc|mal (llenad|registr|carg)|correcci|corrige|corregir|actualizaci)/i;
export const esCorreccion = (m: Pick<MovimientoKardex, 'tipo' | 'motivo_tipo' | 'motivo'>) =>
  m.tipo === 'correccion' || (m.tipo === 'ajuste' && (m.motivo_tipo === 'otro' || PALABRAS_ERROR.test(m.motivo ?? '')));
/** Ajustes y correcciones (L1) cuentan juntos en el kardex. */
export const esAjuste = (tipo: string) => tipo === 'ajuste' || tipo === 'correccion';

/**
 * movs: todos los movimientos de los lotes del alcance hasta el fin del período, en cualquier orden.
 * Devuelve las filas del período que pasan los filtros (más reciente primero) y los totales.
 */
export function calcularKardex(movs: MovimientoKardex[], f: FiltrosKardex): { filas: FilaKardex[]; totales: TotalesKardex } {
  const orden = [...movs].sort((a, b) => a.creado_en.localeCompare(b.creado_en) || a.id.localeCompare(b.id));
  const desde = inicioDiaBolivia(f.desde);
  const hasta = finDiaBolivia(f.hasta);
  const kg = new Map<string, number>();
  const unid = new Map<string, number | null>();
  const presentacion = new Map<string, string>();
  // kg de cada carga por lote, para reconocer un ajuste que la repite.
  const cargas = new Map<string, Set<number>>();
  for (const m of orden) {
    if (m.tipo === 'carga') {
      if (!cargas.has(m.lote_id)) cargas.set(m.lote_id, new Set());
      cargas.get(m.lote_id)!.add(Math.abs(r1(Number(m.kg))));
    }
  }
  const filas: FilaKardex[] = [];
  for (const m of orden) {
    if (m.creado_en >= hasta) continue;
    const k = r1((kg.get(m.lote_id) ?? 0) + Number(m.kg));
    kg.set(m.lote_id, k);
    presentacion.set(m.lote_id, m.lote?.presentacion ?? 'granel');
    const granel = (m.lote?.presentacion ?? 'granel') === 'granel';
    const u = granel ? null : (unid.get(m.lote_id) ?? 0) + (m.unidades ?? 0);
    unid.set(m.lote_id, u);
    if (m.creado_en < desde) continue;
    if (f.soloAjustes && !esAjuste(m.tipo)) continue;
    if (f.tipo && m.tipo !== f.tipo) continue;
    if (f.usuario && m.registrado_por !== f.usuario) continue;
    const doble = m.tipo === 'ajuste' && Number(m.kg) < 0 && (cargas.get(m.lote_id)?.has(Math.abs(r1(Number(m.kg)))) ?? false);
    filas.push({ m, saldoKg: k, saldoUnidades: u, dobleDescuento: doble });
  }
  filas.reverse();
  const t: TotalesKardex = {
    entradasKg: 0, entradas: 0, salidasKg: 0, salidas: 0, ajustes: 0, ajustesMasKg: 0, ajustesMenosKg: 0, ajustesError: 0,
    saldoCierreKg: 0, saldoCierreUnidades: 0, lotesConSaldo: 0,
  };
  for (const { m } of filas) {
    const v = Number(m.kg);
    if (esAjuste(m.tipo)) {
      t.ajustes += 1;
      if (v > 0) t.ajustesMasKg += v; else t.ajustesMenosKg += -v;
      if (esCorreccion(m)) t.ajustesError += 1;
    } else if (v > 0) { t.entradas += 1; t.entradasKg += v; } else { t.salidas += 1; t.salidasKg += -v; }
  }
  for (const [id, v] of kg) {
    if (v > 0) {
      t.lotesConSaldo += 1;
      t.saldoCierreKg += v;
      t.saldoCierreUnidades += unid.get(id) ?? 0;
    }
  }
  t.entradasKg = r1(t.entradasKg); t.salidasKg = r1(t.salidasKg);
  t.ajustesMasKg = r1(t.ajustesMasKg); t.ajustesMenosKg = r1(t.ajustesMenosKg); t.saldoCierreKg = r1(t.saldoCierreKg);
  return { filas, totales: t };
}

/** «+15 sacos» / «−174 sacos» / «+1.250 kg». */
export function cantidadMovimiento(m: MovimientoKardex): string {
  const v = Number(m.kg);
  const signo = v > 0 ? '+' : '−';
  return `${signo}${saldoTexto(m.lote?.presentacion ?? 'granel', m.unidades == null ? null : Math.abs(m.unidades), Math.abs(v))}`;
}

/** Cantidad sin signo («15 sacos», «1.250 kg»), para las columnas Ingreso y Egreso. */
export function cantidadSinSigno(m: MovimientoKardex): string {
  return saldoTexto(m.lote?.presentacion ?? 'granel', m.unidades == null ? null : Math.abs(m.unidades), Math.abs(Number(m.kg)));
}

/** Suma de ingresos y egresos (kg) de una lista de movimientos. */
export function ingresosEgresos(movs: Pick<MovimientoKardex, 'kg'>[]): { ingresoKg: number; egresoKg: number } {
  let ingresoKg = 0; let egresoKg = 0;
  for (const m of movs) { const v = Number(m.kg); if (v > 0) ingresoKg += v; else egresoKg -= v; }
  return { ingresoKg: Math.round(ingresoKg * 10) / 10, egresoKg: Math.round(egresoKg * 10) / 10 };
}

/** Detalle del origen: misión de la carga o turno del envasado/consumo. */
export function detalleMovimiento(m: MovimientoKardex): string {
  const mision = m.asignacion?.mision;
  if (mision) return `${mision.codigo}${mision.etapa ? ` · ${mision.etapa.replace(/_/g, ' ')}` : ''}`;
  const t = m.evento?.turno;
  if (t) return `Turno ${t.plantilla?.nombre ?? ''} ${t.fecha.slice(8, 10)}/${t.fecha.slice(5, 7)}/${t.fecha.slice(0, 4)}${t.linea?.nombre ? ` · ${t.linea.nombre}` : ''}`.replace(/\s+/g, ' ');
  return '';
}

export const kgTexto = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;

/** Lee los filtros de la URL; por defecto los últimos 7 días. */
export function leerFiltrosKardex(p: Record<string, string | undefined>, hoy: string): FiltrosKardex {
  const fechaOk = (d: string | undefined) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : null);
  const restar = (d: string, n: number) => {
    const x = new Date(`${d}T12:00:00Z`); x.setUTCDate(x.getUTCDate() - n); return x.toISOString().slice(0, 10);
  };
  let desde = fechaOk(p.desde) ?? restar(hoy, 6);
  let hasta = fechaOk(p.hasta) ?? hoy;
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  const uuid = (v: string | undefined) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);
  const clase: ClaseKardex = p.clase === 'materia' || p.clase === 'todos' ? p.clase : 'terminado';
  return {
    desde, hasta, clase,
    producto: uuid(p.producto),
    lote: (p.lote ?? '').toUpperCase().replace(/[^A-Z0-9./-]/g, '').slice(0, 40),
    tipo: p.tipo && /^[a-z_]{3,30}$/.test(p.tipo) ? p.tipo : null,
    usuario: uuid(p.usuario),
    soloAjustes: p.ajustes === '1',
  };
}

/** La misma búsqueda como texto de URL (para Excel, PDF y atajos). */
export function consultaKardex(f: FiltrosKardex, cambios: Partial<Record<keyof FiltrosKardex, string | boolean | null>> = {}): string {
  const d = { ...f, ...cambios } as FiltrosKardex;
  const q = new URLSearchParams();
  q.set('desde', d.desde); q.set('hasta', d.hasta);
  if (d.clase !== 'terminado') q.set('clase', d.clase);
  if (d.producto) q.set('producto', d.producto);
  if (d.lote) q.set('lote', d.lote);
  if (d.tipo) q.set('tipo', d.tipo);
  if (d.usuario) q.set('usuario', d.usuario);
  if (d.soloAjustes) q.set('ajustes', '1');
  return q.toString();
}

export interface ResumenLoteKardex {
  lote_id: string; codigo: string; producto: string; presentacion: string;
  inicialKg: number; entradasKg: number; salidasKg: number; ajustesKg: number; ajustes: number; finalKg: number;
}

/** Por lote: saldo al inicio del período, entradas, salidas, ajustes y saldo al cierre (cuadra: inicial + E − S ± A = final). */
export function resumenPorLote(movs: MovimientoKardex[], f: FiltrosKardex): ResumenLoteKardex[] {
  const desde = inicioDiaBolivia(f.desde);
  const hasta = finDiaBolivia(f.hasta);
  const r = new Map<string, ResumenLoteKardex>();
  for (const m of movs) {
    if (m.creado_en >= hasta) continue;
    let x = r.get(m.lote_id);
    if (!x) {
      x = { lote_id: m.lote_id, codigo: m.lote?.codigo ?? '', producto: m.lote?.producto?.nombre ?? '', presentacion: m.lote?.presentacion ?? 'granel',
        inicialKg: 0, entradasKg: 0, salidasKg: 0, ajustesKg: 0, ajustes: 0, finalKg: 0 };
      r.set(m.lote_id, x);
    }
    const v = Number(m.kg);
    x.finalKg += v;
    if (m.creado_en < desde) { x.inicialKg += v; continue; }
    if (esAjuste(m.tipo)) { x.ajustesKg += v; x.ajustes += 1; } else if (v > 0) x.entradasKg += v; else x.salidasKg += -v;
  }
  return [...r.values()]
    .map((x) => ({ ...x, inicialKg: r1(x.inicialKg), entradasKg: r1(x.entradasKg), salidasKg: r1(x.salidasKg), ajustesKg: r1(x.ajustesKg), finalKg: r1(x.finalKg) }))
    .filter((x) => x.inicialKg !== 0 || x.entradasKg !== 0 || x.salidasKg !== 0 || x.ajustesKg !== 0 || x.finalKg !== 0)
    .sort((a, b) => a.producto.localeCompare(b.producto, 'es') || a.codigo.localeCompare(b.codigo, 'es'));
}
