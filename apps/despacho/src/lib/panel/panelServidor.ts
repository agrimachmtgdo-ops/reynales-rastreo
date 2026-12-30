import 'server-only';
import { calcularTiempos, type FilaTiempo } from '@/lib/alarmasTiempos';
import { leerCarteraClientes, leerCarteraProveedores } from '@/lib/carterasServidor';
import type { Ciclo } from '@/lib/ciclo';
import { cartera, totalesCartera } from '@/lib/cobranzas';
import { leerCuotas } from '@/lib/cobranzasServidor';
import type { Confiabilidad } from '@/lib/confiabilidad';
import { leerFiltros } from '@/lib/despachos';
import { leerDespachos } from '@/lib/despachosServidor';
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
import { SIN_SENAL_S } from '@/lib/centroControl';
import { diaPlanta, sumarDias } from '@/lib/planProduccion';
import type { Prevision } from '@/lib/prevision';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { leerTrabajo } from '@/lib/trabajoServidor';
import { ultimaSalida, ultimaVenta, type DatosComercial, type FacturaAdjunta, type PorFacturar } from './comercial';
import type { DatosDesempeno, TurnoRegistro } from './desempeno';
import type { DatosFinanzas, LoteSoya } from './finanzas';
import { saldosOcultos, type DatosInventario } from './inventario';
import { leerAlmacen } from './inventariosServidor';
import { conLecturaUnica } from './lecturaUnica';
import { num, type Fuente } from './modelo';
import { tramos, type Periodo } from './periodo';
import type { EnProceso, EventoBalance } from './balance';
import { enPiloto } from './piloto';
import { coberturaPedidos, type Existe, type PlanPanel, type PlazoPedido } from './cobertura';
import type { CostoMes, DatosCentro, DatosCobertura } from './centro';
import type { LoteInicial, LoteSinTurno } from './conciliacion';
import type { CierreRegistrado } from './cierres';
import type { Formula, Salida } from './mezcla';
import { minutosNetos, type EquipoLinea, type Parada } from './paradas';
import type { DatosProduccion, TurnoPanel } from './produccion';
import type { DatosHoy, Senal, TramoMarcha, TurnoHoy } from './hoy';
import type { DatosPanel, Parte } from './vistas';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type FilaPorFacturar = { asignacion_id: string; neto_kg: number | null; kg_nominal: number | null };
const resumenPorFacturar = (fs: FilaPorFacturar[]): PorFacturar => ({ camiones: fs.length, kg: fs.reduce((s, f) => s + (Number(f.neto_kg ?? f.kg_nominal) || 0), 0), ids: fs.map((f) => f.asignacion_id) });
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/** Interruptor del Panel gerencial. Sin la variable en 1 el Inicio de siempre no cambia: esa es también la reversión. */
export const PANEL_GERENCIAL = process.env.NEXT_PUBLIC_PANEL_GERENCIAL === '1';
declare const sello: unique symbol;
/** Prueba de que el servidor comprobó a esta persona. `leerPanel` la exige: ninguna pantalla, archivo ni enlace puede leer sin pasar por aquí. */
export type Acceso = { readonly permisos: Permisos; readonly [sello]: true };
/**
 * Tres llaves, y hacen falta las tres: el panel prendido, el permiso que ya existía (administrador o gerencia) y estar en la lista del piloto.
 * Quién es la persona lo dice el servidor de sesiones, no el navegador. Cada cifra sigue protegida además por su función en la base.
 */
export async function accesoPanel(supabase: Cliente, permisos: Permisos): Promise<Acceso | null> {
  if (!PANEL_GERENCIAL || !permisos.vePendientes) return null;
  const { data } = await supabase.auth.getUser();
  return enPiloto(data.user?.id, process.env.PANEL_GERENCIAL_PILOTO) ? ({ permisos } as Acceso) : null;
}

/** Quien puede anotar en un conteo: el que opera planta y también el que registra lotes. Es la misma regla de la base para anotar. */
const puedeContar = (p: Permisos) => p.operaPlanta || p.registraLotes;
/** ¿Esta persona tiene que contar a ciegas ahora? Sin respuesta de la base, se supone que sí. */
export async function conteoACiegas(supabase: Cliente, permisos: Permisos): Promise<boolean> {
  const { data, error } = await supabase.rpc('existencias_silos_harina');
  return !!saldosOcultos({ silos: error ? null : (data as ExistenciasSilos | null), cuenta: puedeContar(permisos) });
}

