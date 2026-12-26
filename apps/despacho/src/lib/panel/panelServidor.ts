import 'server-only';
import { calcularTiempos, type FilaTiempo } from '@/lib/alarmasTiempos';
import { leerCarteraClientes, leerCarteraProveedores } from '@/lib/carterasServidor';
import type { Ciclo } from '@/lib/ciclo';
import type { Confiabilidad } from '@/lib/confiabilidad';
import { leerFiltros } from '@/lib/despachos';
import { cargarReporteDespachos } from '@/lib/despachosServidor';
import { avisoCobertura, type CuentaPropia } from '@/lib/erp';
import type { Compromiso, Existencia, Reserva } from '@/lib/existencias';
import type { ExistenciasSilos } from '@/lib/existenciasSilos';
import type { FilaFactura } from '@/lib/facturacion';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import type { ManoObra } from '@/lib/manoObra';
import { veFinanzasErp } from '@/lib/menu';
import type { Permisos } from '@/lib/perfiles';
import type { Cumplimiento } from '@/lib/planAprobado';
import { completas } from '@/lib/paginar';
import { cargarPlan, type DatosPlan } from '@/lib/planServidor';
import type { Prevision } from '@/lib/prevision';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { leerTrabajo } from '@/lib/trabajoServidor';
import { ultimaSalida, ultimaVenta, type DatosComercial, type PorFacturar } from './comercial';
import type { DatosDesempeno, TurnoRegistro } from './desempeno';
import type { DatosFinanzas, LoteSoya } from './finanzas';
import { saldosOcultos, type DatosInventario } from './inventario';
import { num, type Fuente } from './modelo';
import { mover, type Periodo } from './periodo';
import type { EnProceso, EventoBalance } from './balance';
import type { PlanPanel } from './cobertura';
import type { DatosProduccion, TurnoPanel } from './produccion';
import type { DatosPanel, Parte } from './vistas';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type FilaPorFacturar = { asignacion_id: string; neto_kg: number | null; kg_nominal: number | null };
const resumenPorFacturar = (fs: FilaPorFacturar[]): PorFacturar => ({ camiones: fs.length, kg: fs.reduce((s, f) => s + (Number(f.neto_kg ?? f.kg_nominal) || 0), 0), ids: fs.map((f) => f.asignacion_id) });
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/** Interruptor del Panel gerencial. Sin la variable en 1 el Inicio de siempre no cambia: esa es también la reversión. */
export const PANEL_GERENCIAL = process.env.NEXT_PUBLIC_PANEL_GERENCIAL === '1';
/** Mismo permiso que ya tenía el centro de alarmas: administrador o gerencia. Cada cifra sigue protegida por su función en la base. */
export const vePanel = (p: Permisos) => PANEL_GERENCIAL && p.vePendientes;

/** ¿Esta persona tiene que contar a ciegas ahora? Sin respuesta de la base, se supone que sí. */
export async function conteoACiegas(supabase: Cliente, permisos: Permisos): Promise<boolean> {
  const { data, error } = await supabase.rpc('existencias_silos_harina');
  return !!saldosOcultos({ silos: error ? null : (data as ExistenciasSilos | null), cuenta: permisos.operaPlanta });
}

/** Días hacia adelante que mira la bandeja del panel para los vencimientos. */
const DIAS_PENDIENTES = 90;

