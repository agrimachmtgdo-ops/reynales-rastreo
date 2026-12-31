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
  /** «HH:MM» de La Paz; vacío = desde las 00:00 o hasta las 24:00. */
  desdeHora: string;
  hastaHora: string;
  /** Alcance por lugar: «sector:id», «silo:CÓDIGO» o «sin» (lo que nadie ubicó). Vacío = toda la planta. */
  ubicacion: string;
  /** Misión, nota de venta, turno, documento o motivo. */
  referencia: string;
}

/** Operación de Almacenes que dejó la constancia (recepción, traslado u origen confirmado). */
export interface OperacionKardex {
  documento: string; tipo: string; metodo: string; estado: string; modalidad: string; posicion: string | null; ocurrido_en: string;
  anulada_en: string | null; motivo_anulacion: string | null; entrego: string | null; recibio: string | null; anulo: string | null;
}
export interface UbicacionKardex { movimiento_id: string; sector_id: string | null; lugar: string | null; kg: number; unidades: number | null; operacion: OperacionKardex | null }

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
  nota?: { codigo: string } | null;
  corrige_id?: string | null;
  silo?: string | null;
  nave?: string | null;
  /** En qué sector entró o de cuál salió (Almacenes v2). Vacío en los movimientos anteriores. */
  lugares?: UbicacionKardex[];
  /** Traslado visto desde toda la planta: la otra mitad, de donde salió. */
  salidaDe?: MovimientoKardex;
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
  traslados: number; trasladosKg: number;
  /** Todo el alcance (lotes, producto, lugar y período), sin importar tipo, responsable ni referencia. */
  base: BaseKardex;
}
/** inicial + entradas − salidas + ajustes = final. */
export interface BaseKardex { inicialKg: number; entradasKg: number; salidasKg: number; ajustesKg: number; finalKg: number }

const r1 = (n: number) => Math.round(n * 10) / 10;

/** Inicio del día en La Paz (UTC−4, sin horario de verano) como instante ISO. */
export const inicioDiaBolivia = (d: string) => new Date(`${d}T04:00:00.000Z`).toISOString();
export const finDiaBolivia = (d: string) => new Date(Date.parse(`${d}T04:00:00.000Z`) + 86_400_000).toISOString();

/** Instantes que limitan el período, con la hora si se eligió. */
export const desdeKardex = (f: Pick<FiltrosKardex, 'desde' | 'desdeHora'>) => (f.desdeHora ? new Date(`${f.desde}T${f.desdeHora}:00-04:00`).toISOString() : inicioDiaBolivia(f.desde));
/** El minuto elegido entra completo. */
export const hastaKardex = (f: Pick<FiltrosKardex, 'hasta' | 'hastaHora'>) => (f.hastaHora ? new Date(Date.parse(`${f.hasta}T${f.hastaHora}:00-04:00`) + 60_000).toISOString() : finDiaBolivia(f.hasta));
/** ¿Se está viendo solo una parte de los movimientos del alcance? Entonces el total filtrado no es el saldo. */
export const esParcial = (f: FiltrosKardex) => Boolean(f.soloAjustes || f.tipo || f.usuario || f.referencia);

/**
 * Los movimientos del lugar elegido. En un sector cuenta solo lo que entró o salió de él, y un traslado es entrada o
 * salida. En toda la planta un traslado es una sola fila que no cambia el saldo del lote.
 */
export function movimientosDelAlcance(movs: MovimientoKardex[], ubicacion: string): MovimientoKardex[] {
  if (ubicacion.startsWith('silo:')) return movs.filter((m) => m.silo === ubicacion.slice(5));
  if (ubicacion.startsWith('sector:') || ubicacion === 'sin') {
    const id = ubicacion === 'sin' ? null : ubicacion.slice(7);
    return movs.flatMap((m) => {
      if (id === null && m.silo) return [];
      const propios = (m.lugares ?? []).filter((x) => x.sector_id !== null && (id === null || x.sector_id === id));
      const kg = propios.reduce((t, x) => t + Number(x.kg), 0), un = propios.reduce((t, x) => t + (x.unidades ?? 0), 0);
      const k = r1(id === null ? Number(m.kg) - kg : kg), u = m.unidades == null ? null : id === null ? m.unidades - un : un;
      return Math.abs(k) < 0.05 && !u ? [] : [{ ...m, kg: k, unidades: u }];
    });
  }
  // Las dos mitades de un traslado se guardan en el mismo instante, del mismo lote y por los mismos kilos.
  const clave = (m: MovimientoKardex) => `${m.lote_id}|${m.creado_en}|${Math.abs(Number(m.kg))}`;
  const salidas = new Map(movs.filter((m) => m.tipo === 'traslado' && Number(m.kg) < 0).map((m) => [clave(m), m]));
  return movs.flatMap((m) => {
    if (m.tipo !== 'traslado') return [m];
    const par = salidas.get(clave(m));
    if (!par) return [m];
    return Number(m.kg) > 0 ? [{ ...m, salidaDe: par }] : [];
  });
}
/** kg que cambian el saldo: el traslado entero, visto desde la planta, no lo cambia. */
const kgSaldo = (m: MovimientoKardex) => (m.salidaDe ? 0 : Number(m.kg));