/** Lo que el panel necesita del plan: lo aprobado, los días de liberación y la demanda por fecha. No vuelve a planificar. */
function planPanel(x: DatosPlan, plazos: Map<string, PlazoPedido> | undefined): PlanPanel | null {
  if (x.error) return null;
  // Una parada marcada después de aprobar baja lo que se puede producir ese día: se cuenta lo posible, no lo aprobado.
  const tope = new Map(x.planes.flatMap((p) => p.conflictosAprobado.filter((c) => c.aprobadoKg > 0).map((c) => [`${p.producto.producto_id}|${c.fecha}`, c.posibleKg / c.aprobadoKg] as const))), base = new Map(x.catalogo.map((p) => [p.id, p.base]));
  const lejos = x.planes.some((p) => p.fueraHorizonteKg + p.sinFechaSinPlazoKg > 0), dias = x.planes[0]?.horizonte;
  return { plazos, aprobado: x.aprobado && { ...x.aprobado, dias: x.aprobado.dias.map((d) => ({ ...d, kg: d.kg * (tope.get(`${base.get(d.producto_id ?? '') ?? d.producto_id}|${d.fecha}`) ?? 1) })) }, ultimo: lejos ? dias?.at(-1)?.fecha ?? null : null, sinPlanificar: x.sinPlanificar, bases: new Map(x.catalogo.map((p) => [p.id, p.base])), dia: x.hoy, diasLiberacion: new Map(x.catalogo.map((p) => [p.id, p.diasLiberacion])), producidoHoy: new Map(x.planes.map((p) => [p.producto.producto_id, p.producidoHoyKg])),
    demanda: x.planes.flatMap((p) => p.horizonte.filter((d) => d.pedidoKg > 0).map((d) => ({ base: p.producto.producto_id, producto: p.producto.nombre, fecha: d.fecha, kg: d.pedidoKg }))) };
}
/** Existencia por producto base con el mismo criterio de los compromisos (F05): cuenta lo que Calidad puede liberar y deja fuera lo vencido o rechazado. */
function existenciasPorBase(ex: Existencia[], x: DatosPlan): Map<string, Existe> {
  const bases = new Map(x.catalogo.map((p) => [p.id, p.base])), m = new Map<string, Required<Existe>>();
  for (const e of ex) {
    const base = bases.get(e.producto_id) ?? e.producto_id, espera = e.impedimento !== 'Vencido' && e.impedimento !== 'Rechazado';
    const v = m.get(base) ?? { sacos: 0, granel: 0, espera: 0, granelListo: 0, granelEspera: 0 };
    v[e.presentacion === 'granel' ? 'granel' : 'sacos'] += Number(e.disponible_kg) + Number(e.reservado_kg);
    if (espera) v.espera += Number(e.retenido_kg);
    if (e.presentacion === 'granel') { v.granelListo += Number(e.disponible_kg); if (espera) v.granelEspera += Number(e.retenido_kg); }
    m.set(base, v);
  }
  return m;
}

const ultimoTurno = (d: DatosProduccion) => [...d.turnos.map((t) => t.fecha), ...d.lineas.flatMap((l) => (l.dias ?? []).filter((x) => Number(x.turnos) > 0).map((x) => x.fecha))].sort().at(-1) ?? null;

