/**
 * Lotes → Resumen por producto: cuánto entró, cuánto salió y el saldo de cada producto (y calibre) en un período.
 * Saldo inicial + producción + inventario inicial + otros ingresos ± ajustes − salidas netas − otras salidas = saldo final.
 * Las devoluciones (sacos que se bajaron del camión) restan a lo cargado: la salida neta es lo que de verdad se fue.
 * Funciones puras, sin base de datos (se prueban en pruebas/resumenProductoLotes.test.ts).
 */

export type ClaseResumen = 'terminado' | 'subproducto';
export type PeriodoResumen = 'hoy' | 'semana' | 'mes' | 'mes_anterior' | 'rango';
export type VistaResumen = 'calibre' | 'producto';

export interface FiltrosResumen {
  periodo: PeriodoResumen;
  desde: string;
  hasta: string;
  clase: ClaseResumen;
  vista: VistaResumen;
}

/** Lo mínimo de un movimiento para el resumen. */
export interface MovResumen {
  lote_id: string;
  tipo: string;
  kg: number;
  unidades: number | null;
  creado_en: string;
  lote: { producto_id: string; presentacion: string } | null;
}

export interface ProductoResumen { id: string; nombre: string; base: string | null }

export interface CifrasResumen {
  inicialKg: number;
  produccionKg: number;
  inventarioInicialKg: number;
  /** Recepciones y otras entradas que no son producción ni inventario inicial. */
  otrosIngresosKg: number;
  ajustesMasKg: number;
  ajustesMenosKg: number;
  ajustes: number;
  /** Lo subido a camiones (en positivo). */
  cargadoKg: number;
  /** Lo que se bajó del camión (devoluciones), en positivo. */
  corregidoKg: number;
  /** Consumos, rechazos y otras salidas que no son cargas (en positivo). */
  otrasSalidasKg: number;
  finalKg: number;
  finalUnidades: number;
  lotesConSaldo: number;
  /** Saldo final calculado − saldo actual de los lotes (solo si el período llega a hoy); null si no se compara. */
  diferenciaKg: number | null;
}

export interface FilaResumen extends CifrasResumen {
  producto_id: string;
  nombre: string;
  /** «C-1», «C-1:C-2», o «Sin calibre» para el producto base cuando tiene variantes. */
  etiqueta: string;
  granel: boolean;
  ajustesAltos: boolean;
}

export interface GrupoResumen extends CifrasResumen {
  id: string;
  nombre: string;
  granel: boolean;
  ajustesAltos: boolean;
  /** Filas por calibre; vacío si el producto no tiene variantes con movimientos. */
  filas: FilaResumen[];
}

export interface ResultadoResumen {
  grupos: GrupoResumen[];
  total: CifrasResumen;
  /** Si alguna fila tiene otros ingresos u otras salidas (para mostrar esas columnas). */
  hayOtrosIngresos: boolean;
  hayOtrasSalidas: boolean;
}

const r1 = (n: number) => Math.round(n * 10) / 10;
/** Tolerancia para decir que el saldo cuadra (redondeos de 0,1 kg por movimiento). */
export const TOLERANCIA_CUADRE_KG = 1;

export const inicioDiaBolivia = (d: string) => new Date(`${d}T04:00:00.000Z`).toISOString();
export const finDiaBolivia = (d: string) => new Date(Date.parse(`${d}T04:00:00.000Z`) + 86_400_000).toISOString();

const sumarDias = (d: string, n: number) => {
  const x = new Date(`${d}T12:00:00Z`); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10);
};

/** Desde y hasta de un período rápido (semana de lunes a hoy). */
export function rangoPeriodo(periodo: Exclude<PeriodoResumen, 'rango'>, hoy: string): { desde: string; hasta: string } {
  if (periodo === 'hoy') return { desde: hoy, hasta: hoy };
  if (periodo === 'semana') {
    const dia = new Date(`${hoy}T12:00:00Z`).getUTCDay(); // 0 domingo
    return { desde: sumarDias(hoy, -((dia + 6) % 7)), hasta: hoy };
  }
  if (periodo === 'mes') return { desde: `${hoy.slice(0, 8)}01`, hasta: hoy };
  const primero = `${hoy.slice(0, 8)}01`;
  const fin = sumarDias(primero, -1);
  return { desde: `${fin.slice(0, 8)}01`, hasta: fin };
}