const lugarDe = (m: MovimientoKardex): string => {
  const v = [...new Set((m.lugares ?? []).filter((x) => x.lugar && Math.sign(Number(x.kg)) === Math.sign(Number(m.kg))).map((x) => x.lugar!))];
  if (v.length) return v.join(', ');
  if (m.silo) return `Silo ${m.silo}`;
  return m.lugares?.length && m.tipo !== 'traslado' ? 'Sin pasar por nave' : m.nave ? `${m.nave}, sector por confirmar` : 'Ubicación por confirmar';
};
const FUERA: Record<string, string> = { produccion: 'Producción', recepcion: 'Báscula', carga: 'Camión', devolucion: 'Camión', consumo: 'Producción', anulacion_consumo: 'Producción', inventario_inicial: 'Inventario inicial', anulacion_envasado: 'Silo' };
/** De dónde salió y a dónde fue cada movimiento. */
export function recorridoMovimiento(m: MovimientoKardex): { origen: string; destino: string } {
  if (m.salidaDe) return { origen: lugarDe(m.salidaDe), destino: lugarDe(m) };
  const fuera = m.nota?.codigo ? `Nota ${m.nota.codigo}` : FUERA[m.tipo] ?? '—';
  if (m.tipo === 'traslado') return Number(m.kg) > 0 ? { origen: 'Otro lugar', destino: lugarDe(m) } : { origen: lugarDe(m), destino: 'Otro lugar' };
  return Number(m.kg) > 0 ? { origen: fuera, destino: lugarDe(m) } : { origen: lugarDe(m), destino: fuera };
}
export const METODO_ALMACEN: Record<string, string> = { individual: 'Pesaje individual', nominal: 'Peso nominal', muestreo: 'Muestreo', registrado: 'Kilos del libro', vacio: 'Vacío, comprobado' };
/** Constancia de Almacenes de un movimiento: método, hora real, quién y si se anuló. */
export function constanciaMovimiento(m: MovimientoKardex): { ocurrido: string | null; metodo: string; tardio: boolean; autorizacion: string; estado: string } {
  const o = (m.lugares ?? []).map((x) => x.operacion).find((x) => x) ?? null;
  const tardio = !!o && Date.parse(m.creado_en) - Date.parse(o.ocurrido_en) > 2 * 3_600_000 && m.tipo === 'traslado';
  return {
    ocurrido: o && m.tipo === 'traslado' ? o.ocurrido_en : null, tardio,
    metodo: o ? METODO_ALMACEN[o.metodo] ?? o.metodo : '',
    autorizacion: o ? [o.entrego && o.modalidad === 'dos' ? `Entregó ${o.entrego}` : '', o.recibio ? `Confirmó ${o.recibio}` : ''].filter(Boolean).join(' · ') : '',
    estado: o?.estado === 'anulada' ? `Ubicación anulada${o.anulo ? ` por ${o.anulo}` : ''}: ${o.motivo_anulacion ?? 'sin motivo'}` : o?.estado === 'con_diferencia' ? 'Recibido con diferencia' : m.corrige_id ? 'Reversión de otro movimiento' : '',
  };
}
/** Texto donde se busca la referencia. */
const referenciaDe = (m: MovimientoKardex) => [detalleMovimiento(m), m.motivo, m.nota?.codigo, ...(m.lugares ?? []).map((x) => x.operacion?.documento)].filter(Boolean).join(' ').toLowerCase();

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
export function calcularKardex(todos: MovimientoKardex[], f: FiltrosKardex): { filas: FilaKardex[]; totales: TotalesKardex } {
  const movs = movimientosDelAlcance(todos, f.ubicacion ?? '');
  const orden = [...movs].sort((a, b) => a.creado_en.localeCompare(b.creado_en) || a.id.localeCompare(b.id));
  const desde = desdeKardex(f);
  const hasta = hastaKardex(f);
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
    const k = r1((kg.get(m.lote_id) ?? 0) + kgSaldo(m));
    kg.set(m.lote_id, k);
    presentacion.set(m.lote_id, m.lote?.presentacion ?? 'granel');
    const granel = (m.lote?.presentacion ?? 'granel') === 'granel';
    const u = granel ? null : (unid.get(m.lote_id) ?? 0) + (m.salidaDe ? 0 : m.unidades ?? 0);
    unid.set(m.lote_id, u);
    if (m.creado_en < desde) continue;
    if (f.soloAjustes && !esAjuste(m.tipo)) continue;
    if (f.tipo && m.tipo !== f.tipo) continue;
    if (f.usuario && m.registrado_por !== f.usuario) continue;
    if (f.referencia && !referenciaDe(m).includes(f.referencia.toLowerCase())) continue;
    const doble = m.tipo === 'ajuste' && Number(m.kg) < 0 && (cargas.get(m.lote_id)?.has(Math.abs(r1(Number(m.kg)))) ?? false);
    filas.push({ m, saldoKg: k, saldoUnidades: u, dobleDescuento: doble });
  }
  filas.reverse();
  const t: TotalesKardex = {
    entradasKg: 0, entradas: 0, salidasKg: 0, salidas: 0, ajustes: 0, ajustesMasKg: 0, ajustesMenosKg: 0, ajustesError: 0,
    saldoCierreKg: 0, saldoCierreUnidades: 0, lotesConSaldo: 0,
    traslados: 0, trasladosKg: 0, base: baseKardex(todos, f),
  };
  for (const { m } of filas) {
    const v = Number(m.kg);
    if (m.salidaDe) { t.traslados += 1; t.trasladosKg = r1(t.trasladosKg + v); continue; }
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
export function ingresosEgresos(movs: Pick<MovimientoKardex, 'kg' | 'salidaDe'>[]): { ingresoKg: number; egresoKg: number } {
  let ingresoKg = 0; let egresoKg = 0;
  for (const m of movs) { if (m.salidaDe) continue; const v = Number(m.kg); if (v > 0) ingresoKg += v; else egresoKg -= v; }
  return { ingresoKg: Math.round(ingresoKg * 10) / 10, egresoKg: Math.round(egresoKg * 10) / 10 };
}

/** Detalle del origen: misión de la carga o turno del envasado/consumo. */
export function detalleMovimiento(m: MovimientoKardex): string {
  const mision = m.asignacion?.mision;
  if (mision) return `${mision.codigo}${mision.etapa ? ` · ${mision.etapa.replace(/_/g, ' ')}` : ''}`;
  if (m.nota?.codigo) return `Nota ${m.nota.codigo}`;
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
  const horaOk = (h: string | undefined) => (h && /^([01]\d|2[0-3]):[0-5]\d$/.test(h) ? h : '');
  const uuid = (v: string | undefined) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);
  const clase: ClaseKardex = p.clase === 'materia' || p.clase === 'todos' ? p.clase : 'terminado';
  return {
    desde, hasta, clase,
    producto: uuid(p.producto),
    lote: (p.lote ?? '').toUpperCase().replace(/[^A-Z0-9./-]/g, '').slice(0, 40),
    tipo: p.tipo && /^[a-z_]{3,30}$/.test(p.tipo) ? p.tipo : null,
    usuario: uuid(p.usuario),
    soloAjustes: p.ajustes === '1',
    desdeHora: horaOk(p.desde_hora), hastaHora: horaOk(p.hasta_hora),
    ubicacion: p.ubicacion && /^(sin|sector:[0-9a-f-]{36}|silo:[A-Za-z0-9 ./-]{1,30})$/i.test(p.ubicacion) ? p.ubicacion : '',
    referencia: (p.referencia ?? '').replace(/[^\p{L}\p{N} ./:·-]/gu, '').trim().slice(0, 60),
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
  if (d.desdeHora) q.set('desde_hora', d.desdeHora);
  if (d.hastaHora) q.set('hasta_hora', d.hastaHora);
  if (d.ubicacion) q.set('ubicacion', d.ubicacion);
  if (d.referencia) q.set('referencia', d.referencia);
  return q.toString();
}

export interface ResumenLoteKardex {
  lote_id: string; codigo: string; producto: string; presentacion: string;
  inicialKg: number; entradasKg: number; salidasKg: number; ajustesKg: number; ajustes: number; finalKg: number;
}

/** Por lote: saldo al inicio del período, entradas, salidas, ajustes y saldo al cierre (cuadra: inicial + E − S ± A = final). */
export function resumenPorLote(todos: MovimientoKardex[], f: FiltrosKardex): ResumenLoteKardex[] {
  const movs = movimientosDelAlcance(todos, f.ubicacion ?? '');
  const desde = desdeKardex(f);
  const hasta = hastaKardex(f);
  const r = new Map<string, ResumenLoteKardex>();
  for (const m of movs) {
    if (m.creado_en >= hasta || m.salidaDe) continue;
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

/** Saldo inicial, entradas, salidas y saldo final de todo el alcance: es la suma del resumen por lote. */
export function baseKardex(movs: MovimientoKardex[], f: FiltrosKardex): BaseKardex {
  const t = { inicialKg: 0, entradasKg: 0, salidasKg: 0, ajustesKg: 0, finalKg: 0 };
  for (const x of resumenPorLote(movs, f)) for (const k of Object.keys(t) as (keyof BaseKardex)[]) t[k] = r1(t[k] + x[k]);
  return t;
}
