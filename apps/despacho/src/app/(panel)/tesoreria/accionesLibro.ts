'use server';
import { createHash } from 'node:crypto';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerMonto } from '@/lib/tesoreria';
import { mensajeError } from '@/lib/errores';

/**
 * ERP · E2a · acciones del libro de tesorería. Las reglas (quién revisa, quién aprueba, límites, caja sin negativo,
 * un evento por efecto) viven en la base: 20280202000100_erp_e2a_libro.sql.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de tesorería (20280202000100_erp_e2a_libro.sql o 20280203000100_erp_e2b_modulos.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/tesoreria');
  revalidatePath('/tesoreria/libro');
  revalidatePath('/tesoreria/revisar');
}

async function rpc(nombre: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(nombre, args);
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: ok };
}

/** Huella del comprobante ya subido a «tesoreria/mov/…» (se calcula aquí, sobre el archivo guardado). */
async function huella(ruta: string | null): Promise<{ ok: true; sha: string | null } | { ok: false; mensaje: string }> {
  if (!ruta) return { ok: true, sha: null };
  if (!/^mov\/\d{4}\/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$/i.test(ruta)) return { ok: false, mensaje: 'El comprobante no es válido. Vuelva a adjuntarlo.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.storage.from('tesoreria').download(ruta);
  if (error || !data) return { ok: false, mensaje: 'No se pudo leer el comprobante subido. Vuelva a intentarlo.' };
  return { ok: true, sha: createHash('sha256').update(Buffer.from(await data.arrayBuffer())).digest('hex') };
}

export interface DatosMovimiento {
  clave: string; direccion: 'entra' | 'sale'; cuenta_id: string; fecha: string; monto: number;
  tercero_id: string | null; concepto_id: string; centro_id: string | null; referencia: string | null; nota: string | null;
  comprobante_ruta: string | null;
}

export type RespuestaLibro = { ok: true; mensaje: string; id: string; estado: string } | { ok: false; mensaje: string };

async function estadoDe(id: string): Promise<string> {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('tesoreria_operaciones').select('estado').eq('id', id).maybeSingle();
  return (data as { estado: string } | null)?.estado ?? 'por_revisar';
}

const textoGuardado = (estado: string) => estado === 'por_aprobar'
  ? 'Guardado. Queda POR APROBAR: lo aprueba administración o gerencia antes de sumar al saldo.'
  : 'Guardado. Queda POR REVISAR: otra persona lo compara con el comprobante y recién ahí suma al saldo.';

/** Cobro o pago manual (diseño «E2 registrar movimiento»). */
export async function registrarMovimiento(d: DatosMovimiento): Promise<RespuestaLibro> {
  if (!d.cuenta_id) return { ok: false, mensaje: 'Elija la cuenta o caja.' };
  if (!(d.monto > 0)) return { ok: false, mensaje: 'Escriba un monto mayor a cero.' };
  const h = await huella(d.comprobante_ruta);
  if (!h.ok) return h;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_movimiento_tesoreria', {
    p_datos: { ...d, comprobante_sha256: h.sha },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  const estado = await estadoDe(data as string);
  return { ok: true, id: data as string, estado, mensaje: textoGuardado(estado) };
}

export interface DatosTransferencia {
  clave: string; cuenta_origen: string; cuenta_destino: string; fecha: string; monto: number; tc: number | null;
  confirmar_tc: boolean; comision: number | null; comision_en: 'origen' | 'destino'; fecha_esperada: string | null;
  referencia: string | null; nota: string | null; comprobante_ruta: string | null;
}

/** Transferencia entre cuentas propias o cambio de moneda (neutra; la comisión va aparte). */
export async function registrarTransferencia(d: DatosTransferencia): Promise<RespuestaLibro> {
  if (!d.cuenta_origen || !d.cuenta_destino) return { ok: false, mensaje: 'Elija la cuenta de salida y la de entrada.' };
  if (!(d.monto > 0)) return { ok: false, mensaje: 'Escriba el monto que sale.' };
  const h = await huella(d.comprobante_ruta);
  if (!h.ok) return h;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_transferencia_tesoreria', {
    p_datos: { ...d, comprobante_sha256: h.sha },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  const estado = await estadoDe(data as string);
  return { ok: true, id: data as string, estado, mensaje: textoGuardado(estado) };
}

export async function revisarOperacion(id: string, _: Resultado | null): Promise<Resultado> {
  return rpc('revisar_operacion_tesoreria', { p_id: id }, 'Revisado: ya suma al saldo.');
}

export async function aprobarOperacion(id: string, _: Resultado | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_operacion_tesoreria', { p_id: id });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: data === 'confirmado' ? 'Aprobado: ya suma al saldo.' : 'Aprobación guardada. Falta la de otra persona.' };
}

export async function rechazarOperacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('rechazar_operacion_tesoreria', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Devuelto con su motivo. No suma al saldo.');
}

export async function marcarLlegada(movimiento: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = texto(f, 'fecha');
  if (!fecha) return { ok: false, mensaje: 'Elija la fecha en que se ve en el banco.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  return rpc('marcar_llegada_tesoreria', { p_movimiento: movimiento, p_fecha: fecha }, 'Llegó: ya suma en la cuenta de destino.');
}

export async function anularOperacion(id: string, conservarComision: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_operacion_tesoreria', {
    p_id: id, p_motivo: texto(f, 'motivo') ?? '', p_fecha: texto(f, 'fecha'), p_conservar_comision: conservarComision,
  }, 'Anulado con una reversa unida al original.');
}

export async function guardarLimites(_: Resultado | null, f: FormData): Promise<Resultado> {
  const uno = leerMonto(texto(f, 'una_aprobacion'));
  const dos = leerMonto(texto(f, 'dos_aprobaciones'));
  const pro = leerMonto(texto(f, 'propietario'));
  if (uno === null || dos === null || pro === null) return { ok: false, mensaje: 'Escriba los tres límites en Bs.' };
  const propietarios = f.getAll('propietarios').filter((v): v is string => typeof v === 'string' && v !== '');
  return rpc('guardar_limites_tesoreria', {
    p_datos: { una_aprobacion: uno, dos_aprobaciones: dos, propietario: pro, propietarios },
  }, 'Límites guardados.');
}

/** E2b · Tesorería elige la cuenta o caja de un pago de módulo que se guardó sin ella. */
export async function asignarCuentaPago(tipo: string, id: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  const cuenta = texto(f, 'cuenta_id');
  if (!cuenta) return { ok: false, mensaje: 'Elija la cuenta o caja.' };
  return rpc('asignar_cuenta_pago_tesoreria', { p_tipo: tipo, p_id: id, p_cuenta: cuenta }, 'Cuenta asignada: el pago ya está en el libro.');
}

/** E2b · Tesorería corrige concepto y centro de un movimiento pendiente (también los que llegan de los módulos). */
export async function reclasificarMovimiento(movimiento: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  const concepto = texto(f, 'concepto_id');
  if (!concepto) return { ok: false, mensaje: 'Elija el concepto.' };
  return rpc('reclasificar_movimiento_tesoreria', { p_movimiento: movimiento, p_concepto: concepto, p_centro: texto(f, 'centro_id') }, 'Concepto y centro cambiados.');
}
