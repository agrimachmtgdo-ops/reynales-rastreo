/**
 * Plan de producción · Fase 3: materia prima y clases. Funciones puras, sin base de datos.
 *
 * Materia prima: lo que sugiere el plan de cada producto se reparte entre sus líneas (por capacidad) y cada línea
 * consume su materia prima según su rendimiento (kg de producto por 100 kg de materia prima). El rechazo de una línea
 * (p. ej. el de la soya para leche) suma el mismo día a la materia prima de la línea que lo aprovecha (harina).
 * Se proyecta el stock día por día: liberado hoy, en análisis desde mañana, arribos programados en su fecha.
 *
 * Clases: lo que se planifica del producto base se reparte entre sus clases (C-1, C-2…) según cómo salió el grano
 * en los últimos 60 días, y se compara con el stock y los pedidos de cada clase.
 */
import { diasEntre, sumarDias, type LineaPlan, type PlanProducto } from './planProduccion.ts';

const EPS = 0.5;

export interface FilaMateria { producto_id: string; estado: string; kg: number }
export interface ArriboMP { id: string; producto_id: string; fecha: string; kg: number; proveedor?: string | null; nota?: string | null; creado_por?: string | null }

/** Rendimiento para planificar: el cargado; si no, el medio del rango mínimo y máximo; si no, null. */
export function rendimientoLinea(l: Pick<LineaPlan, 'rendimiento_plan_pct' | 'rendimiento_min_pct' | 'rendimiento_max_pct'>): { pct: number | null; fuente: 'cargado' | 'rango' | 'sin dato' } {
  const plan = l.rendimiento_plan_pct == null ? null : Number(l.rendimiento_plan_pct);
  if (plan != null && plan > 0) return { pct: plan, fuente: 'cargado' };
  const min = l.rendimiento_min_pct == null ? null : Number(l.rendimiento_min_pct);
  const max = l.rendimiento_max_pct == null ? null : Number(l.rendimiento_max_pct);
  if (min != null && max != null && min + max > 0) return { pct: (min + max) / 2, fuente: 'rango' };
  const uno = min ?? max;
  return uno != null && uno > 0 ? { pct: uno, fuente: 'rango' } : { pct: null, fuente: 'sin dato' };
}

export interface DiaMP { fecha: string; entradaKg: number; rechazoKg: number; consumoKg: number; stockKg: number }

export interface CoberturaMP {
  productoId: string;
  nombre: string;
  liberadoKg: number;
  /** En análisis o recepción: cuenta desde mañana. */
  enAnalisisKg: number;
  /** Arribos programados desde hoy (dentro del horizonte). */
  arribos: ArriboMP[];
  /** Arribos programados con fecha pasada que siguen sin recibirse: no se cuentan. */
  atrasados: ArriboMP[];
  lineas: string[];
  /** Consumo con el plan en los próximos 14 días. */
  consumo14Kg: number;
  dias: DiaMP[];
  /** Días que alcanza (null: alcanza todo el horizonte). */
  diasCobertura: number | null;
  faltaDesde: string | null;
  /** Mayor faltante del horizonte. */
  faltaKg: number;
}

export interface LineaMPResumen {
  lineaId: string;
  linea: string;
  productoId: string;
  materiaPrimaId: string | null;
  materiaPrima: string | null;
  rendimientoPct: number | null;
  fuenteRendimiento: 'cargado' | 'rango' | 'sin dato';
  rechazoPct: number | null;
  rechazoALinea: string | null;
}

export interface ResumenMP {
  materias: CoberturaMP[];
  lineas: LineaMPResumen[];
  /** Líneas con plan que no tienen materia prima cargada (no se puede ver si alcanza). */
  lineasSinMP: string[];
  /** Tope de toneladas libres por materia prima, por producto base (kg); sin entrada = sin tope conocido. */
  topePorProducto: Record<string, number>;
  /** Líneas cuyo rechazo va a una línea sin materia prima cargada: ese rechazo no se cuenta. */
  rechazoSinDestino: string[];
  /** Productos cuyo tope usa materia prima que otro producto también necesita (lo libre de uno baja lo del otro). */
  topeCompartido: string[];
}