/** Un período largo se pide por partes. Si falla una, no se entrega nada. */
async function porTramos<T>(p: Pick<Periodo, 'desde' | 'hasta'>, leer: (x: { p_desde: string; p_hasta: string }) => Promise<T[] | null>): Promise<T[] | null> {
  const r = await Promise.all(tramos(p).map(leer));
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
export async function leerPanel(supabase: Cliente, { permisos }: Acceso, periodo: Periodo, hoy: string, partes: Parte[]): Promise<DatosPanel> {
  conLecturaUnica(supabase);
  const leido = new Date().toISOString(), con = (x: Parte) => partes.includes(x), p = periodo;
  const finanzas = veFinanzasErp(permisos) && !permisos.modulosApagados.includes('erp');
  const rango = { p_desde: p.desde, p_hasta: p.hasta }, previo = p.previo ? { p_desde: p.previo.desde, p_hasta: p.previo.hasta } : null;

  const produccion = async (): Promise<DatosProduccion | null> => {
    if (!con('produccion')) return null;
    const enTurno = 'turno:turnos_planta!inner(fecha)';
    const [r, a, t, c, m, ev, pr] = await Promise.all([
      supabase.rpc('resumen_produccion', rango), previo ? supabase.rpc('resumen_produccion', previo) : null,
      // El detalle turno por turno es la lectura más pesada: solo la usa la vista de Producción.
      !con('balance') ? undefined : porTramos(p, async (x) => { const q = await supabase.rpc('turnos_produccion', { ...x, p_linea: null }); return q.error ? null : ((q.data ?? []) as TurnoPanel[]); }),
      porTramos(p, async (x) => { const q = await supabase.rpc('cumplimiento_plan', x); return q.error || !q.data ? null : [q.data as Cumplimiento]; }),
      !con('balance') ? undefined : porTramos(p, async (x) => { const q = await supabase.rpc('mano_obra_turnos', { ...x, p_linea: null }); return q.error ? null : ((q.data as ManoObra | null)?.turnos ?? []); }),
      con('balance') ? leerTodo<EventoBalance>((x, y) => supabase.from('eventos_turno').select(`id, turno_id, tipo, clase, destino, kg, estimada, peso_origen, silo_id, lote_id, producto_id, motivo_id, asiento_estimado, cierre_dia_id, cierre:cierres_dia_planta(consumo_medido_kg, consumo_fuente), ${enTurno}`).is('anulado_en', null).in('tipo', ['consumo', 'merma', 'llenado', 'envasado', 'transferencia']).gte('turno.fecha', p.desde).lte('turno.fecha', p.hasta).order('id').range(x, y)) : undefined,
      con('balance') ? leerTodo<EnProceso>((x, y) => supabase.from('en_proceso_turno').select(`turno_id, momento, kg, ${enTurno}`).gte('turno.fecha', p.desde).lte('turno.fecha', p.hasta).order('turno_id').order('momento').order('etapa_id').range(x, y)) : undefined,
    ]);
    return { lineas: (r.data ?? []) as ResumenLinea[], previas: a && !a.error ? ((a.data ?? []) as ResumenLinea[]) : null, sinPrevias: !!a?.error, turnos: t ?? [], sinTurnos: t === null, manoObra: m ?? [], sinJefes: m === null,
      cumplimiento: c ? { dias: c.flatMap((x) => x.dias), turnos: c.flatMap((x) => x.turnos), cambios: c.flatMap((x) => x.cambios) } : null, error: !!r.error, eventos: t ? ev : t === undefined ? undefined : null, proceso: pr };
  };
  /** El día de planta en curso. Es siempre el de ahora, aunque se mire otro período. La señal de un horómetro en prueba no se lee. */
  const planta = async (): Promise<DatosHoy | null | undefined> => {
    if (!con('hoy')) return undefined;
    const dia = diaPlanta(leido), deHoy = { p_desde: dia, p_hasta: dia }, desde = sumarDias(dia, -7), turnosDesde = con('conteo') ? sumarDias(dia, -29) : desde;
    const [r, t, e, c, dis, par] = await Promise.all([
      supabase.rpc('resumen_produccion', deHoy),
      supabase.from('turnos_planta').select('id, linea_id, fecha, estado, hora_inicio, hora_fin, abierto_en, cerrado_en, devuelto_en, registro_tardio, marcha_desde, plantilla:turnos_plantilla!turnos_planta_turno_id_fkey(nombre, hora_inicio, hora_fin), abre:jefes_turno!turnos_planta_jefe_apertura_id_fkey(nombre), cierra:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre)').gte('fecha', turnosDesde).order('fecha', { ascending: false }).order('id').limit(400),
      supabase.from('eventos_turno').select('registrado_en, turno_id, tipo, kg, turno:turnos_planta!inner(linea_id)').is('anulado_en', null).gte('registrado_en', `${desde}T00:00:00Z`).order('registrado_en', { ascending: false }).order('id').limit(1000),
      supabase.rpc('cumplimiento_plan', deHoy), supabase.from('iot_devices').select('equipo_id, estado, equipo:equipos_planta(linea_id)').eq('activo', true),
      supabase.rpc('paradas_produccion', { p_desde: sumarDias(dia, -1), p_hasta: dia, p_linea: null }),
    ]);
    type Fila = { id: string; linea_id: string; fecha: string; estado: string; hora_inicio: string | null; hora_fin: string | null; abierto_en: string | null; cerrado_en: string | null; devuelto_en: string | null; registro_tardio: boolean; marcha_desde: string | null; plantilla: Uno<{ nombre: string; hora_inicio: string; hora_fin: string }>; abre: Uno<{ nombre: string }>; cierra: Uno<{ nombre: string }> };
    const equipos = ((dis.data ?? []) as unknown as { equipo_id: string; estado: string; equipo: Uno<{ linea_id: string | null }> }[]).map((x) => ({ id: x.equipo_id, enServicio: x.estado === 'operativo_validado', linea: uno(x.equipo)?.linea_id ?? null }));
    const marcha = new Map<string, Senal>(), validos = equipos.filter((x) => x.enServicio && x.linea);
    if (validos.length) {
      const { data } = await supabase.rpc('iot_centro_control'), filas = (data ?? []) as { equipo_id: string; state: string | null; edad_s: number | null }[];
      const PESO: Record<Senal, number> = { falla: 0, operando: 1, detenida: 2, 'sin-senal': 3 };
      for (const x of validos) {
        const f = filas.find((y) => y.equipo_id === x.id), s: Senal = !f || f.edad_s === null || f.edad_s > SIN_SENAL_S ? 'sin-senal' : f.state === 'RUNNING' ? 'operando' : f.state === 'STOPPED' ? 'detenida' : f.state === 'FAULT' ? 'falla' : 'sin-senal', antes = marcha.get(x.linea!);
        if (!antes || PESO[s] < PESO[antes]) marcha.set(x.linea!, s);
      }
    }
    const ultimos = new Map<string, string>();
    for (const x of (e.data ?? []) as unknown as { registrado_en: string; turno: Uno<{ linea_id: string }> }[]) { const l = uno(x.turno)?.linea_id; if (l && !ultimos.has(l)) ultimos.set(l, x.registrado_en); }
    // Lo que ya anotó cada turno en silos: se descuenta de lo que se estima que el turno abierto produjo.
    const anotado = new Map<string, number>(), paradas = new Map<string, { min: number; abierta: boolean }>(), porTurno = new Map<string, Parada[]>();
    for (const x of (e.data ?? []) as unknown as { turno_id: string; tipo: string; kg: number | null }[]) if (x.tipo === 'llenado') anotado.set(x.turno_id, (anotado.get(x.turno_id) ?? 0) + Number(x.kg));
    for (const x of (par.data ?? []) as Parada[]) porTurno.set(x.turno_id, [...(porTurno.get(x.turno_id) ?? []), x]);
    for (const [id, xs] of porTurno) paradas.set(id, { min: minutosNetos(xs), abierta: xs.some((x) => x.abierta) });
    // La marcha de un turno abierto sale de lo que alguien declaró: arranque de cada máquina o desde qué hora corrió la línea. Sin eso no se supone.
    const abiertos = con('almacen') ? ((t.data ?? []) as unknown as Fila[]).filter((x) => x.estado === 'abierto') : [], [hs, mq] = !con('almacen') ? [null, null] : await Promise.all([!abiertos.length ? null : supabase.from('horas_efectivas_turno').select('turno_id, equipo_id, arranque, parada, equipo:equipos_planta(capacidad_kg_h)').in('turno_id', abiertos.map((x) => x.id)), supabase.from('equipos_planta').select('nombre, linea_id, capacidad_kg_h').eq('activo', true).gt('capacidad_kg_h', 0).order('nombre')]);
    const tramos = new Map<string, TramoMarcha[]>(abiertos.map((x) => [x.id, x.marcha_desde ? [{ equipo: null, desde: x.marcha_desde, hasta: null, nominal: null }] : []])), detenidas = new Map([...porTurno].map(([id, xs]) => [id, xs.filter((x) => x.inicio).map((x) => ({ equipo: x.equipo_id, desde: x.inicio!, hasta: x.abierta ? null : x.fin }))] as const));
    for (const x of (hs?.data ?? []) as unknown as { turno_id: string; equipo_id: string; arranque: string | null; parada: string | null; equipo: Uno<{ capacidad_kg_h: number | null }> }[]) if (x.arranque) tramos.set(x.turno_id, [...(tramos.get(x.turno_id) ?? []).filter((y) => y.equipo), { equipo: x.equipo_id, desde: x.arranque, hasta: x.parada, nominal: num(uno(x.equipo)?.capacidad_kg_h) }]);
    const plan = new Map<string, number>();
    for (const x of (c.data as Cumplimiento | null)?.dias ?? []) if (x.fecha === dia && Number(x.plan_kg) > 0) plan.set(x.linea_id, Number(x.plan_kg));
    return { dia, ahora: leido, resumen: r.error ? null : ((r.data ?? []) as ResumenLinea[]), ultimos: e.error ? null : ultimos, plan: c.error || !c.data ? null : plan, anotado: e.error ? null : anotado, paradas: par.error ? null : paradas, ...(con('almacen') ? { tramos: hs?.error ? null : tramos, maquinas: ((mq?.data ?? []) as { nombre: string; linea_id: string | null; capacidad_kg_h: number }[]).filter((x) => x.linea_id).map((x) => ({ nombre: x.nombre, linea_id: x.linea_id!, nominal: Number(x.capacidad_kg_h) })), detenidas: par.error ? null : detenidas } : {}), marcha, enPrueba: new Set(equipos.filter((x) => !x.enServicio && x.linea).map((x) => x.linea!)),
      turnos: t.error ? null : ((t.data ?? []) as unknown as Fila[]).map((x): TurnoHoy => { const h = uno(x.plantilla); return { id: x.id, linea_id: x.linea_id, fecha: x.fecha, estado: x.estado, turno: h?.nombre ?? 'Turno', inicio: x.hora_inicio ?? h?.hora_inicio ?? null, fin: x.hora_fin ?? h?.hora_fin ?? null, abierto_en: x.abierto_en, cerrado_en: x.cerrado_en, jefe: uno(x.cierra)?.nombre ?? uno(x.abre)?.nombre ?? null, devuelto: !!x.devuelto_en, tardio: x.registro_tardio }; }) };
  };
  // Todas las vistas necesitan saber si hay un conteo a ciegas: con un consumo, un compromiso o un aviso se puede deducir un saldo.
  const silos = async (): Promise<ExistenciasSilos | null> => {
    const { data, error } = await supabase.rpc('existencias_silos_harina');
    return error ? null : (data as ExistenciasSilos | null);
  };
  const compromisos = async (): Promise<Compromiso[] | null> => {
    if (!con('inventario') && !con('comercial') && !con('cobertura')) return null;
    const { data, error } = await supabase.rpc('exi_compromisos');
    return error ? null : ((data ?? []) as Compromiso[]);
  };
  const resto = async () => {
    if (!con('inventario') && !con('comercial') && !con('cobertura')) return null;
    const [conf, ex, plan, plazos] = await Promise.all([con('inventario') ? supabase.rpc('confiabilidad_planta') : null, supabase.rpc('exi_existencias'), cargarPlan(supabase), con('comercial') || con('cobertura') ? leerPlazos() : undefined]);
    return { plazos, conf: !conf || conf.error ? null : (conf.data as Confiabilidad | null), ex: ex.error ? null : ((ex.data ?? []) as Existencia[]), plan };
  };
  /** Contrato y entregas parciales de los pedidos en curso. Si no se pueden leer, la cobertura usa la fecha de F05. */
  const leerPlazos = async (): Promise<Map<string, PlazoPedido> | undefined> => {
    const { data, error } = await supabase.from('pedidos').select('id, toneladas, entrega_hasta, comercial:usuarios!pedidos_comercial_id_fkey(nombre), envios:programa_envios(numero, toneladas, entrega_comprometida, estado)').in('estado', ['confirmado', 'en_ejecucion']).order('id').limit(1000);
    type Fila = { id: string; toneladas: number; entrega_hasta: string; comercial: Uno<{ nombre: string }>; envios: { toneladas: number; entrega_comprometida: string; estado: string }[] | null };
    return error ? undefined : new Map((data as unknown as Fila[]).map((x) => [x.id, { contratoKg: Number(x.toneladas) * 1000, final: x.entrega_hasta, encargado: uno(x.comercial)?.nombre ?? null, envios: (x.envios ?? []).filter((e) => e.estado !== 'cancelado').map((e) => ({ fecha: e.entrega_comprometida, kg: Number(e.toneladas) * 1000 })) }]));
  };
  const ventas = async () => {
    if (!con('comercial')) return null;
    const des = (t: { desde: string; hasta: string }) => leerDespachos(supabase, { ...leerFiltros({ desde: t.desde, hasta: t.hasta }, hoy), desde: t.desde, hasta: t.hasta, todos: true });
    const [f, fa, d, da, pf, ci, rs, fc] = await Promise.all([
      finanzas ? supabase.rpc('erp_facturacion', rango) : null, finanzas && previo ? supabase.rpc('erp_facturacion', previo) : null, des(p), p.previo ? des(p.previo) : null,
      finanzas ? supabase.rpc('erp_camiones_por_facturar') : null, finanzas && con('pedidos') ? supabase.rpc('erp_ciclo_lista') : null, supabase.rpc('exi_reservas_lista', { p_estado: 'activa' }),
      finanzas && con('pedidos') ? completas((x, y) => supabase.from('erp_factura_camiones').select('id, asignacion_id').eq('activa', true).order('id').range(x, y)) : null,
    ]);
    // El archivo adjunto respalda un número, pero nadie lo comprobó: no es lo mismo que una factura registrada.
    const viajes = finanzas && con('pedidos') && !d.error ? [...new Set(d.filas.map((x) => x.mision_id))] : [], bloques = Array.from({ length: Math.ceil(viajes.length / 150) }, (_, i) => viajes.slice(i * 150, i * 150 + 150));
    const adj = await Promise.all(bloques.map((b) => completas((x, y) => supabase.from('documentos').select('id, mision_id, asignacion_id, numero, nombre_original').eq('tipo', 'factura').is('reemplazado_por', null).in('mision_id', b).order('id').range(x, y))));
    const malas = new Map<string, number>();
    for (const x of (rs.data ?? []) as Reserva[]) { const id = x.pedido_id ?? x.nota_id; if (x.sin_respaldo && id) malas.set(id, (malas.get(id) ?? 0) + Number(x.pendiente_kg)); }
    return { sinRespaldo: rs.error ? null : malas, facturas: !f ? undefined : f.error ? null : ((f.data ?? []) as FilaFactura[]), facturasPrevias: !fa ? undefined : fa.error ? null : ((fa.data ?? []) as FilaFactura[]),
      despachos: d.error ? null : d, despachosPrevios: da && !da.error ? da : null, porFacturar: !pf || pf.error ? null : resumenPorFacturar((pf.data ?? []) as FilaPorFacturar[]), ciclos: !ci ? undefined : ci.error ? null : ((ci.data ?? []) as Ciclo[]),
      adjuntos: adj.some((x) => x.error) ? null : adj.flatMap((x) => (x.data ?? []) as unknown as FacturaAdjunta[]),
      facturados: !fc || fc.error ? null : new Set(((fc.data ?? []) as unknown as { asignacion_id: string }[]).map((x) => x.asignacion_id)) };
  };
  const dinero = async (): Promise<DatosFinanzas | null> => {
    if (!con('finanzas')) return null;
    const vacio: DatosFinanzas = { acceso: finanzas, totales: null, tc: null, cobertura: null, cobrar: null, pagar: null, soyaSinPrecio: null, porFacturar: null, prevision: null, costosAprobados: null, leido: fechaHoraBo(leido) };
    if (!finanzas) return vacio;
    const [pos, ctas, concil, cobrar, prov, pf, prev, costos, soya, cuotas] = await Promise.all([
      supabase.rpc('erp_posicion', { p_dias: 7 }), supabase.rpc('erp_cuentas_propias'), supabase.rpc('erp_conciliaciones_lista'), leerCarteraClientes(supabase, hoy, true).catch(() => null), leerCarteraProveedores(supabase, hoy, true).catch(() => null),
      supabase.rpc('erp_camiones_por_facturar'), supabase.rpc('tes_prevision', { p_unidad: null, p_dias: 30 }), supabase.from('costos_cierre').select('id', { count: 'exact', head: true }).eq('estado', 'aprobado'), supabase.rpc('erp_soya_lotes'),
      // Cobranzas, el módulo anterior: todavía guarda facturas que Cuentas por cobrar no tiene. Se muestra aparte, sin sumar.
      permisos.veCobranzas ? supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: null }) : null,
    ]);
    const x = pos.data as { totales: { BOB: number; USD: number }; tc: number | null; soya: { lotes: number; kg: number } } | null;
    const viejas = cuotas && !cuotas.error ? cartera(leerCuotas(cuotas.data), hoy) : null, deMoneda = (m: 'BOB' | 'USD') => { const t = totalesCartera(viejas!, m); return { saldo: t.saldo, vencido: t.vencido, porFacturar: t.porFacturar }; };
    const cerradas = concil.error ? null : new Set(((concil.data ?? []) as { cuenta_id: string; cerrada_en: string | null }[]).filter((c) => c.cerrada_en).map((c) => c.cuenta_id));
    return { ...vacio, totales: pos.error || !x ? null : { BOB: Number(x.totales.BOB), USD: Number(x.totales.USD) }, tc: x?.tc ?? null, historico: !cuotas ? undefined : viejas ? { BOB: deMoneda('BOB'), USD: deMoneda('USD') } : null, cobrar, pagar: prov?.filas ?? null,
      cuentas: ctas.error ? null : ((xs) => ({ activas: xs.length, aprobadas: xs.filter((c) => c.saldo_inicial_estado === 'aprobado').length }))(((ctas.data ?? []) as CuentaPropia[]).filter((c) => c.activa)),
      cobertura: ctas.error ? 'No se pudo comprobar si las cuentas tienen su saldo inicial aprobado.' : avisoCobertura((ctas.data ?? []) as CuentaPropia[], cerradas),
      soyaSinPrecio: x?.soya ? { lotes: Number(x.soya.lotes), kg: Number(x.soya.kg) } : null, porFacturar: pf.error ? null : ((pf.data ?? []) as unknown[]).length,
      prevision: prev.error ? null : (prev.data as Prevision | null), costosAprobados: costos.error ? null : (costos.count ?? 0), soya: soya.error ? null : ((soya.data ?? []) as LoteSoya[]).map((x) => ({ numero: x.numero, producto: x.producto, camiones: Number(x.camiones), kilos: Number(x.kilos), precio_t: num(x.precio_t), monto: num(x.monto), moneda: x.moneda, pagado: Number(x.pagado) || 0 })) };
  };
  const pendientes = async () => (con('pendientes') ? leerTrabajo(supabase, permisos, hoy, { panel: true }) : null);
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

  /** Lo propio del Centro de control de producción: paradas, máquinas, silos con su producto, lotes sin turno, fórmula, energía, cierres y costos aprobados. */
  const centro = async (): Promise<DatosCentro | null> => {
    if (!con('centro')) return null;
    const enTurno = 'turno:turnos_planta!inner(fecha)';
    const [pa, eq, di, si, li, prod, mo, lo, fo, en, ci, co, sa, cd] = await Promise.all([
      supabase.rpc('paradas_produccion', { ...rango, p_linea: null }), supabase.from('equipos_planta').select('id, nombre, linea_id, capacidad_kg_h, horometro').eq('activo', true).order('nombre'),
      supabase.from('iot_devices').select('equipo_id, estado, instalado_en').eq('activo', true), supabase.from('silos').select('id, codigo, producto_id'), supabase.from('lineas_planta').select('id, producto_id, cierre_dia_desde').eq('activo', true),
      supabase.from('productos').select('id, nombre, producto_base_id, activo').limit(1000), supabase.from('motivos_planta').select('id, nombre').limit(1000),
      completas((x, y) => supabase.from('lotes_producidos').select('id, codigo, estado, producto_id, fecha_produccion, kg_producidos, creado_en, turno_id, clase, origen, lote_origen_id').gte('fecha_produccion', p.desde).lte('fecha_produccion', p.hasta).order('id').range(x, y)),
      supabase.from('formulacion_versiones').select('id, version, vigente_desde, tolerancia_pts, formulacion:formulaciones(codigo, activo)').eq('estado', 'aprobada').lte('vigente_desde', `${p.hasta}T23:59:59-04:00`).order('vigente_desde', { ascending: false }).limit(20),
      supabase.from('lecturas_energia_turno').select(`turno_id, ${enTurno}`).gte('turno.fecha', p.desde).lte('turno.fecha', p.hasta).limit(1000),
      supabase.from('cierres_dia_planta').select('linea_id, fecha').neq('estado', 'anulado').gte('fecha', sumarDias(p.hasta, -30)).lte('fecha', p.hasta).order('fecha', { ascending: false }).limit(200),
      supabase.from('costos_cierre').select('mes, version, costo_usd_t, toneladas_mes, aprobado_en, producto:productos(nombre)').eq('estado', 'aprobado').gte('mes', `${p.desde.slice(0, 7)}-01`).lte('mes', p.hasta).order('mes', { ascending: false }).limit(100),
      // El lote que descontó cada adición: es la prueba del producto que se usó ese día.
      con('balance') ? leerTodo<{ evento_turno_id: string; kg: number; lote: Uno<{ codigo: string; producto_id: string }> }>((x, y) => supabase.from('movimientos_lote').select('id, evento_turno_id, kg, lote:lotes_producidos!inner(codigo, producto_id, clase), evento:eventos_turno!inner(anulado_en, turno:turnos_planta!inner(fecha))').eq('tipo', 'consumo').eq('lote.clase', 'aditivo').is('evento.anulado_en', null).gte('evento.turno.fecha', p.desde).lte('evento.turno.fecha', p.hasta).order('id').range(x, y)) : null,
      leerTodo<CierreRegistrado>((x, y) => supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado, registrado_en').neq('estado', 'anulado').gte('fecha', p.desde).lte('fecha', p.hasta).order('id').range(x, y)),
    ]);
    type Prod = { id: string; nombre: string; producto_base_id: string | null; activo: boolean };
    const productos = (prod.data ?? []) as Prod[], nombre = new Map(productos.map((x) => [x.id, x.nombre])), base = new Map(productos.map((x) => [x.id, x.producto_base_id ?? x.id])), lineas = (li.data ?? []) as { id: string; producto_id: string | null; cierre_dia_desde: string | null }[];
    // Un lote sin turno es de la única línea activa que hace su producto, igual que en Cumplimiento del plan. Si hay más de una, no se adivina.
    const lineaDe = (id: string | null) => { const xs = lineas.filter((l) => l.producto_id && l.producto_id === base.get(id ?? '')); return xs.length === 1 ? xs[0]!.id : null; };
    type Lote = { id: string; codigo: string; estado: string; producto_id: string; fecha_produccion: string; kg_producidos: number; creado_en: string; turno_id: string | null; clase: string; origen: string; lote_origen_id: string | null };
    const todos = lo.error ? null : ((lo.data ?? []) as unknown as Lote[]), sueltos = todos?.filter((x) => !x.turno_id && x.clase === 'terminado' && x.origen === 'produccion' && !x.lote_origen_id) ?? [];
    // Los movimientos dicen si el lote entró por un turno y si alguien corrigió su cantidad después.
    const bloques = Array.from({ length: Math.ceil(sueltos.length / 100) }, (_, i) => sueltos.slice(i * 100, i * 100 + 100).map((x) => x.id)), movs = await Promise.all(bloques.map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, tipo, kg, evento_turno_id, envasado_silo_id').in('lote_id', b).order('id').range(x, y))));
    type Mov = { lote_id: string; tipo: string; kg: number; evento_turno_id: string | null; envasado_silo_id: string | null };
    const mv = movs.flatMap((x) => (x.data ?? []) as unknown as Mov[]), malos = !todos || movs.some((x) => x.error) || !!li.error || !!prod.error;
    const lotes = malos ? null : sueltos.flatMap((x): LoteSinTurno[] => {
      const ms = mv.filter((m) => m.lote_id === x.id), partes = ms.filter((m) => m.tipo === 'produccion'), propias = partes.filter((m) => !m.evento_turno_id && !m.envasado_silo_id), kg = partes.length ? propias.reduce((s, m) => s + Number(m.kg), 0) : Number(x.kg_producidos);
      return kg ? [{ codigo: x.codigo, producto: nombre.get(x.producto_id) ?? 'Sin producto', linea_id: lineaDe(x.producto_id), fecha: x.fecha_produccion, kg, registrado: x.creado_en, ajustes: ms.filter((m) => m.tipo === 'ajuste').reduce((s, m) => s + Number(m.kg), 0) }] : [];
    });
    const iniciales = !todos || li.error || prod.error ? null : todos.filter((x) => x.origen === 'inventario_inicial' && x.clase === 'terminado').map((x): LoteInicial => ({ codigo: x.codigo, producto: nombre.get(x.producto_id) ?? 'Sin producto', linea_id: lineaDe(x.producto_id), fecha: x.fecha_produccion, kg: Number(x.kg_producidos) }));
    const salidas = new Map<string, Salida[]>();
    for (const x of sa ?? []) { const l = uno(x.lote); if (l) salidas.set(x.evento_turno_id, [...(salidas.get(x.evento_turno_id) ?? []), { producto_id: l.producto_id, producto: nombre.get(l.producto_id) ?? 'Sin producto', lote: l.codigo, kg: Math.abs(Number(x.kg)) }]); }
    type Version = { id: string; version: number; vigente_desde: string; tolerancia_pts: number; formulacion: Uno<{ codigo: string; activo: boolean }> };
    const v = ((fo.data ?? []) as unknown as Version[]).find((x) => uno(x.formulacion)?.activo), ing = v ? await supabase.from('formulacion_ingredientes').select('producto_id, pct').eq('version_id', v.id) : null;
    const formula: Formula | null | undefined = fo.error || ing?.error ? undefined : v ? { codigo: uno(v.formulacion)!.codigo, version: Number(v.version), desde: v.vigente_desde, tolerancia: Number(v.tolerancia_pts), pct: new Map(((ing?.data ?? []) as { producto_id: string; pct: number }[]).map((x) => [x.producto_id, Number(x.pct)])) } : null;
    const reloj = new Map(((di.data ?? []) as { equipo_id: string; estado: string; instalado_en: string | null }[]).map((x) => [x.equipo_id, x])), cierres = new Map<string, string>();
    for (const x of (ci.data ?? []) as { linea_id: string; fecha: string }[]) if (!cierres.has(x.linea_id)) cierres.set(x.linea_id, x.fecha);
    return {
      paradas: pa.error ? null : ((pa.data ?? []) as Parada[]), equipos: ((eq.data ?? []) as { id: string; nombre: string; linea_id: string; capacidad_kg_h: number | null; horometro: boolean | null }[]).map((x): EquipoLinea => ({ id: x.id, nombre: x.nombre, linea_id: x.linea_id, capacidad: num(x.capacidad_kg_h), enServicio: reloj.get(x.id)?.estado === 'operativo_validado', instalado: !!reloj.get(x.id)?.instalado_en, conHorometro: !!x.horometro || reloj.has(x.id) })),
      silos: new Map(((si.data ?? []) as { id: string; codigo: string; producto_id: string | null }[]).map((x) => [x.id, { codigo: x.codigo, producto_id: x.producto_id, producto: nombre.get(x.producto_id ?? '') ?? null }])), lotes, nombresLote: new Map((todos ?? []).map((x) => [x.id, { codigo: x.codigo, estado: x.estado }])),
      motivos: new Map(((mo.data ?? []) as { id: string; nombre: string }[]).map((x) => [x.id, x.nombre])), productos: nombre, clases: new Map(lineas.map((l) => [l.id, productos.filter((x) => x.activo && x.producto_base_id && x.producto_base_id === l.producto_id).map((x) => x.nombre)])),
      formula, energia: en.error ? null : new Set(((en.data ?? []) as unknown as { turno_id: string }[]).map((x) => x.turno_id)).size, cierres: ci.error ? null : cierres, salidas, iniciales, cierresDia: cd, cierreDesde: new Map(lineas.map((l) => [l.id, l.cierre_dia_desde])),
      costos: co.error || !permisos.veCostoPlanta ? null : ((co.data ?? []) as unknown as { mes: string; version: number; costo_usd_t: number; toneladas_mes: number | null; aprobado_en: string | null; producto: Uno<{ nombre: string }> }[]).map((x): CostoMes => ({ mes: x.mes, producto: uno(x.producto)?.nombre ?? 'Sin producto', version: x.version, usd_t: Number(x.costo_usd_t), toneladas: num(x.toneladas_mes), aprobado: x.aprobado_en })),
    };
  };
  /** Reservas que Calidad dejó sin respaldo: el Centro de control las necesita sin leer ventas. */
  const reservasMalas = async (): Promise<Map<string, number> | undefined> => {
    if (!con('cobertura')) return undefined;
    const { data, error } = await supabase.rpc('exi_reservas_lista', { p_estado: 'activa' }), m = new Map<string, number>();
    for (const x of error ? [] : ((data ?? []) as Reserva[])) { const id = x.pedido_id ?? x.nota_id; if (x.sin_respaldo && id) m.set(id, (m.get(id) ?? 0) + Number(x.pendiente_kg)); }
    return m;
  };

  /** Lotes por ubicación, Calidad y conteo. Primero se comprueba el conteo a ciegas: si lo hay, no se consulta nada de esto. */
  const almacen = async (): Promise<DatosPanel['almacen']> => (!con('almacen') ? undefined : saldosOcultos({ silos: await silos(), cuenta: puedeContar(permisos) }) ? null : leerAlmacen(supabase, con, leido, finanzas && permisos.veCostoPlanta, finanzas));

  const [pr, si, co, re, ve, di, pe, de, pl, ce, rm, al] = await Promise.all([produccion(), silos(), compromisos(), resto(), ventas(), dinero(), pendientes(), desempeno(), planta(), centro(), reservasMalas(), almacen()]);
  const cuenta = puedeContar(permisos), oculto = saldosOcultos({ silos: si, cuenta });
  if (pr) pr.oculto = oculto;
  if (di?.soyaSinPrecio && oculto) di.soyaSinPrecio = { ...di.soyaSinPrecio, kg: null };
  const inventario: DatosInventario | null = re && con('inventario') ? { silos: si, confiabilidad: re.conf, existencias: re.ex, compromisos: co, materias: re.plan.error ? null : re.plan.materiaPrima.materias,
    bases: new Map(re.plan.productos.map((x) => [x.id, x.base])), nombres: new Map(re.plan.catalogo.map((x) => [x.id, x.nombre])), cuenta, leido } : null;
  const comercial: DatosComercial | null = ve ? { ...ve, compromisos: co, oculto, hoy, plan: re ? planPanel(re.plan, re.plazos) : undefined, existencias: re?.ex ? existenciasPorBase(re.ex, re.plan) : null } : null;

  const pp = re && planPanel(re.plan, re.plazos), cobertura: DatosCobertura | null | undefined = !con('cobertura') ? undefined : !re ? null : { oculto: !!oculto, plazos: re.plazos, pedidos: !co || !pp ? null : coberturaPedidos(co, pp, hoy, rm, true, re.ex ? existenciasPorBase(re.ex, re.plan) : undefined) };

  const fuentes: Fuente[] = [], hora = fechaHoraBo(leido);
  if (pr) fuentes.push(pr.error ? { nombre: 'Producción', dato: 'No se pudo leer', estado: 'error' } : { nombre: 'Producción', dato: ultimoTurno(pr) ? `Último turno ${fechaBo(ultimoTurno(pr))}` : 'Sin turnos en el período', estado: 'leida' });
  if (inventario) { const o = saldosOcultos(inventario); fuentes.push({ nombre: 'Existencias', dato: o ? (o.falta === 'conteo' ? 'Conteo físico abierto' : 'No se pudo leer') : `Saldo al ${fechaHoraBo(si!.calculado_en)}`, estado: o ? (o.falta === 'conteo' ? 'conteo' : 'error') : 'leida' }); }
  if (comercial) {
    fuentes.push(comercial.facturas === undefined ? { nombre: 'Ventas', dato: 'Sin acceso', estado: 'acceso' } : comercial.facturas ? { nombre: 'Ventas', dato: ultimaVenta(comercial.facturas) ? `Última venta ${ultimaVenta(comercial.facturas)}` : 'Sin ventas en el período', estado: 'leida' } : { nombre: 'Ventas', dato: 'No se pudo leer', estado: 'error' });
    fuentes.push(comercial.despachos ? { nombre: 'Despachos', dato: ultimaSalida(comercial.despachos) ? `Última salida ${ultimaSalida(comercial.despachos)}` : 'Sin salidas en el período', estado: 'leida' } : { nombre: 'Despachos', dato: 'No se pudo leer', estado: 'error' });
  }
  if (di) fuentes.push(!di.acceso ? { nombre: 'Finanzas', dato: 'Sin acceso', estado: 'acceso' } : di.totales ? { nombre: 'Finanzas', dato: `Saldo al ${hora}`, estado: 'leida' } : { nombre: 'Finanzas', dato: 'No se pudo leer', estado: 'error' });
  if (pe) fuentes.push(pe.sinLeer.length ? { nombre: 'Pendientes', dato: `Incompletos: faltan ${pe.sinLeer.join(' y ')}`, estado: 'error' } : { nombre: 'Pendientes', dato: `Al ${hora}`, estado: 'leida' });
  if (de) fuentes.push({ nombre: 'Desempeño', dato: de.tiempos && de.turnos ? `Al ${hora}` : 'No se pudo leer', estado: de.tiempos && de.turnos ? 'leida' : 'error' });
  if (oculto && !inventario) fuentes.push(oculto.falta === 'conteo' ? { nombre: 'Existencias', dato: 'Conteo físico abierto', estado: 'conteo' } : { nombre: 'Existencias', dato: 'No se pudo comprobar si hay un conteo', estado: 'error' });
  return { hoy, periodo: p, leido, planta: pl, produccion: pr, inventario, comercial, finanzas: di, pendientes: pe, desempeno: de, fuentes, ...(con('centro') ? { centro: ce, saldoSilos: { silos: si, cuenta } } : {}), cobertura, ...(con('almacen') ? { almacen: al } : {}) };
}