/** Lee los filtros de la URL; por defecto el mes en curso, producto terminado, por calibre. */
export function leerFiltrosResumen(p: Record<string, string | undefined>, hoy: string): FiltrosResumen {
  const fechaOk = (d: string | undefined) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : null);
  const clase: ClaseResumen = p.clase === 'subproducto' ? 'subproducto' : 'terminado';
  const vista: VistaResumen = p.vista === 'producto' ? 'producto' : 'calibre';
  const periodo: PeriodoResumen = p.periodo === 'hoy' || p.periodo === 'semana' || p.periodo === 'mes_anterior' || p.periodo === 'rango' ? p.periodo : 'mes';
  if (periodo !== 'rango') return { periodo, ...rangoPeriodo(periodo, hoy), clase, vista };
  let desde = fechaOk(p.desde) ?? `${hoy.slice(0, 8)}01`;
  let hasta = fechaOk(p.hasta) ?? hoy;
  if (hasta > hoy) hasta = hoy;
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  return { periodo, desde, hasta, clase, vista };
}

/** La misma consulta como texto de URL. */
export function consultaResumen(f: FiltrosResumen, cambios: Partial<FiltrosResumen> = {}): string {
  const d = { ...f, ...cambios };
  const q = new URLSearchParams();
  if (d.periodo !== 'mes') q.set('periodo', d.periodo);
  if (d.periodo === 'rango') { q.set('desde', d.desde); q.set('hasta', d.hasta); }
  if (d.clase !== 'terminado') q.set('clase', d.clase);
  if (d.vista !== 'calibre') q.set('vista', d.vista);
  return q.toString();
}

const cifrasVacias = (): CifrasResumen => ({
  inicialKg: 0, produccionKg: 0, inventarioInicialKg: 0, otrosIngresosKg: 0, ajustesMasKg: 0, ajustesMenosKg: 0, ajustes: 0,
  cargadoKg: 0, corregidoKg: 0, otrasSalidasKg: 0, finalKg: 0, finalUnidades: 0, lotesConSaldo: 0, diferenciaKg: null,
});

export const ajustesNetoKg = (c: CifrasResumen) => r1(c.ajustesMasKg - c.ajustesMenosKg);
export const salidaNetaKg = (c: CifrasResumen) => r1(c.cargadoKg - c.corregidoKg);
export const ingresosKg = (c: CifrasResumen) => r1(c.produccionKg + c.inventarioInicialKg + c.otrosIngresosKg);

/**
 * Ajustes «altos»: los kg movidos por ajustes (sumando + y −) pasan de 1.000 kg y del 10 % de lo que había o entró.
 * Señala calibres donde los saldos se corrigieron mucho a mano.
 */
export function sonAjustesAltos(c: CifrasResumen): boolean {
  const movido = c.ajustesMasKg + c.ajustesMenosKg;
  const base = c.inicialKg + ingresosKg(c);
  return movido > 1000 && movido > 0.1 * Math.max(base, 0);
}

/** Suma un movimiento del período a las cifras, según su tipo. */
function sumarMovimiento(c: CifrasResumen, tipo: string, v: number) {
  switch (tipo) {
    case 'produccion': case 'anulacion_envasado': c.produccionKg += v; break;
    case 'inventario_inicial': c.inventarioInicialKg += v; break;
    case 'recepcion': case 'anulacion': c.otrosIngresosKg += v; break;
    case 'ajuste': case 'correccion':
      c.ajustes += 1;
      if (v > 0) c.ajustesMasKg += v; else c.ajustesMenosKg -= v;
      break;
    case 'carga': c.cargadoKg -= v; break;
    case 'devolucion': c.corregidoKg += v; break;
    default: c.otrasSalidasKg -= v;
  }
}