/** Rendimiento que usa el plan: con rechazo cargado, rendimiento + rechazo no pasan el 100 % de lo que entra. */
function rendimientoEfectivo(l: LineaPlan): number | null {
  const cargado = rendimientoLinea(l).pct;
  const rechazoPct = Math.max(0, Number(l.rechazo_pct) || 0);
  if (!(rechazoPct > 0)) return cargado;
  return Math.max(1, Math.min(cargado ?? 100, 100 - rechazoPct));
}

/** Peso de cada línea de un producto para repartir lo que sugiere el plan (como al aprobarlo). */
function pesos(lineas: LineaPlan[]): number[] {
  const peso = lineas.map((l) => Number(l.medida_kg_dia ?? l.nominal_kg_dia ?? 0) || 0);
  const total = peso.reduce((a, b) => a + b, 0);
  return total > 0 ? peso.map((p) => p / total) : lineas.map(() => 1 / lineas.length);
}

export function coberturaMateriaPrima(args: {
  hoy: string;
  planes: PlanProducto[];
  lineas: LineaPlan[];
  /** Producto → su producto base (las presentaciones y clases suman a su base). */
  baseDe: (id: string) => string;
  nombreDe: (id: string) => string;
  materias: FilaMateria[];
  arribos: ArriboMP[];
  /** Días del tope de libres (30). */
  diasTope?: number;
}): ResumenMP {
  const { hoy, planes, baseDe, nombreDe } = args;
  const diasTope = args.diasTope ?? 30;
  const T = Math.max(0, ...planes.map((p) => p.horizonte.length));
  const fechas = Array.from({ length: T }, (_, i) => sumarDias(hoy, i));
  const lineaPorId = new Map(args.lineas.map((l) => [l.linea_id, l]));

  // Consumo y rechazo por línea y día.
  type Uso = { linea: LineaPlan; producto: string; consumo: number[]; rend: number | null };
  const usos: Uso[] = [];
  const lineasSinMP: string[] = [];
  for (const plan of planes) {
    const id = plan.producto.producto_id;
    const suyas = args.lineas.filter((l) => baseDe(l.producto_id) === id);
    if (suyas.length === 0) continue;
    const w = pesos(suyas);
    suyas.forEach((l, i) => {
      // Rendimiento más rechazo no pasan el 100 %: sin rendimiento cargado, el rechazo sale de lo que entra.
      const rend = rendimientoEfectivo(l);
      const consumo = new Array<number>(T).fill(0);
      plan.horizonte.forEach((d, t) => { consumo[t] = (d.producirKg * w[i]!) / ((rend ?? 100) / 100); });
      if (!l.materia_prima_id) { if (consumo.some((c) => c > EPS)) lineasSinMP.push(l.linea); return; }
      usos.push({ linea: l, producto: id, consumo, rend });
    });
  }

  const mpIds = new Set<string>();
  for (const u of usos) mpIds.add(baseDe(u.linea.materia_prima_id!));
  // El rechazo de una línea suma a la materia prima de la línea que lo aprovecha.
  const rechazo = new Map<string, number[]>();
  const rechazoSinDestino: string[] = [];
  for (const u of usos) {
    const pct = Number(u.linea.rechazo_pct) || 0;
    const destino = u.linea.rechazo_a_linea_id ? lineaPorId.get(u.linea.rechazo_a_linea_id) : undefined;
    if (!(pct > 0) || !u.linea.rechazo_a_linea_id) continue;
    if (!destino?.materia_prima_id) { rechazoSinDestino.push(u.linea.linea); continue; }
    const mp = baseDe(destino.materia_prima_id);
    mpIds.add(mp);
    const r = rechazo.get(mp) ?? new Array<number>(T).fill(0);
    u.consumo.forEach((c, t) => { r[t]! += (c * pct) / 100; });
    rechazo.set(mp, r);
  }

  const materias: CoberturaMP[] = [];
  const stockMP = new Map<string, number[]>();
  for (const mp of mpIds) {
    let liberadoKg = 0, enAnalisisKg = 0;
    for (const m of args.materias) {
      if (baseDe(m.producto_id) !== mp) continue;
      if (m.estado === 'liberado') liberadoKg += Number(m.kg) || 0;
      else enAnalisisKg += Number(m.kg) || 0;
    }
    const suyos = args.arribos.filter((a) => baseDe(a.producto_id) === mp);
    const atrasados = suyos.filter((a) => a.fecha < hoy);
    const arribos = suyos.filter((a) => a.fecha >= hoy && diasEntre(hoy, a.fecha) < T);
    const entrada = new Array<number>(T).fill(0);
    if (T > 1) entrada[1]! += enAnalisisKg; else if (T === 1) entrada[0]! += enAnalisisKg;
    for (const a of arribos) entrada[diasEntre(hoy, a.fecha)]! += Number(a.kg) || 0;
    const rech = rechazo.get(mp) ?? new Array<number>(T).fill(0);
    const consumo = new Array<number>(T).fill(0);
    for (const u of usos) if (baseDe(u.linea.materia_prima_id!) === mp) u.consumo.forEach((c, t) => { consumo[t]! += c; });
    const dias: DiaMP[] = [];
    const serie: number[] = [];
    let s = liberadoKg, faltaDesde: string | null = null, faltaKg = 0, diasCobertura: number | null = null;
    for (let t = 0; t < T; t++) {
      s += entrada[t]! + rech[t]! - consumo[t]!;
      serie.push(s);
      if (s < -EPS) { faltaKg = Math.max(faltaKg, -s); if (faltaDesde == null) { faltaDesde = fechas[t]!; diasCobertura = t; } }
      dias.push({ fecha: fechas[t]!, entradaKg: entrada[t]!, rechazoKg: rech[t]!, consumoKg: consumo[t]!, stockKg: s });
    }
    stockMP.set(mp, serie);
    materias.push({
      productoId: mp, nombre: nombreDe(mp), liberadoKg, enAnalisisKg, arribos, atrasados,
      lineas: usos.filter((u) => baseDe(u.linea.materia_prima_id!) === mp).map((u) => u.linea.linea),
      consumo14Kg: consumo.slice(0, 14).reduce((a, b) => a + b, 0), dias, diasCobertura, faltaDesde, faltaKg,
    });
  }
  materias.sort((a, b) => (a.faltaDesde ?? '9999').localeCompare(b.faltaDesde ?? '9999') || a.nombre.localeCompare(b.nombre));

  // Tope de libres: lo que sobra de producto terminado con el plan, más lo que se puede hacer con la materia prima que
  // sobra (el peor saldo desde el día del tope en adelante: producir más antes de esa fecha lo baja desde ahí).
  // La materia prima que comparten varios productos se reparte según lo que consume cada uno en esos días.
  // Si con el plan falta materia prima algún día, el plan ya cuenta producto que no se va a poder hacer: ese faltante
  // se descuenta del tope.
  const sobraMP = new Map<string, number>();
  const h = Math.min(Math.max(1, diasTope), T);
  for (const [mp, serie] of stockMP) {
    let peor = Infinity, peorTodo = 0;
    for (let t = h - 1; t < T; t++) peor = Math.min(peor, serie[t]!);
    for (let t = 0; t < T; t++) peorTodo = Math.min(peorTodo, serie[t]!);
    sobraMP.set(mp, (Number.isFinite(peor) ? Math.max(0, peor) : 0) + peorTodo);
  }
  const topeCompartido: string[] = [];
  const consumoTope = (u: Uso) => u.consumo.slice(0, h).reduce((a, b) => a + b, 0);
  const topePorProducto: Record<string, number> = {};
  for (const plan of planes) {
    const id = plan.producto.producto_id;
    const suyas = args.lineas.filter((l) => baseDe(l.producto_id) === id);
    if (suyas.length === 0 || suyas.some((l) => !l.materia_prima_id)) continue;
    const seg = Math.max(0, plan.producto.seguridadKg);
    let peorStock = Infinity;
    for (let t = h - 1; t < plan.horizonte.length; t++) peorStock = Math.min(peorStock, plan.horizonte[t]!.stockKg);
    let tope = Number.isFinite(peorStock) ? Math.max(0, peorStock - seg) : 0;
    // Rendimiento de cada materia prima: promedio de sus líneas pesado por capacidad (no el de la mejor línea).
    const porMP = new Map<string, number>();
    const pesoMP = new Map<string, number>();
    const w = pesos(suyas);
    suyas.forEach((l, i) => {
      const mp = baseDe(l.materia_prima_id!);
      const rend = (rendimientoEfectivo(l) ?? 100) / 100;
      porMP.set(mp, (porMP.get(mp) ?? 0) + rend * w[i]!);
      pesoMP.set(mp, (pesoMP.get(mp) ?? 0) + w[i]!);
    });
    for (const [mp, x] of porMP) porMP.set(mp, x / (pesoMP.get(mp) || 1));
    for (const [mp, rend] of porMP) {
      const quienes = usos.filter((u) => baseDe(u.linea.materia_prima_id!) === mp);
      const productos = [...new Set(quienes.map((u) => u.producto))];
      const totalC = quienes.reduce((a, u) => a + consumoTope(u), 0);
      const mio = quienes.filter((u) => u.producto === id).reduce((a, u) => a + consumoTope(u), 0);
      // Sin consumo propio en esos días, el producto puede usar todo lo que sobra, compartido con los demás.
      const parte = totalC > EPS && mio > EPS ? mio / totalC : 1;
      if (productos.some((x) => x !== id)) topeCompartido.push(plan.producto.nombre);
      tope += (sobraMP.get(mp) ?? 0) * parte * rend;
    }
    topePorProducto[id] = Math.max(0, tope);
  }

  const lineas: LineaMPResumen[] = args.lineas.map((l) => {
    const r = rendimientoLinea(l);
    return {
      lineaId: l.linea_id, linea: l.linea, productoId: baseDe(l.producto_id),
      materiaPrimaId: l.materia_prima_id ?? null, materiaPrima: l.materia_prima_id ? nombreDe(l.materia_prima_id) : null,
      rendimientoPct: r.pct, fuenteRendimiento: r.fuente,
      rechazoPct: l.rechazo_pct == null ? null : Number(l.rechazo_pct),
      rechazoALinea: l.rechazo_a_linea_id ? lineaPorId.get(l.rechazo_a_linea_id)?.linea ?? null : null,
    };
  });
  return { materias, lineas, lineasSinMP, topePorProducto, rechazoSinDestino, topeCompartido: [...new Set(topeCompartido)] };
}

