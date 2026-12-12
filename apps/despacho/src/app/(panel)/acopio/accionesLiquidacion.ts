'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerDecimal } from '@/lib/acopioCalidad';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/**
 * Fase 1 · C · Acciones de los precios de compra, las reglas y las liquidaciones del acopio. Todo pasa por las funciones
 * de la base, que revisan permisos, separación de funciones y datos otra vez, y vuelven a calcular los importes.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** Mensaje claro para el operador: los de la base ya vienen en español; nunca detalles técnicos. */
function mensaje(error: { code?: string; message?: string }): string {
  const m = (error.message ?? '').replace(/^.*?ERROR:\s*/, '');
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'Los precios y las liquidaciones del acopio no están disponibles en esta base. Avise al administrador del sistema.';
  }
  if (/row-level security|permission denied/i.test(m)) return 'No tiene permiso para esta acción.';
  if (/violates|constraint|syntax|invalid input/i.test(m)) return 'No se pudo guardar. Revise los datos y vuelva a intentar.';
  return m || 'No se pudo guardar.';
}

const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });

/** Número escrito con coma decimal → texto con punto para la base; vacío → null; NaN si no es número. */
function decimal(t: string | null): string | null | typeof NaN {
  const v = leerDecimal(t);
  return v === null ? null : Number.isNaN(v) ? NaN : (t ?? '').trim().replace(/\s*%$/, '').replace(/\s+/g, '').replace(',', '.');
}

const rutasLiquidacion = (id: string | null) => {
  revalidatePath('/acopio/liquidaciones');
  if (id) revalidatePath(`/acopio/liquidaciones/${id}`);
};
const rutasPrecios = () => {
  revalidatePath('/acopio/precios');
  revalidatePath('/acopio/liquidaciones');
};

// ---------------------------------------------------------------------------
// Liquidaciones
// ---------------------------------------------------------------------------