/** Lo que el panel necesita del plan: lo aprobado, los días de liberación y la demanda por fecha. No vuelve a planificar. */
function planPanel(x: DatosPlan): PlanPanel | null {
  if (x.error) return null;
  // Una parada marcada después de aprobar baja lo que se puede producir ese día: se cuenta lo posible, no lo aprobado.
  const tope = new Map(x.planes.flatMap((p) => p.conflictosAprobado.filter((c) => c.aprobadoKg > 0).map((c) => [`${p.producto.producto_id}|${c.fecha}`, c.posibleKg / c.aprobadoKg] as const))), base = new Map(x.catalogo.map((p) => [p.id, p.base]));
  const lejos = x.planes.some((p) => p.fueraHorizonteKg + p.sinFechaSinPlazoKg > 0), dias = x.planes[0]?.horizonte;
  return { aprobado: x.aprobado && { ...x.aprobado, dias: x.aprobado.dias.map((d) => ({ ...d, kg: d.kg * (tope.get(`${base.get(d.producto_id ?? '') ?? d.producto_id}|${d.fecha}`) ?? 1) })) }, ultimo: lejos ? dias?.at(-1)?.fecha ?? null : null, sinPlanificar: x.sinPlanificar, bases: new Map(x.catalogo.map((p) => [p.id, p.base])), diasLiberacion: new Map(x.planes.map((p) => [p.producto.producto_id, p.producto.diasLiberacion])), producidoHoy: new Map(x.planes.map((p) => [p.producto.producto_id, p.producidoHoyKg])),
    demanda: x.planes.flatMap((p) => p.horizonte.filter((d) => d.pedidoKg > 0).map((d) => ({ base: p.producto.producto_id, producto: p.producto.nombre, fecha: d.fecha, kg: d.pedidoKg }))) };
}
/** Existencia por producto base con el mismo criterio de los compromisos (F05): cuenta lo que Calidad puede liberar y deja fuera lo vencido o rechazado. */
function existenciasPorBase(ex: Existencia[], x: DatosPlan): Map<string, number> {
  const bases = new Map(x.catalogo.map((p) => [p.id, p.base])), m = new Map<string, number>();
  for (const e of ex) {
    const base = bases.get(e.producto_id) ?? e.producto_id, espera = e.impedimento !== 'Vencido' && e.impedimento !== 'Rechazado';
    m.set(base, (m.get(base) ?? 0) + Number(e.disponible_kg) + Number(e.reservado_kg) + (espera ? Number(e.retenido_kg) : 0));
  }
  return m;
}

/** Varias funciones de planta aceptan hasta 93 días por consulta: un período más largo se pide por partes. Si falla una, no se entrega nada. */
const TRAMO = 90;
async function porTramos<T>(p: Pick<Periodo, 'desde' | 'hasta'>, leer: (x: { p_desde: string; p_hasta: string }) => Promise<T[] | null>): Promise<T[] | null> {
  const partes: { p_desde: string; p_hasta: string }[] = [];
  for (let d = p.desde; d <= p.hasta; d = mover(d, TRAMO)) { const h = mover(d, TRAMO - 1); partes.push({ p_desde: d, p_hasta: h < p.hasta ? h : p.hasta }); }
  const r = await Promise.all(partes.map(leer));
  return r.some((x) => x === null) ? null : r.flatMap((x) => x!);
}
/** Lee de a mil filas hasta terminar. Si una página falla no se entrega nada: un balance a medias no es un balance. */
async function leerTodo<T>(pagina: (desde: number, hasta: number) => PromiseLike<{ data: unknown[] | null; error: unknown }>): Promise<T[] | null> {
  const filas: T[] = [];
  for (let i = 0; i < 40; i++) {
    const { data, error } = await pagina(i * 1000, i * 1000 + 999);
    if (error || !data) return null;
    filas.push(...(data as T[]));
    if (data.length < 1000) return filas;
  }
  return null;
}

/**
 * Lee solo las partes que la vista necesita. Son lecturas: no refresca alarmas, no guarda y no recalcula nada. Una parte que
 * falla queda en null y la vista lo dice; las demás se muestran.
 */