export interface ClaseFila {
  productoId: string;
  nombre: string;
  liberadoKg: number;
  enProcesoKg: number;
  producido60Kg: number;
  /** Parte de lo producido en 60 días (0 a 1); null sin historial. */
  participacion: number | null;
  /** Lo que se espera de esta clase con lo que sugiere el plan en los próximos días. */
  esperadoKg: number;
  /** Pedidos de esta clase en los próximos días (incluye lo atrasado). */
  pedidosKg: number;
  /** Parte de los pedidos hechos al producto base (sin clase) que le toca a esta clase, por su participación. */
  pedidosBaseKg: number;
  /** Stock + esperado − pedidos − su parte de los pedidos sin clase. Negativo: la clase no alcanza. */
  saldoKg: number;
}

export interface ClasesProducto {
  productoId: string;
  nombre: string;
  /** Lo que sugiere el plan del producto base en los próximos días. */
  producirKg: number;
  /** Pedidos hechos al producto base sin decir la clase. */
  pedidosSinClaseKg: number;
  sinHistorial: boolean;
  clases: ClaseFila[];
}

/**
 * Plan por clase: reparte lo que sugiere el plan del producto base según cómo salió el grano en 60 días (lo
 * producido de cada clase) y lo compara con el stock y los pedidos de cada clase en los próximos `dias` días.
 */
