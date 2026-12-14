import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { mapaBase } from '@/lib/lotesProducidos';
import { calcularPlan, capacidadProducto, sumarDias, type DemandaPlan, type ExistenciasPlan, type LineaPlan, type PlanProducto } from '@/lib/planProduccion';

export type { LineaPlan };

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
  /** Líneas activas con su capacidad diaria (para mostrar de dónde sale la capacidad del plan). */
  lineas: LineaPlan[];
  error: string | null;
}

export type FilaProducto = { id: string; nombre: string; producto_base_id: string | null; activo: boolean; se_planifica: boolean;
  capacidad_kg_dia: number | null; dias_liberacion: number; stock_seguridad_kg: number };
export type FilaExistencia = { producto_id: string; estado: string; fecha_produccion: string | null; kg: number };
export type FilaDemanda = { producto_id: string; fecha: string | null; hasta: string | null; origen: 'envio' | 'pedido'; kg: number };

export interface DatosCrudos {
  hoy?: string;
  productos?: FilaProducto[];
  lineas?: LineaPlan[];
  existencias?: FilaExistencia[];
  demanda?: FilaDemanda[];
  paradas?: Parada[];
}

/**
 * Lee los datos del plan (datos_plan_produccion(): todos los envíos y pedidos, ya sumados por producto y fecha,
 * sin clientes) y calcula el plan de cada producto que se planifica. Es el mismo para el panel, la tableta de
 * planta, el cotizador y WhatsApp: no depende de qué envíos ve quien mira.
 */
export async function cargarPlan(supabase?: ClienteServidor): Promise<DatosPlan> {
  const cliente = supabase ?? (await crearClienteServidor());
  const { data, error } = await cliente.rpc('datos_plan_produccion');
  const d = (data ?? {}) as DatosCrudos;
  return armarPlan(d.hoy ?? hoyBolivia(), d, error?.message ?? null);
}

/** El mismo plan para la tableta de planta (se deja el nombre para quien ya lo usa). */
export const cargarPlanPlanta = cargarPlan;

export function armarPlan(hoy: string, d: DatosCrudos, error: string | null): DatosPlan {
  const lista = d.productos ?? [];
  const baseDe = mapaBase(lista);
  const lineas = (d.lineas ?? []).map((l) => ({ ...l, horas_dia: Number(l.horas_dia) || 0,
    nominal_kg_dia: l.nominal_kg_dia == null ? null : Number(l.nominal_kg_dia), medida_kg_dia: l.medida_kg_dia == null ? null : Number(l.medida_kg_dia) }));
  const listaParadas = d.paradas ?? [];
  const hasta = sumarDias(hoy, DIAS_PLAN + SEMANAS_PLAN * 7);

  const demanda: DemandaPlan[] = (d.demanda ?? []).flatMap((x) => {
    const kg = Number(x.kg);
    if (!x.producto_id || !(kg > 0) || (x.fecha && x.fecha >= hasta)) return [];
    return [{ producto_id: baseDe(x.producto_id), kg, fecha: x.fecha, hasta: x.hasta, origen: x.origen }];
  });

  const diasLib = new Map(lista.map((p) => [p.id, Math.max(0, Number(p.dias_liberacion) || 0)]));
  const existencias = new Map<string, Required<ExistenciasPlan>>();
  for (const l of d.existencias ?? []) {
    const base = baseDe(l.producto_id);
    const x = existencias.get(base) ?? { liberadoKg: 0, enProcesoKg: 0, enProceso: [] };
    const kg = Number(l.kg) || 0;
    if (l.estado === 'liberado') x.liberadoKg += kg;
    else if (l.estado === 'en_produccion' || l.estado === 'en_analisis') {
      x.enProcesoKg += kg;
      x.enProceso.push({ kg, liberaEn: l.fecha_produccion ? sumarDias(l.fecha_produccion, diasLib.get(base) ?? 0) : null });
    }
    existencias.set(base, x);
  }

  const fechasParada = new Set(listaParadas.map((p) => p.fecha));
  const planificados = lista.filter((p) => p.activo && p.se_planifica && !p.producto_base_id);
  const planes = planificados.map((p) => {
    const cap = capacidadProducto(p.capacidad_kg_dia == null ? null : Number(p.capacidad_kg_dia),
      lineas.filter((l) => baseDe(l.producto_id) === p.id));
    return calcularPlan(
      { producto_id: p.id, nombre: p.nombre, capacidadKg: cap.kg, capacidadFuente: cap.fuente,
        diasLiberacion: Number(p.dias_liberacion) || 0, seguridadKg: Number(p.stock_seguridad_kg) || 0 },
      existencias.get(p.id) ?? { liberadoKg: 0, enProcesoKg: 0, enProceso: [] }, demanda, hoy, fechasParada, DIAS_PLAN, SEMANAS_PLAN,
    );
  });
  // Primero lo más urgente: quiebre más cercano.
  planes.sort((a, b) => (a.quiebre?.fecha ?? '9999').localeCompare(b.quiebre?.fecha ?? '9999') || a.producto.nombre.localeCompare(b.producto.nombre));

  const idsPlan = new Set(planificados.map((p) => p.id));
  const kgSin = new Map<string, number>();
  for (const x of demanda) if (!idsPlan.has(x.producto_id)) kgSin.set(x.producto_id, (kgSin.get(x.producto_id) ?? 0) + x.kg);
  const sinPlanificar = [...kgSin].map(([id, kg]) => ({ id, nombre: lista.find((p) => p.id === id)?.nombre ?? 'Producto', kg }));

  const productos = lista.filter((p) => p.activo).map((p) => ({ id: p.id, nombre: p.nombre, base: baseDe(p.id) }));
  return { hoy, planes, paradas: listaParadas, sinPlanificar, productos, lineas, error };
}