export async function leerPanel(supabase: Cliente, permisos: Permisos, periodo: Periodo, hoy: string, partes: Parte[]): Promise<DatosPanel> {
  const leido = new Date().toISOString(), con = (x: Parte) => partes.includes(x), p = periodo;
  const finanzas = veFinanzasErp(permisos) && !permisos.modulosApagados.includes('erp');
  const rango = { p_desde: p.desde, p_hasta: p.hasta }, previo = p.previo ? { p_desde: p.previo.desde, p_hasta: p.previo.hasta } : null;

  const produccion = async (): Promise<DatosProduccion | null> => {
    if (!con('produccion')) return null;
    const enTurno = 'turno:turnos_planta!inner(fecha)';
    const [r, a, t, c, m, ev, pr] = await Promise.all([
      supabase.rpc('resumen_produccion', rango), previo ? supabase.rpc('resumen_produccion', previo) : null,
      porTramos(p, async (x) => { const q = await supabase.rpc('turnos_produccion', { ...x, p_linea: null }); return q.error ? null : ((q.data ?? []) as TurnoPanel[]); }),
      porTramos(p, async (x) => { const q = await supabase.rpc('cumplimiento_plan', x); return q.error || !q.data ? null : [q.data as Cumplimiento]; }),
      porTramos(p, async (x) => { const q = await supabase.rpc('mano_obra_turnos', { ...x, p_linea: null }); return q.error ? null : ((q.data as ManoObra | null)?.turnos ?? []); }),
      con('balance') ? leerTodo<EventoBalance>((x, y) => supabase.from('eventos_turno').select(`turno_id, tipo, clase, destino, kg, estimada, peso_origen, silo_id, ${enTurno}`).is('anulado_en', null).in('tipo', ['consumo', 'merma', 'llenado', 'envasado', 'transferencia']).gte('turno.fecha', p.desde).lte('turno.fecha', p.hasta).order('id').range(x, y)) : undefined,
      con('balance') ? leerTodo<EnProceso>((x, y) => supabase.from('en_proceso_turno').select(`turno_id, momento, kg, ${enTurno}`).gte('turno.fecha', p.desde).lte('turno.fecha', p.hasta).order('turno_id').order('momento').order('etapa_id').range(x, y)) : undefined,
    ]);
    return { lineas: (r.data ?? []) as ResumenLinea[], previas: a && !a.error ? ((a.data ?? []) as ResumenLinea[]) : null, sinPrevias: !!a?.error, turnos: t ?? [], sinTurnos: !t, manoObra: m ?? [], sinJefes: !m,
      cumplimiento: c ? { dias: c.flatMap((x) => x.dias), turnos: c.flatMap((x) => x.turnos), cambios: c.flatMap((x) => x.cambios) } : null, error: !!r.error, eventos: t ? ev : ev === undefined ? undefined : null, proceso: pr };
  };
  // Todas las vistas necesitan saber si hay un conteo a ciegas: con un consumo, un compromiso o un aviso se puede deducir un saldo.
  const silos = async (): Promise<ExistenciasSilos | null> => {
    const { data, error } = await supabase.rpc('existencias_silos_harina');
    return error ? null : (data as ExistenciasSilos | null);
  };
  const compromisos = async (): Promise<Compromiso[] | null> => {
    if (!con('inventario') && !con('comercial')) return null;
    const { data, error } = await supabase.rpc('exi_compromisos');
    return error ? null : ((data ?? []) as Compromiso[]);
  };
  const resto = async () => {
    if (!con('inventario') && !con('comercial')) return null;
    const [conf, ex, plan] = await Promise.all([con('inventario') ? supabase.rpc('confiabilidad_planta') : null, supabase.rpc('exi_existencias'), cargarPlan(supabase)]);
    return { conf: !conf || conf.error ? null : (conf.data as Confiabilidad | null), ex: ex.error ? null : ((ex.data ?? []) as Existencia[]), plan };
  };
  const ventas = async () => {
    if (!con('comercial')) return null;
    const des = (t: { desde: string; hasta: string }) => cargarReporteDespachos(supabase, { ...leerFiltros({ desde: t.desde, hasta: t.hasta }, hoy), desde: t.desde, hasta: t.hasta, todos: true });
    const [f, fa, d, da, pf, ci, rs] = await Promise.all([
      finanzas ? supabase.rpc('erp_facturacion', rango) : null, finanzas && previo ? supabase.rpc('erp_facturacion', previo) : null, des(p), p.previo ? des(p.previo) : null,
      finanzas ? supabase.rpc('erp_camiones_por_facturar') : null, finanzas ? supabase.rpc('erp_ciclo_lista') : null, supabase.rpc('exi_reservas_lista', { p_estado: 'activa' }),
    ]);
    const malas = new Map<string, number>();
    for (const x of (rs.data ?? []) as Reserva[]) { const id = x.pedido_id ?? x.nota_id; if (x.sin_respaldo && id) malas.set(id, (malas.get(id) ?? 0) + Number(x.pendiente_kg)); }
    return { sinRespaldo: rs.error ? null : malas, facturas: !f ? undefined : f.error ? null : ((f.data ?? []) as FilaFactura[]), facturasPrevias: !fa ? undefined : fa.error ? null : ((fa.data ?? []) as FilaFactura[]),
      despachos: d.error ? null : d, despachosPrevios: da && !da.error ? da : null, porFacturar: !pf || pf.error ? null : resumenPorFacturar((pf.data ?? []) as FilaPorFacturar[]), ciclos: !ci ? undefined : ci.error ? null : ((ci.data ?? []) as Ciclo[]) };
  };
  const dinero = async (): Promise<DatosFinanzas | null> => {
    if (!con('finanzas')) return null;
    const vacio: DatosFinanzas = { acceso: finanzas, totales: null, tc: null, cobertura: null, cobrar: null, pagar: null, soyaSinPrecio: null, porFacturar: null, prevision: null, costosAprobados: null, leido: fechaHoraBo(leido) };
    if (!finanzas) return vacio;
    const [pos, ctas, concil, cobrar, prov, pf, prev, costos, soya] = await Promise.all([
      supabase.rpc('erp_posicion', { p_dias: 7 }), supabase.rpc('erp_cuentas_propias'), supabase.rpc('erp_conciliaciones_lista'), leerCarteraClientes(supabase, hoy, true).catch(() => null), leerCarteraProveedores(supabase, hoy, true).catch(() => null),
      supabase.rpc('erp_camiones_por_facturar'), supabase.rpc('tes_prevision', { p_unidad: null, p_dias: 30 }), supabase.from('costos_cierre').select('id', { count: 'exact', head: true }).eq('estado', 'aprobado'), supabase.rpc('erp_soya_lotes'),
    ]);
    const x = pos.data as { totales: { BOB: number; USD: number }; tc: number | null; soya: { lotes: number; kg: number } } | null;
    const cerradas = concil.error ? null : new Set(((concil.data ?? []) as { cuenta_id: string; cerrada_en: string | null }[]).filter((c) => c.cerrada_en).map((c) => c.cuenta_id));
    return { ...vacio, totales: pos.error || !x ? null : { BOB: Number(x.totales.BOB), USD: Number(x.totales.USD) }, tc: x?.tc ?? null, cobrar, pagar: prov?.filas ?? null,
      cobertura: ctas.error ? 'No se pudo comprobar si las cuentas tienen su saldo inicial aprobado.' : avisoCobertura((ctas.data ?? []) as CuentaPropia[], cerradas),
      soyaSinPrecio: x?.soya ? { lotes: Number(x.soya.lotes), kg: Number(x.soya.kg) } : null, porFacturar: pf.error ? null : ((pf.data ?? []) as unknown[]).length,
      prevision: prev.error ? null : (prev.data as Prevision | null), costosAprobados: costos.error ? null : (costos.count ?? 0), soya: soya.error ? null : ((soya.data ?? []) as LoteSoya[]).map((x) => ({ numero: x.numero, producto: x.producto, camiones: Number(x.camiones), kilos: Number(x.kilos), precio_t: num(x.precio_t), monto: num(x.monto), moneda: x.moneda, pagado: Number(x.pagado) || 0 })) };
  };
  const pendientes = async () => (con('pendientes') ? leerTrabajo(supabase, permisos, hoy, { refrescar: false, dias: DIAS_PENDIENTES }) : null);
  const desempeno = async (): Promise<DatosDesempeno | null> => {
    if (!con('desempeno')) return null;
    const [t, r] = await Promise.all([
      completas((x, y) => supabase.rpc('alarmas_tiempos_detalle', rango).order('creada_en').order('id').range(x, y)),
      completas((x, y) => supabase.from('turnos_planta').select('id, fecha, estado, registro_tardio, cierre_tardio, devuelto_en, reabierto_en, motivo_reapertura, observacion_devolucion, linea:lineas_planta(nombre), jefe:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre)')
        .gte('fecha', p.desde).lte('fecha', p.hasta).order('fecha', { ascending: false }).order('id').range(x, y)),
    ]);
    type Fila = { id: string; fecha: string; estado: string; registro_tardio: boolean; cierre_tardio: boolean; devuelto_en: string | null; reabierto_en: string | null; motivo_reapertura: string | null; observacion_devolucion: string | null; linea: Uno<{ nombre: string }>; jefe: Uno<{ nombre: string }> };
    return { tiempos: t.error ? null : calcularTiempos((t.data ?? []) as FilaTiempo[]), turnos: r.error ? null : ((r.data ?? []) as unknown as Fila[]).map((x): TurnoRegistro => ({ id: x.id, fecha: x.fecha, estado: x.estado, linea: uno(x.linea)?.nombre ?? '—', jefe: uno(x.jefe)?.nombre ?? null,
      registro_tardio: x.registro_tardio, cierre_tardio: x.cierre_tardio, devuelto: !!x.devuelto_en, reabierto: !!x.reabierto_en, motivo: x.motivo_reapertura ?? x.observacion_devolucion })) };
  };

  const [pr, si, co, re, ve, di, pe, de] = await Promise.all([produccion(), silos(), compromisos(), resto(), ventas(), dinero(), pendientes(), desempeno()]);
  const cuenta = permisos.operaPlanta, oculto = saldosOcultos({ silos: si, cuenta });
  if (pr) pr.oculto = oculto;
  if (di?.soyaSinPrecio && oculto) di.soyaSinPrecio = { ...di.soyaSinPrecio, kg: null };
  const inventario: DatosInventario | null = re && con('inventario') ? { silos: si, confiabilidad: re.conf, existencias: re.ex, compromisos: co, materias: re.plan.error ? null : re.plan.materiaPrima.materias,
    bases: new Map(re.plan.productos.map((x) => [x.id, x.base])), nombres: new Map(re.plan.catalogo.map((x) => [x.id, x.nombre])), cuenta, leido } : null;
  const comercial: DatosComercial | null = ve ? { ...ve, compromisos: co, oculto, hoy, plan: re ? planPanel(re.plan) : undefined, existencias: re?.ex ? existenciasPorBase(re.ex, re.plan) : null } : null;

  const fuentes: Fuente[] = [], hora = fechaHoraBo(leido);
  if (pr) fuentes.push(pr.error ? { nombre: 'Producción', dato: 'No se pudo leer', estado: 'error' } : { nombre: 'Producción', dato: pr.turnos.length ? `Último turno ${fechaBo([...pr.turnos].sort((a, b) => b.fecha.localeCompare(a.fecha))[0]!.fecha)}` : 'Sin turnos en el período', estado: 'leida' });
  if (inventario) { const o = saldosOcultos(inventario); fuentes.push({ nombre: 'Existencias', dato: o ? (o.falta === 'conteo' ? 'Conteo físico abierto' : 'No se pudo leer') : `Saldo al ${fechaHoraBo(si!.calculado_en)}`, estado: o ? (o.falta === 'conteo' ? 'conteo' : 'error') : 'leida' }); }
  if (comercial) {
    fuentes.push(comercial.facturas === undefined ? { nombre: 'Ventas', dato: 'Sin acceso', estado: 'acceso' } : comercial.facturas ? { nombre: 'Ventas', dato: ultimaVenta(comercial.facturas) ? `Última venta ${ultimaVenta(comercial.facturas)}` : 'Sin ventas en el período', estado: 'leida' } : { nombre: 'Ventas', dato: 'No se pudo leer', estado: 'error' });
    fuentes.push(comercial.despachos ? { nombre: 'Despachos', dato: ultimaSalida(comercial.despachos) ? `Última salida ${ultimaSalida(comercial.despachos)}` : 'Sin salidas en el período', estado: 'leida' } : { nombre: 'Despachos', dato: 'No se pudo leer', estado: 'error' });
  }
  if (di) fuentes.push(!di.acceso ? { nombre: 'Finanzas', dato: 'Sin acceso', estado: 'acceso' } : di.totales ? { nombre: 'Finanzas', dato: `Saldo al ${hora}`, estado: 'leida' } : { nombre: 'Finanzas', dato: 'No se pudo leer', estado: 'error' });
  if (pe) fuentes.push(pe.sinLeer.length ? { nombre: 'Pendientes', dato: `Incompletos: faltan ${pe.sinLeer.join(' y ')}`, estado: 'error' } : { nombre: 'Pendientes', dato: `Al ${hora}`, estado: 'leida' });
  if (de) fuentes.push({ nombre: 'Desempeño', dato: de.tiempos && de.turnos ? `Al ${hora}` : 'No se pudo leer', estado: de.tiempos && de.turnos ? 'leida' : 'error' });
  if (oculto && !inventario) fuentes.push(oculto.falta === 'conteo' ? { nombre: 'Existencias', dato: 'Conteo físico abierto', estado: 'conteo' } : { nombre: 'Existencias', dato: 'No se pudo comprobar si hay un conteo', estado: 'error' });
  return { hoy, periodo: p, leido, produccion: pr, inventario, comercial, finanzas: di, pendientes: pe, desempeno: de, fuentes };
}
