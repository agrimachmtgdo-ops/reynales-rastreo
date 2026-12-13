import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { mapaBase } from '@/lib/lotesProducidos';
import { calcularPlan, sumarDias, type DemandaPlan, type PlanProducto } from '@/lib/planProduccion';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

export const DIAS_PLAN = 14;
export const SEMANAS_PLAN = 8;

export interface Parada { id: string; fecha: string; motivo: string }

export interface DatosPlan {
  hoy: string;
  planes: PlanProducto[];
  paradas: Parada[];
  /** Productos con pedidos en el Programa que no están marcados para planificar. */
  sinPlanificar: { id: string; nombre: string; kg: number }[];
  /** Productos activos con su producto base (las presentaciones suman a su base). */
  productos: { id: string; nombre: string; base: string }[];
  error: string | null;
}

type FilaProducto = { id: string; nombre: string; producto_base_id: string | null; activo: boolean; se_planifica: boolean;
  capacidad_kg_dia: number | null; dias_liberacion: number; stock_seguridad_kg: number };
type FilaLote = { producto_id: string; estado: string; saldo_kg: number; vence: string | null };
type FilaEnvio = { toneladas: number; fecha_carga_planificada: string | null; pedido: { producto_id: string | null; entrega_hasta: string | null } | null;
  misiones: { etapa: string; asignaciones: { tramo: number | null; kg_lotes: number | null; etapa: string }[] }[] };

/** Lee productos, lotes, envíos del Programa y paradas, y calcula el plan de cada producto que se planifica. */
export async function cargarPlan(supabase?: ClienteServidor): Promise<DatosPlan> {
  const cliente = supabase ?? (await crearClienteServidor());
  const hoy = hoyBolivia();
  const hasta = sumarDias(hoy, DIAS_PLAN + SEMANAS_PLAN * 7);
  const [{ data: productos, error: e1 }, { data: lotes, error: e2 }, { data: envios, error: e3 }, { data: paradas, error: e4 }] = await Promise.all([
    cliente.from('productos').select('id, nombre, producto_base_id, activo, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg').order('nombre'),
    cliente.from('lotes_producidos').select('producto_id, estado, saldo_kg, vence').eq('clase', 'terminado').gt('saldo_kg', 0).limit(5000),
    cliente.from('programa_envios')
      .select('toneladas, fecha_carga_planificada, pedido:pedidos!inner(producto_id, entrega_hasta), misiones(etapa, asignaciones(tramo, kg_lotes, etapa))')
      .in('estado', ['pendiente', 'en_curso']).or(`fecha_carga_planificada.lt.${hasta},fecha_carga_planificada.is.null`).limit(2000),
    cliente.from('paradas_planta').select('id, fecha, motivo').gte('fecha', hoy).order('fecha').limit(200),
  ]);
  const error = e1?.message ?? e2?.message ?? e3?.message ?? e4?.message ?? null;
  return armarPlan(hoy, (productos ?? []) as FilaProducto[], (lotes ?? []) as FilaLote[], (envios ?? []) as unknown as FilaEnvio[], (paradas ?? []) as Parada[], error);
}

/**
 * El mismo plan para la tableta de planta, que no lee pedidos ni lotes: los datos llegan de
 * datos_plan_planta() (solo kg y fechas, sin clientes).
 */
export async function cargarPlanPlanta(supabase?: ClienteServidor): Promise<DatosPlan> {
  const cliente = supabase ?? (await crearClienteServidor());
  const hoy = hoyBolivia();
  const hasta = sumarDias(hoy, DIAS_PLAN + SEMANAS_PLAN * 7);
  const { data, error } = await cliente.rpc('datos_plan_planta');
  const d = (data ?? {}) as { productos?: FilaProducto[]; lotes?: FilaLote[]; envios?: FilaEnvio[]; paradas?: Parada[] };
  const envios = (d.envios ?? []).filter((e) => !e.fecha_carga_planificada || e.fecha_carga_planificada < hasta);
  return armarPlan(hoy, d.productos ?? [], d.lotes ?? [], envios, d.paradas ?? [], error?.message ?? null);
}

function armarPlan(hoy: string, lista: FilaProducto[], lotes: FilaLote[], envios: FilaEnvio[], listaParadas: Parada[], error: string | null): DatosPlan {
  const baseDe = mapaBase(lista);

  // Pendiente de cargar = toneladas del envío − kg de lotes ya subidos a sus camiones de fábrica (igual que en Lotes).
  const demanda: DemandaPlan[] = envios.flatMap((e) => {
    if (!e.pedido?.producto_id) return [];
    const cargado = (e.misiones ?? []).filter((m) => m.etapa !== 'cancelado').flatMap((m) => m.asignaciones ?? [])
      .filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado').reduce((t, a) => t + Number(a.kg_lotes ?? 0), 0);
    const kg = Math.max(0, Number(e.toneladas) * 1000 - cargado);
    return kg > 0 ? [{ producto_id: baseDe(e.pedido.producto_id), kg, fecha: e.fecha_carga_planificada, hasta: e.pedido.entrega_hasta }] : [];
  });

  const existencias = new Map<string, { liberadoKg: number; enProcesoKg: number }>();
  for (const l of lotes) {
    if (l.vence && l.vence < hoy) continue;
    const base = baseDe(l.producto_id);
    const x = existencias.get(base) ?? { liberadoKg: 0, enProcesoKg: 0 };
    if (l.estado === 'liberado') x.liberadoKg += Number(l.saldo_kg);
    else if (l.estado === 'en_produccion' || l.estado === 'en_analisis') x.enProcesoKg += Number(l.saldo_kg);
    existencias.set(base, x);
  }

  const fechasParada = new Set(listaParadas.map((p) => p.fecha));
  const planificados = lista.filter((p) => p.activo && p.se_planifica && !p.producto_base_id);
  const planes = planificados.map((p) => calcularPlan(
    { producto_id: p.id, nombre: p.nombre, capacidadKg: p.capacidad_kg_dia == null ? null : Number(p.capacidad_kg_dia),
      diasLiberacion: Number(p.dias_liberacion) || 0, seguridadKg: Number(p.stock_seguridad_kg) || 0 },
    existencias.get(p.id) ?? { liberadoKg: 0, enProcesoKg: 0 }, demanda, hoy, fechasParada, DIAS_PLAN, SEMANAS_PLAN,
  ));
  // Primero lo más urgente: quiebre más cercano.
  planes.sort((a, b) => (a.quiebre?.fecha ?? '9999').localeCompare(b.quiebre?.fecha ?? '9999') || a.producto.nombre.localeCompare(b.producto.nombre));

  const idsPlan = new Set(planificados.map((p) => p.id));
  const kgSin = new Map<string, number>();
  for (const d of demanda) if (!idsPlan.has(d.producto_id)) kgSin.set(d.producto_id, (kgSin.get(d.producto_id) ?? 0) + d.kg);
  const sinPlanificar = [...kgSin].map(([id, kg]) => ({ id, nombre: lista.find((p) => p.id === id)?.nombre ?? 'Producto', kg }));

  const productos = lista.filter((p) => p.activo).map((p) => ({ id: p.id, nombre: p.nombre, base: baseDe(p.id) }));
  return { hoy, planes, paradas: listaParadas, sinPlanificar, productos, error };
}
