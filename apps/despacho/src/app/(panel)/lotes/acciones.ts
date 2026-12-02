'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Resultado } from '../misiones/acciones';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const numero = (f: FormData, k: string) => {
  const v = texto(f, k);
  if (v === null) return null;
  // «1.250» con punto de miles o «1250,5» con coma decimal.
  const limpio = /^\d{1,3}(\.\d{3})+$/.test(v) ? v.replace(/\./g, '') : v.replace(',', '.');
  const n = Number(limpio);
  return Number.isFinite(n) ? n : NaN;
};

/** PRODUCCIÓN, ALMACÉN, LOGÍSTICA O ADMINISTRADOR: registra un lote producido (o del inventario inicial). */
export async function registrarLote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = texto(f, 'producto_id');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const presentacion = texto(f, 'presentacion') ?? 'saco_50';
  const cantidad = numero(f, 'cantidad');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba la cantidad producida.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  if (presentacion !== 'granel' && !Number.isInteger(cantidad)) {
    return { ok: false, mensaje: 'Los sacos o big bags van en números enteros.', campo: 'cantidad', errorCampo: 'Número entero.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_lote_producido', {
    p_datos: {
      producto_id: producto,
      codigo: texto(f, 'codigo'),
      fecha_produccion: texto(f, 'fecha_produccion'),
      presentacion,
      unidades: presentacion === 'granel' ? null : cantidad,
      kg: presentacion === 'granel' ? cantidad : null,
      nave: texto(f, 'nave'),
      observaciones: texto(f, 'observaciones'),
      inicial: f.get('inicial') === 'on',
    },
  });
  if (error) {
    const campo = /lote/i.test(error.message) && /existe|admite/.test(error.message) ? 'codigo' : /fecha/i.test(error.message) ? 'fecha_produccion' : undefined;
    return { ok: false, mensaje: error.message, campo, errorCampo: campo ? error.message : undefined };
  }
  revalidatePath('/lotes', 'layout');
  redirect(`/lotes/${data}?nuevo=1`);
}

/** Corrige número, fecha, nave u observaciones de un lote. */
export async function corregirLote(loteId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('corregir_lote_producido', {
    p_lote: loteId,
    p_datos: {
      codigo: texto(f, 'codigo'),
      fecha_produccion: texto(f, 'fecha_produccion'),
      nave: texto(f, 'nave') ?? '',
      observaciones: texto(f, 'observaciones') ?? '',
    },
  });
  if (error) return { ok: false, mensaje: error.message };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: 'Datos del lote corregidos.' };
}

/** Ajuste de inventario con motivo: entra (+) o sale (−) una cantidad. */
export async function ajustarLote(loteId: string, granel: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = numero(f, 'cantidad');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba la cantidad del ajuste.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Explique el motivo del ajuste.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const signo = f.get('sentido') === 'entra' ? 1 : -1;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('ajustar_lote', {
    p_lote: loteId, p_cantidad: signo * cantidad, p_motivo_tipo: texto(f, 'motivo_tipo'), p_motivo: motivo,
  });
  if (error) return { ok: false, mensaje: error.message };
  revalidatePath('/lotes', 'layout');
  const que = granel ? `${cantidad.toLocaleString('es-BO')} kg` : `${cantidad.toLocaleString('es-BO')} ${cantidad === 1 ? 'unidad' : 'unidades'}`;
  return { ok: true, mensaje: `Ajuste guardado: ${signo > 0 ? 'entraron' : 'salieron'} ${que}.` };
}
