import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarPlanPlanta, type DatosPlan } from '@/lib/planServidor';
import { toneladasLibres } from '@/lib/planProduccion';
import { productoPorNombre } from '@/lib/whatsappCotizar';
import { DIAS_LIBRES, evaluarRespaldo, type CapacidadLinea, type LibresProducto } from '@/lib/libres';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Capacidad cargada y medida por línea activa. Sin la migración o sin permiso: lista vacía (no estorba). */
export async function cargarCapacidadLineas(supabase?: ClienteServidor): Promise<CapacidadLinea[]> {
  const cliente = supabase ?? (await crearClienteServidor());
  const { data, error } = await cliente.rpc('capacidad_medida_lineas');
  if (error) return [];
  return ((data ?? []) as CapacidadLinea[]).map((c) => ({
    ...c, turnos: Number(c.turnos) || 0, kg_producidos: Number(c.kg_producidos) || 0, horas_efectivas: Number(c.horas_efectivas) || 0,
    kg_h_medido: c.kg_h_medido == null ? null : Number(c.kg_h_medido), capacidad_kg_h: c.capacidad_kg_h == null ? null : Number(c.capacidad_kg_h),
  }));
}

/**
 * Toneladas libres a 30 días por producto, con la clave de cada producto activo (el base y sus presentaciones
 * apuntan a lo mismo). Solo productos que se planifican. Lee datos_plan_planta() (kg y fechas, sin clientes ni
 * costos), así que sirve también para comercial.
 */
export function armarLibres(datos: Pick<DatosPlan, 'planes' | 'productos'> & Partial<Pick<DatosPlan, 'materiaPrima' | 'lineas' | 'aprobado' | 'paradas'>>, lineas: CapacidadLinea[]): Record<string, LibresProducto> {
  const baseDe = new Map(datos.productos.map((p) => [p.id, p.base]));
  const porBase = new Map<string, LibresProducto>();
  for (const plan of datos.planes) {
    const id = plan.producto.producto_id;
    // Fase 3: con materia prima cargada en sus líneas, lo libre no pasa de lo que alcanza la materia prima.
    const tope = datos.materiaPrima?.topePorProducto[id];
    const { entregaDesde: _sinFuncion, ...resumen } = toneladasLibres(plan, DIAS_LIBRES, tope ?? null);
    const respaldo = evaluarRespaldo(plan, datos.lineas ?? [], lineas, datos.aprobado ?? null,
      datos.paradas ?? [], datos.materiaPrima, x => baseDe.get(x) ?? x);
    const medida = !respaldo.motivos.includes('capacidad sin medir') && !respaldo.motivos.includes('sin línea asignada');
    const limitaMP = tope != null && resumen.libresKg != null && tope + 0.5 < (toneladasLibres(plan, DIAS_LIBRES).libresKg ?? Infinity);
    porBase.set(id, { ...resumen, respaldo, producto_id: id, nombre: plan.producto.nombre, sinMedir: !medida, limitaMateriaPrima: limitaMP });
  }
  const salida: Record<string, LibresProducto> = {};
  for (const [id, l] of porBase) salida[id] = l;
  for (const p of datos.productos) { const l = porBase.get(p.base); if (l && p.id !== p.base && l.respaldo) salida[p.id] = { ...l, respaldo: {
    ...l.respaldo, motivos: [...l.respaldo.motivos, 'verificar clase específica con Almacenes'],
  } }; }
  return salida;
}

export async function cargarLibres(supabase?: ClienteServidor): Promise<Record<string, LibresProducto>> {
  const cliente = supabase ?? (await crearClienteServidor());
  const [datos, lineas] = await Promise.all([cargarPlanPlanta(cliente), cargarCapacidadLineas(cliente)]);
  if (datos.error) return {};
  return armarLibres(datos, lineas);
}

/** Lo libre del producto que nombra un texto (p. ej. lo que leyó la IA en el chat); null si no se planifica. */
export async function libresDeTexto(texto: string | null | undefined, supabase?: ClienteServidor): Promise<LibresProducto | null> {
  if (!texto) return null;
  const cliente = supabase ?? (await crearClienteServidor());
  const [datos, lineas] = await Promise.all([cargarPlanPlanta(cliente), cargarCapacidadLineas(cliente)]);
  if (datos.error) return null;
  const libres = armarLibres(datos, lineas);
  const producto = productoPorNombre(texto, datos.productos.filter((p) => libres[p.id]));
  return producto ? libres[producto.id] ?? null : null;
}