function sumarCifras(a: CifrasResumen, b: CifrasResumen) {
  a.inicialKg += b.inicialKg; a.produccionKg += b.produccionKg; a.inventarioInicialKg += b.inventarioInicialKg;
  a.otrosIngresosKg += b.otrosIngresosKg; a.ajustesMasKg += b.ajustesMasKg; a.ajustesMenosKg += b.ajustesMenosKg; a.ajustes += b.ajustes;
  a.cargadoKg += b.cargadoKg; a.corregidoKg += b.corregidoKg; a.otrasSalidasKg += b.otrasSalidasKg;
  a.finalKg += b.finalKg; a.finalUnidades += b.finalUnidades; a.lotesConSaldo += b.lotesConSaldo;
  if (b.diferenciaKg != null) a.diferenciaKg = (a.diferenciaKg ?? 0) + b.diferenciaKg;
}

function redondear<T extends CifrasResumen>(c: T): T {
  return {
    ...c,
    inicialKg: r1(c.inicialKg), produccionKg: r1(c.produccionKg), inventarioInicialKg: r1(c.inventarioInicialKg), otrosIngresosKg: r1(c.otrosIngresosKg),
    ajustesMasKg: r1(c.ajustesMasKg), ajustesMenosKg: r1(c.ajustesMenosKg), cargadoKg: r1(c.cargadoKg), corregidoKg: r1(c.corregidoKg),
    otrasSalidasKg: r1(c.otrasSalidasKg), finalKg: r1(c.finalKg),
    diferenciaKg: c.diferenciaKg == null ? null : Math.abs(c.diferenciaKg) < TOLERANCIA_CUADRE_KG ? 0 : r1(c.diferenciaKg),
  };
}

const tieneDatos = (c: CifrasResumen) =>
  [c.inicialKg, c.produccionKg, c.inventarioInicialKg, c.otrosIngresosKg, c.ajustesMasKg, c.ajustesMenosKg, c.cargadoKg, c.corregidoKg, c.otrasSalidasKg, c.finalKg]
    .some((x) => Math.abs(x) >= 0.05);

/** «Soya en grano C-1» con base «Soya en grano» → «C-1». */
export function etiquetaCalibre(nombre: string, base: string): string {
  if (nombre.startsWith(base)) {
    const resto = nombre.slice(base.length).replace(/^[\s·:-]+/, '').trim();
    if (resto) return resto;
  }
  return nombre;
}

/**
 * movs: todos los movimientos de los lotes de la clase hasta el fin del período (también los anteriores, para el saldo inicial).
 * saldosActuales: saldo de hoy por producto (lotes_producidos.saldo_kg); si se pasa, cada fila dice si cuadra.
 */