export function planPorClase(args: {
  hoy: string;
  planes: PlanProducto[];
  productos: { id: string; nombre: string; producto_base_id: string | null; activo?: boolean }[];
  existencias: { producto_id: string; estado: string; kg: number }[];
  demanda: { producto_id: string; fecha: string | null; hasta: string | null; kg: number }[];
  producido: { producto_id: string; kg: number }[];
  dias?: number;
}): ClasesProducto[] {
  const dias = args.dias ?? 14;
  const limite = sumarDias(args.hoy, dias);
  const enPlazo = (d: { fecha: string | null; hasta: string | null }) => (d.fecha ? d.fecha < limite : d.hasta != null && d.hasta < limite);
  const salida: ClasesProducto[] = [];
  for (const plan of args.planes) {
    const base = plan.producto.producto_id;
    const clases = args.productos.filter((p) => p.producto_base_id === base);
    if (clases.length === 0) continue;
    const ids = new Set(clases.map((c) => c.id));
    const producidoDe = (id: string) => args.producido.filter((x) => x.producto_id === id).reduce((a, x) => a + (Number(x.kg) || 0), 0);
    const total60 = clases.reduce((a, c) => a + producidoDe(c.id), 0);
    const producirKg = plan.horizonte.slice(0, dias).reduce((a, d) => a + d.producirKg, 0);
    const filas: ClaseFila[] = clases.map((c) => {
      let liberadoKg = 0, enProcesoKg = 0;
      for (const e of args.existencias) {
        if (e.producto_id !== c.id) continue;
        if (e.estado === 'liberado') liberadoKg += Number(e.kg) || 0; else enProcesoKg += Number(e.kg) || 0;
      }
      const producido60Kg = producidoDe(c.id);
      const participacion = total60 > EPS ? producido60Kg / total60 : null;
      const esperadoKg = participacion == null ? 0 : producirKg * participacion;
      const pedidosKg = args.demanda.filter((d) => d.producto_id === c.id && enPlazo(d)).reduce((a, d) => a + (Number(d.kg) || 0), 0);
      return { productoId: c.id, nombre: c.nombre, liberadoKg, enProcesoKg, producido60Kg, participacion, esperadoKg, pedidosKg, pedidosBaseKg: 0,
        saldoKg: liberadoKg + enProcesoKg + esperadoKg - pedidosKg };
    }).filter((f) => f.liberadoKg + f.enProcesoKg + f.producido60Kg + f.pedidosKg > EPS || (args.productos.find((p) => p.id === f.productoId)?.activo ?? true));
    const pedidosSinClaseKg = args.demanda.filter((d) => d.producto_id === base && !ids.has(d.producto_id) && enPlazo(d)).reduce((a, d) => a + (Number(d.kg) || 0), 0);
    // Los pedidos al producto base también salen de alguna clase: se reparten por participación (sin historial, por
    // partes iguales) y se descuentan, para que el saldo de cada clase no muestre libre lo ya comprometido.
    if (pedidosSinClaseKg > EPS && filas.length > 0) {
      const sumaPart = filas.reduce((a, f) => a + (f.participacion ?? 0), 0);
      for (const f of filas) {
        f.pedidosBaseKg = pedidosSinClaseKg * (sumaPart > EPS ? (f.participacion ?? 0) / sumaPart : 1 / filas.length);
        f.saldoKg -= f.pedidosBaseKg;
      }
    }
    filas.sort((a, b) => a.nombre.localeCompare(b.nombre));
    salida.push({ productoId: base, nombre: plan.producto.nombre, producirKg, pedidosSinClaseKg, sinHistorial: total60 <= EPS, clases: filas });
  }
  return salida;
}
