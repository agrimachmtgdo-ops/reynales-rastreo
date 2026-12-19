'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerMonto } from '@/lib/tesoreria';
import { mensajeError } from '@/lib/errores';

/**
 * ERP · E6a · acciones de anticipos a proveedores. Las reglas (dos aprobaciones, aplicar sin mover la caja,
 * devolución, anulación) viven en la base: 20280209000100_erp_e6a_anticipos.sql.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de anticipos (20280209000100_erp_e6a_anticipos.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/tesoreria/anticipos');
  revalidatePath('/tesoreria/pagar');
  revalidatePath('/tesoreria/revisar');
  revalidatePath('/tesoreria/libro');
}

async function rpc(nombre: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(nombre, args);
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: ok };
}

export interface DatosAnticipo {
  tercero_id: string; finalidad: string; entrega_esperada: string | null; centro_id: string | null; cuenta_id: string; medio: string;
  fecha: string; monto: number; referencia: string | null; nota: string | null; comprobante_ruta: string | null;
}

export async function registrarAnticipoCxp(datos: DatosAnticipo): Promise<Resultado> {
  if (datos.comprobante_ruta && !/^cxp\/\d{4}\/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$/i.test(datos.comprobante_ruta)) {
    return { ok: false, mensaje: 'El comprobante no es válido. Vuelva a adjuntarlo.' };
  }
  return rpc('registrar_anticipo_cxp', { p_datos: datos },
    'Anticipo registrado. Espera dos aprobaciones (administración o gerencia, otras personas); recién entonces sale el dinero.');
}

export async function aprobarAnticipoCxp(id: string, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_anticipo_cxp', { p_id: id });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return {
    ok: true,
    mensaje: data === 'entregado'
      ? 'Aprobado: el anticipo sale y queda «Por revisar» en el libro.'
      : 'Aprobación guardada: falta la de otra persona.',
  };
}

export async function rechazarAnticipoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('rechazar_anticipo_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Anticipo rechazado: no sale dinero.');
}

export async function anularAnticipoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_anticipo_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Anticipo anulado. Si ya había salido, el libro se corrige solo.');
}

export async function aplicarAnticipoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const monto = leerMonto(texto(f, 'monto'));
  const cuota = texto(f, 'cuota_id');
  if (!cuota) return { ok: false, mensaje: 'Elija la cuota del documento.' };
  if (monto === null || monto <= 0) return { ok: false, mensaje: 'Escriba cuánto aplica.' };
  return rpc('aplicar_anticipo_cxp', { p_anticipo: id, p_cuota: cuota, p_monto: monto },
    'Anticipo aplicado: la deuda bajó y la caja no se movió (el dinero ya había salido).');
}

export async function quitarAplicacionAnticipoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('quitar_aplicacion_anticipo_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Aplicación quitada: el saldo volvió al anticipo.');
}

export async function devolverAnticipoCxp(id: string, clave: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const monto = leerMonto(texto(f, 'monto'));
  if (monto === null || monto <= 0) return { ok: false, mensaje: 'Escriba cuánto devolvió.' };
  return rpc('devolver_anticipo_cxp', {
    p_datos: {
      clave, anticipo_id: id, cuenta_id: texto(f, 'cuenta_id'), medio: texto(f, 'medio'), fecha: texto(f, 'fecha'), monto,
      referencia: texto(f, 'referencia'),
    },
  }, 'Devolución registrada: queda «Por revisar» en el libro hasta que otra persona la vea en el banco o la caja.');
}

export async function anularDevolucionAnticipoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_devolucion_anticipo_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Devolución anulada: el saldo volvió al anticipo.');
}
