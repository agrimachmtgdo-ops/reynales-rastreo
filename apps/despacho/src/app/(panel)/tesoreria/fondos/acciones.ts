'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerMonto } from '@/lib/tesoreria';
import { mensajeError } from '@/lib/errores';

/**
 * ERP · E6b · acciones de fondos por rendir y caja chica. Las reglas (aprobación, rendición que cuadra, tope por gasto,
 * observados que esperan, reposición banco → caja) viven en la base: 20280220000100_erp_e6b_fondos_caja_chica.sql.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

const RUTA_FOTO = /^fon\/\d{4}\/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$/i;

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de fondos y caja chica (20280220000100_erp_e6b_fondos_caja_chica.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/tesoreria/fondos');
  revalidatePath('/tesoreria/caja-chica');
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

// ---------------------------------------------------------------------------
// Fondos por rendir
// ---------------------------------------------------------------------------
export interface DatosFondo {
  tercero_id: string; finalidad: string; centro_id: string | null; cuenta_id: string; medio: string; fecha: string; rinde_hasta: string;
  monto: number; referencia: string | null;
}

export async function registrarFondo(datos: DatosFondo): Promise<Resultado> {
  return rpc('registrar_fondo_rendir', { p_datos: datos },
    'Fondo registrado. Lo aprueba otra persona (administración o gerencia); recién entonces sale el dinero.');
}

export async function aprobarFondo(id: string, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_fondo_rendir', { p_id: id });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return {
    ok: true,
    mensaje: data === 'entregado' ? 'Aprobado: el fondo sale y queda «Por revisar» en el libro.' : 'Aprobación guardada: falta la de otra persona.',
  };
}

export async function rechazarFondo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('rechazar_fondo_rendir', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Fondo rechazado: no sale dinero.');
}

export async function anularFondo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_fondo_rendir', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Fondo anulado. Si ya había salido, el libro se corrige solo.');
}

export interface DatosGastoFondo {
  id?: string | null; fondo_id: string; fecha: string; comprobante: string; tipo_doc: string; concepto_id: string; centro_id: string | null;
  monto: number; foto_ruta: string | null;
}

export async function guardarGastoFondo(datos: DatosGastoFondo): Promise<Resultado> {
  if (datos.foto_ruta && !RUTA_FOTO.test(datos.foto_ruta)) return { ok: false, mensaje: 'La foto no es válida. Vuelva a adjuntarla.' };
  return rpc('guardar_gasto_fondo', { p_datos: datos },
    datos.foto_ruta ? 'Comprobante guardado.' : 'Comprobante guardado sin foto: queda observado hasta adjuntarla.');
}

export async function quitarGastoFondo(id: string, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  return rpc('quitar_gasto_fondo', { p_id: id }, 'Comprobante quitado de la rendición.');
}

export async function enviarRendicionFondo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const dev = leerMonto(texto(f, 'devolucion_monto')) ?? 0;
  if (dev < 0) return { ok: false, mensaje: 'La devolución no puede ser negativa.' };
  return rpc('enviar_rendicion_fondo', {
    p_datos: {
      fondo_id: id, devolucion_monto: dev,
      devolucion_cuenta_id: dev > 0 ? texto(f, 'devolucion_cuenta_id') : null,
      devolucion_medio: dev > 0 ? texto(f, 'devolucion_medio') : null,
      devolucion_fecha: dev > 0 ? texto(f, 'devolucion_fecha') : null,
    },
  }, 'Rendición enviada: la revisa otra persona (no quien la envía).');
}

export async function observarRendicionFondo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('observar_rendicion_fondo', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Rendición observada: vuelve al custodio con su nota.');
}

export async function aprobarRendicionFondo(id: string, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  return rpc('aprobar_rendicion_fondo', { p_id: id },
    'Rendición aprobada: el fondo se cerró. La devolución, si hubo, queda «Por revisar» en el libro.');
}

export async function pagarReintegroFondo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('pagar_reintegro_fondo', {
    p_datos: { fondo_id: id, cuenta_id: texto(f, 'cuenta_id'), medio: texto(f, 'medio'), fecha: texto(f, 'fecha'), referencia: texto(f, 'referencia') },
  }, 'Reintegro pagado: queda «Por revisar» en el libro.');
}

// ---------------------------------------------------------------------------
// Caja chica de fondo fijo
// ---------------------------------------------------------------------------
export interface DatosGastoCaja {
  clave: string; caja_id: string; fecha: string; descripcion: string; tipo_doc: string; concepto_id: string; centro_id: string | null;
  monto: number; foto_ruta: string | null;
}

export async function registrarGastoCaja(datos: DatosGastoCaja): Promise<Resultado> {
  if (datos.foto_ruta && !RUTA_FOTO.test(datos.foto_ruta)) return { ok: false, mensaje: 'La foto no es válida. Vuelva a adjuntarla.' };
  return rpc('registrar_gasto_caja', { p_datos: datos },
    datos.foto_ruta ? 'Gasto registrado: salió de la caja y queda «Por revisar» hasta la rendición.'
      : 'Gasto registrado sin foto: queda observado y no entra a la reposición hasta adjuntarla.');
}

export async function corregirGastoCaja(datos: { id: string; foto_ruta?: string | null; concepto_id?: string; centro_id?: string | null; descripcion?: string }): Promise<Resultado> {
  if (datos.foto_ruta && !RUTA_FOTO.test(datos.foto_ruta)) return { ok: false, mensaje: 'La foto no es válida. Vuelva a adjuntarla.' };
  return rpc('corregir_gasto_caja', { p_datos: datos }, 'Gasto corregido.');
}

export async function observarGastoCaja(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('observar_gasto_caja', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Gasto observado: espera y no entra a la reposición.');
}

export async function anularGastoCaja(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_gasto_caja', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Gasto anulado: el libro se corrige solo.');
}

export async function enviarRendicionCaja(caja: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const banco = texto(f, 'banco_id');
  if (!banco) return { ok: false, mensaje: 'Elija de qué banco sale la reposición.' };
  return rpc('enviar_rendicion_caja', { p_datos: { caja_id: caja, banco_id: banco } },
    'Rendición enviada: la revisa otra persona que no registró los gastos.');
}

export async function devolverRendicionCaja(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('devolver_rendicion_caja', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Rendición devuelta: los gastos quedan libres para corregirlos.');
}

export async function aprobarRendicionCaja(id: string, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  return rpc('aprobar_rendicion_caja', { p_id: id },
    'Rendición aprobada: los gastos quedaron confirmados y la reposición banco → caja queda «Por revisar» en el libro.');
}

export async function guardarConfigCajaChica(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tope = leerMonto(texto(f, 'tope'));
  const dias = Number(texto(f, 'dias'));
  if (tope === null) return { ok: false, mensaje: 'Escriba el tope por gasto.' };
  return rpc('guardar_caja_chica_config', { p_tope: tope, p_dias: dias }, 'Tope y plazo guardados.');
}
