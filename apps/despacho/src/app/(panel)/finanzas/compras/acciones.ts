'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerNumero } from '@/lib/compras';
import { mensajeError } from '@/lib/errores';

/**
 * Finanzas · F2 · acciones de compras. Las reglas (quién firma, tolerancias, cotejo) viven en la base:
 * 20280226000100_fin_f2_compras.sql. Aquí solo se arman los datos y se vuelve a la orden con el resultado.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de compras (20280226000100_fin_f2_compras.sql).';
  }
  return mensajeError(error);
}

function volver(id: string, r: { ok: boolean; texto: string }): never {
  revalidatePath('/finanzas/compras');
  revalidatePath(`/finanzas/compras/${id}`);
  revalidatePath('/finanzas');
  redirect(`/finanzas/compras/${id}?${r.ok ? 'ok' : 'error'}=${encodeURIComponent(r.texto)}`);
}

export interface DatosOrden {
  tercero_id: string; categoria: string; fecha: string; entrega_esperada: string | null; moneda: 'BOB' | 'USD';
  concepto_id: string; centro_id: string | null; plazo_dias: number; descripcion: string | null;
  lineas: { descripcion: string; unidad: string; cantidad: number; precio: number }[];
}

export async function crearOrden(datos: DatosOrden): Promise<{ ok: true; id: string } | { ok: false; mensaje: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_orden_compra', { p_datos: datos });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/finanzas/compras');
  return { ok: true, id: String(data) };
}

async function simple(id: string, nombre: string, args: Record<string, unknown>, ok: string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(nombre, args);
  if (error) volver(id, { ok: false, texto: mensaje(error) });
  volver(id, { ok: true, texto: nombre === 'firmar_orden_compra' && data === 'falta_otra' ? 'Firma registrada. Falta la firma del propietario.' : ok });
}

export async function firmarOrden(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  await simple(id, 'firmar_orden_compra', { p_id: id }, 'Orden firmada: ya se puede recibir la mercadería.');
}

export async function cerrarOrden(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  await simple(id, 'cerrar_orden_compra', { p_id: id }, 'Orden cerrada: lo que faltaba ya no se espera.');
}

export async function anularOrden(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  await simple(id, 'anular_orden_compra', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Orden anulada.');
}

/** Las cantidades vienen como cantidad_<linea_id> (y precio_<linea_id> en la factura). */
function lineas(f: FormData, conPrecio: boolean) {
  const res: { linea_id: string; cantidad: number; precio?: number }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('cantidad_') || typeof v !== 'string') continue;
    const lineaId = uuid(k.slice('cantidad_'.length));
    const n = leerNumero(v);
    if (!lineaId || !n) continue;
    const p = conPrecio ? leerNumero(texto(f, `precio_${lineaId}`)) : null;
    res.push(p ? { linea_id: lineaId, cantidad: n, precio: p } : { linea_id: lineaId, cantidad: n });
  }
  return res;
}

export async function recibir(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  await simple(id, 'registrar_recepcion_oc', {
    p_orden: id,
    p_datos: { fecha: texto(f, 'fecha'), nota: texto(f, 'nota'), recepcion_planta_id: uuid(texto(f, 'recepcion_planta_id')), lineas: lineas(f, false) },
  }, 'Recepción registrada.');
}

export async function anularRecepcion(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const rec = uuid(texto(f, 'recepcion'));
  if (!id || !rec) return;
  await simple(id, 'anular_recepcion_oc', { p_id: rec, p_motivo: texto(f, 'motivo') ?? '' }, 'Recepción anulada.');
}

export async function facturar(f: FormData) {
  const id = uuid(texto(f, 'id'));
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_factura_oc', {
    p_orden: id,
    p_datos: {
      tipo: 'factura', numero_proveedor: texto(f, 'numero_proveedor'), fecha: texto(f, 'fecha'),
      monto: leerNumero(texto(f, 'monto')), retencion_tipo: texto(f, 'retencion_tipo') ?? 'ninguna', lineas: lineas(f, true),
    },
  });
  if (error) volver(id, { ok: false, texto: mensaje(error) });
  const { data: doc } = await supabase.from('cxp_documentos').select('cotejo, cotejo_detalle').eq('id', String(data)).maybeSingle();
  const d = doc as { cotejo: string | null; cotejo_detalle: string | null } | null;
  volver(id, d?.cotejo === 'no_cuadra'
    ? { ok: false, texto: `Factura registrada, pero queda por aprobar en Por pagar. ${d.cotejo_detalle ?? ''}` }
    : { ok: true, texto: 'Factura registrada: cuadra con la orden y lo recibido, y ya figura en lo que debemos.' });
}