/** Preparar una liquidación nueva o recalcular un borrador. Va al detalle. */
export async function prepararLiquidacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  if (!proveedor) return falta('proveedor_id', 'Elija el productor.');
  const boletas = f.getAll('boletas').filter((x): x is string => typeof x === 'string' && x !== '');
  if (boletas.length === 0) return { ok: false, mensaje: 'Elija al menos una boleta.' };
  const tc = decimal(texto(f, 'tipo_cambio'));
  if (Number.isNaN(tc)) return falta('tipo_cambio', 'El tipo de cambio debe ser un número (bolivianos por dólar).');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('preparar_liquidacion_acopio', {
    p_datos: {
      id: texto(f, 'id'), proveedor_id: proveedor, boletas, moneda: texto(f, 'moneda'), tipo_cambio: tc, observaciones: texto(f, 'observaciones'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  const id = (data as { id: string }).id;
  rutasLiquidacion(id);
  redirect(`/acopio/liquidaciones/${id}?ok=calculada`);
}

/** Enviar a revisión, devolver a borrador (con motivo), aprobar o anular (con motivo). */
export async function cambiarEstadoLiquidacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const paso = texto(f, 'paso');
  if (!id || !paso) return { ok: false, mensaje: 'Falta la liquidación. Recargue la página.' };
  const motivo = texto(f, 'motivo');
  const supabase = await crearClienteServidor();
  let r;
  if (paso === 'enviar') r = await supabase.rpc('enviar_liquidacion_acopio', { p_id: id });
  else if (paso === 'aprobar') r = await supabase.rpc('aprobar_liquidacion_acopio', { p_id: id });
  else if (paso === 'devolver' || paso === 'anular') {
    if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo (al menos 5 letras).');
    r = await supabase.rpc(paso === 'devolver' ? 'devolver_liquidacion_acopio' : 'anular_liquidacion_acopio', { p_id: id, p_motivo: motivo });
  } else return { ok: false, mensaje: 'Acción desconocida.' };
  if (r.error) return { ok: false, mensaje: mensaje(r.error) };
  rutasLiquidacion(id);
  revalidatePath('/acopio/microlotes');
  redirect(`/acopio/liquidaciones/${id}?ok=${paso}`);
}

// ---------------------------------------------------------------------------
// Precios y reglas
// ---------------------------------------------------------------------------

/** Precio de compra nuevo de un calibre (cierra el abierto anterior el día antes). */
export async function guardarPrecio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const precio = decimal(texto(f, 'precio_kg'));
  if (precio === null) return falta('precio_kg', 'Escriba el precio por kg.');
  if (Number.isNaN(precio)) return falta('precio_kg', 'El precio debe ser un número (por kg).');
  if (!texto(f, 'vigente_desde')) return falta('vigente_desde', 'Escriba desde qué fecha vale el precio.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_precio_acopio', {
    p_datos: {
      clase_id: texto(f, 'clase_id'), moneda: texto(f, 'moneda'), precio_kg: precio, vigente_desde: texto(f, 'vigente_desde'),
      vigente_hasta: texto(f, 'vigente_hasta'), motivo: texto(f, 'motivo'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasPrecios();
  return { ok: true, mensaje: 'Precio guardado.' };
}

/** Cerrar un precio en una fecha (con motivo). */
export async function cerrarPrecio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const hasta = texto(f, 'vigente_hasta');
  if (!id) return { ok: false, mensaje: 'Falta el precio. Recargue la página.' };
  if (!hasta) return falta('vigente_hasta', 'Escriba hasta qué fecha vale el precio.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_precio_acopio', { p_id: id, p_hasta: hasta, p_motivo: texto(f, 'motivo') });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasPrecios();
  return { ok: true, mensaje: 'Precio cerrado.' };
}

/** Reglas generales: método y tolerancia de la reclasificación, rubro del conteo, pendientes y moneda. */
export async function guardarReglasLiquidacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tol = decimal(texto(f, 'reclasificacion_tolerancia_pct'));
  if (tol === null || Number.isNaN(tol)) return falta('reclasificacion_tolerancia_pct', 'La tolerancia debe ser un número (%).');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_reglas_liquidacion_acopio', {
    p_datos: {
      reclasificacion_metodo: texto(f, 'reclasificacion_metodo'), reclasificacion_tolerancia_pct: tol, conteo_rubro: texto(f, 'conteo_rubro') ?? '',
      pendiente_bloquea: texto(f, 'pendiente_bloquea') === 'true', liquidacion_moneda: texto(f, 'liquidacion_moneda'), motivo: texto(f, 'motivo'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasPrecios();
  return { ok: true, mensaje: data ? 'Reglas guardadas.' : 'No había cambios.' };
}

/** Un descuento por calidad (daño mayor, daño menor, impurezas críticas). */
export async function guardarDescuento(_: Resultado | null, f: FormData): Promise<Resultado> {
  const regla = texto(f, 'regla');
  if (!regla) return { ok: false, mensaje: 'Falta el descuento. Recargue la página.' };
  const umbral = decimal(texto(f, 'umbral'));
  if (Number.isNaN(umbral)) return falta('umbral', 'El umbral debe ser un número.');
  const monto = decimal(texto(f, 'monto_kg'));
  if (Number.isNaN(monto)) return falta('monto_kg', 'El descuento por kg debe ser un número.');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_descuento_acopio', {
    p_regla: regla,
    p_datos: {
      rubro: texto(f, 'rubro') ?? '', umbral, monto_kg: monto, moneda: texto(f, 'moneda'), activo: texto(f, 'activo') === 'true', motivo: texto(f, 'motivo'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasPrecios();
  return { ok: true, mensaje: data ? 'Descuento guardado.' : 'No había cambios.' };
}

/** Límite de granos por onza de un calibre, o exento. */
export async function guardarCalibreLiquidacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const clase = texto(f, 'clase_id');
  if (!clase) return { ok: false, mensaje: 'Falta el calibre. Recargue la página.' };
  const limite = decimal(texto(f, 'limite_conteo'));
  if (Number.isNaN(limite)) return falta('limite_conteo', 'El límite de granos por onza debe ser un número.');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_calibre_liquidacion_acopio', {
    p_clase: clase, p_datos: { limite_conteo: limite, exento: texto(f, 'exento') === 'true', motivo: texto(f, 'motivo') },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasPrecios();
  return { ok: true, mensaje: data ? 'Calibre guardado.' : 'No había cambios.' };
}