export function resumenPorProducto(
  movs: MovResumen[], productos: ProductoResumen[], f: Pick<FiltrosResumen, 'desde' | 'hasta'>,
  saldosActuales: Map<string, number> | null = null,
): ResultadoResumen {
  const desde = inicioDiaBolivia(f.desde);
  const hasta = finDiaBolivia(f.hasta);
  const porProducto = new Map<string, CifrasResumen>();
  const porLote = new Map<string, { producto_id: string; kg: number; unidades: number; granel: boolean }>();
  const granel = new Map<string, boolean>();
  for (const m of movs) {
    if (m.creado_en >= hasta || !m.lote) continue;
    const pid = m.lote.producto_id;
    const v = Number(m.kg);
    let c = porProducto.get(pid);
    if (!c) { c = cifrasVacias(); porProducto.set(pid, c); }
    const esGranel = m.lote.presentacion === 'granel';
    granel.set(pid, (granel.get(pid) ?? true) && esGranel);
    let l = porLote.get(m.lote_id);
    if (!l) { l = { producto_id: pid, kg: 0, unidades: 0, granel: esGranel }; porLote.set(m.lote_id, l); }
    l.kg += v;
    if (!esGranel) l.unidades += m.unidades ?? 0;
    if (m.creado_en < desde) c.inicialKg += v;
    else sumarMovimiento(c, m.tipo, v);
  }
  for (const l of porLote.values()) {
    const c = porProducto.get(l.producto_id)!;
    c.finalKg += l.kg;
    if (r1(l.kg) > 0) {
      c.lotesConSaldo += 1;
      if (!l.granel) c.finalUnidades += l.unidades;
    }
  }
  if (saldosActuales) {
    const ids = new Set([...porProducto.keys(), ...saldosActuales.keys()]);
    for (const id of ids) {
      if (!porProducto.has(id)) porProducto.set(id, cifrasVacias());
      const c = porProducto.get(id)!;
      c.diferenciaKg = c.finalKg - (saldosActuales.get(id) ?? 0);
    }
  }

  const info = new Map(productos.map((p) => [p.id, p]));
  const baseDe = (id: string) => info.get(id)?.base ?? id;
  const grupos = new Map<string, GrupoResumen>();
  for (const [pid, c0] of porProducto) {
    const c = redondear(c0);
    if (!tieneDatos(c) && !c.diferenciaKg) continue;
    const bid = baseDe(pid);
    let g = grupos.get(bid);
    if (!g) {
      g = { ...cifrasVacias(), id: bid, nombre: info.get(bid)?.nombre ?? info.get(pid)?.nombre ?? 'Producto', granel: true, ajustesAltos: false, filas: [] };
      grupos.set(bid, g);
    }
    const nombre = info.get(pid)?.nombre ?? 'Producto';
    sumarCifras(g, c);
    g.granel = g.granel && (granel.get(pid) ?? true);
    g.filas.push({ ...c, producto_id: pid, nombre, etiqueta: pid === bid ? 'Sin calibre' : etiquetaCalibre(nombre, g.nombre), granel: granel.get(pid) ?? true, ajustesAltos: sonAjustesAltos(c) });
  }
  const total = cifrasVacias();
  const lista = [...grupos.values()].map((g) => {
    const r = redondear(g);
    r.ajustesAltos = sonAjustesAltos(r);
    // Un producto sin variantes con movimientos se muestra como una sola fila.
    r.filas = g.filas.length === 1 && g.filas[0]!.producto_id === g.id ? []
      : g.filas.sort((a, b) => (a.producto_id === g.id ? 1 : 0) - (b.producto_id === g.id ? 1 : 0) || (a.etiqueta.includes(':') ? 1 : 0) - (b.etiqueta.includes(':') ? 1 : 0) || a.etiqueta.localeCompare(b.etiqueta, 'es', { numeric: true }));
    sumarCifras(total, r);
    return r;
  }).sort((a, b) => b.finalKg - a.finalKg || a.nombre.localeCompare(b.nombre, 'es'));
  const todas = lista.flatMap((g) => [g, ...g.filas]);
  return {
    grupos: lista,
    total: redondear(total),
    hayOtrosIngresos: todas.some((x) => Math.abs(x.otrosIngresosKg) >= 0.05),
    hayOtrasSalidas: todas.some((x) => Math.abs(x.otrasSalidasKg) >= 0.05),
  };
}

/** «Del 01/12/2026 al 10/12/2026 · Producto terminado · por calibre». */
export function textoFiltrosResumen(f: FiltrosResumen): string {
  const fecha = (d: string) => `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
  return [`Del ${fecha(f.desde)} al ${fecha(f.hasta)}`, f.clase === 'terminado' ? 'Producto terminado' : 'Subproductos y mermas',
    f.vista === 'calibre' ? 'por calibre' : 'por producto'].join(' · ');
}

/** «54.250 kg». */
export const kgResumen = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
/** «54,3 t». */
export const tResumen = (n: number) => `${(n / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
/** Número de kg sin unidad, con signo opcional: «+ 10.450», «− 409.000», «0». */
export function numResumen(n: number, signo = false): string {
  const v = Math.round(n);
  const txt = Math.abs(v).toLocaleString('es-BO');
  if (!signo || v === 0) return v < 0 ? `− ${txt}` : txt;
  return v > 0 ? `+ ${txt}` : `− ${txt}`;
}
