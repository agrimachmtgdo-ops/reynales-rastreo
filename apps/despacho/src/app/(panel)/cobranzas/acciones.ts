'use server';
import { createHash } from 'node:crypto';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerNumero } from '@/lib/numeros';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de Cobranzas (20270723000100_cobranzas_c1a.sql).';
  }
  return error.message;
}

function refrescar() {
  revalidatePath('/cobranzas');
  revalidatePath('/pedidos', 'layout');
}

export interface DatosAbono {
  cliente_id: string; cuenta_id: string | null; fecha_valor: string; moneda: 'USD' | 'BOB'; monto: number; medio: string;
  numero_operacion: string | null; banco_origen: string | null; ordenante: string | null; glosa: string | null;
  comprobante_ruta: string | null; aplicaciones: { cuota_id: string; monto: number }[]; confirmar: boolean;
  /** Ya vio el aviso de un abono parecido y guarda igual. */
  aceptarParecido?: boolean;
}

export type RespuestaAbono =
  | { ok: true; mensaje: string; id: string }
  | { ok: false; mensaje: string; parecidos?: { fecha_valor: string; monto: number; moneda: string; numero_operacion: string | null; estado: string }[] };

/**
 * Registra un abono. Si trae comprobante (ya subido a «cobranzas/<cliente>/…»), la huella SHA-256 se calcula
 * aquí sobre el archivo guardado: así un mismo PDF no se registra dos veces.
 */
export async function registrarAbono(d: DatosAbono): Promise<RespuestaAbono> {
  if (!d.cliente_id) return { ok: false, mensaje: 'Elija el cliente.' };
  if (!(d.monto > 0)) return { ok: false, mensaje: 'Escriba el monto del depósito.' };
  if (!d.fecha_valor) return { ok: false, mensaje: 'Escriba la fecha del depósito.' };
  const supabase = await crearClienteServidor();
  let sha256: string | null = null;
  if (d.comprobante_ruta) {
    if (!d.comprobante_ruta.startsWith(`${d.cliente_id}/`)) return { ok: false, mensaje: 'El comprobante no corresponde a este cliente.' };
    const { data: archivo, error } = await supabase.storage.from('cobranzas').download(d.comprobante_ruta);
    if (error || !archivo) return { ok: false, mensaje: 'No se pudo leer el comprobante subido. Vuelva a intentarlo.' };
    sha256 = createHash('sha256').update(Buffer.from(await archivo.arrayBuffer())).digest('hex');
  }
  if (!d.aceptarParecido) {
    const { data: par } = await supabase.rpc('abonos_parecidos', { p_cliente: d.cliente_id, p_monto: d.monto, p_fecha: d.fecha_valor });
    const parecidos = (par ?? []) as { fecha_valor: string; monto: number; moneda: string; numero_operacion: string | null; estado: string }[];
    if (parecidos.length) {
      return { ok: false, mensaje: 'Hay un abono del mismo cliente por el mismo monto en fechas cercanas. Revise que no sea el mismo depósito.', parecidos };
    }
  }
  const { data, error } = await supabase.rpc('registrar_abono', {
    p_datos: {
      cliente_id: d.cliente_id, cuenta_id: d.cuenta_id, fecha_valor: d.fecha_valor, moneda: d.moneda, monto: d.monto, medio: d.medio,
      numero_operacion: d.numero_operacion, banco_origen: d.banco_origen, ordenante: d.ordenante, glosa: d.glosa,
      comprobante_ruta: d.comprobante_ruta, comprobante_sha256: sha256, origen: 'manual', confirmar: d.confirmar,
      aplicaciones: d.aplicaciones.filter((a) => a.monto > 0),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, id: data as string, mensaje: d.confirmar ? 'Abono guardado y confirmado en banco.' : 'Abono guardado. Queda POR CONFIRMAR: Tesorería debe verlo en el banco.' };
}

export async function confirmarAbono(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_abono', { p_abono: id });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Abono confirmado en banco.' };
}

export async function anularAbono(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_abono', { p_abono: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Abono anulado. Sus aplicaciones dejaron de contar.' };
}

/** Aplica a una cuota lo que quedó a cuenta de un abono. */
export async function aplicarSaldoAbono(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cuota = texto(f, 'cuota_id');
  const monto = leerNumero(texto(f, 'monto'));
  if (!cuota) return { ok: false, mensaje: 'Elija la cuota.', campo: 'cuota_id', errorCampo: 'Dato obligatorio.' };
  if (monto == null || !(monto > 0)) return { ok: false, mensaje: 'Escriba el monto a aplicar.', campo: 'monto', errorCampo: 'Número mayor que cero.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aplicar_abono', { p_abono: id, p_aplicaciones: [{ cuota_id: cuota, monto }] });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Aplicado a la cuota.' };
}

/** Anota la factura de una cuota: con «días desde la factura» calcula el vencimiento. */
export async function registrarFactura(cuota: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const numero = texto(f, 'factura_numero');
  const fecha = texto(f, 'factura_fecha');
  if (!numero) return { ok: false, mensaje: 'Escriba el número de la factura.', campo: 'factura_numero', errorCampo: 'Dato obligatorio.' };
  if (!fecha) return { ok: false, mensaje: 'Escriba la fecha de la factura.', campo: 'factura_fecha', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_factura_cuota', { p_cuota: cuota, p_numero: numero, p_fecha: fecha, p_vence_el: texto(f, 'vence_el') });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Factura anotada.' };
}

/** Saldo inicial: factura de antes del sistema (con o sin pedido). */
export async function cargarSaldoInicial(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cliente = texto(f, 'cliente_id');
  const montoTexto = texto(f, 'monto');
  const monto = leerNumero(montoTexto);
  if (!cliente) return { ok: false, mensaje: 'Elija el cliente.', campo: 'cliente_id', errorCampo: 'Dato obligatorio.' };
  if (monto == null || Number.isNaN(monto) || monto <= 0) return { ok: false, mensaje: 'Escriba el monto de la factura.', campo: 'monto', errorCampo: 'Número mayor que cero.' };
  if (!texto(f, 'factura_numero')) return { ok: false, mensaje: 'Escriba el número de la factura.', campo: 'factura_numero', errorCampo: 'Dato obligatorio.' };
  if (!texto(f, 'factura_fecha')) return { ok: false, mensaje: 'Escriba la fecha de la factura.', campo: 'factura_fecha', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cargar_saldo_inicial', {
    p_datos: {
      cliente_id: cliente, pedido_id: texto(f, 'pedido_id'), monto, moneda: texto(f, 'moneda') ?? 'USD', termino: texto(f, 'termino') ?? 'otro',
      factura_numero: texto(f, 'factura_numero'), factura_fecha: texto(f, 'factura_fecha'), vence_el: texto(f, 'vence_el'), nota: texto(f, 'nota'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Saldo inicial cargado.' };
}

export async function proponerAjuste(cuota: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  const monto = leerNumero(texto(f, 'monto'));
  const motivo = texto(f, 'motivo');
  if (tipo !== 'credito' && tipo !== 'debito') return { ok: false, mensaje: 'Elija si es nota de crédito o de débito.' };
  if (monto == null || Number.isNaN(monto) || monto <= 0) return { ok: false, mensaje: 'Escriba el monto del ajuste.', campo: 'monto', errorCampo: 'Número mayor que cero.' };
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('proponer_ajuste_cxc', { p_cuota: cuota, p_tipo: tipo, p_monto: monto, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Ajuste propuesto: espera la aprobación de gerencia.' };
}

export async function resolverAjuste(id: string, aprobar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!aprobar && (!nota || nota.length < 5)) return { ok: false, mensaje: 'Escriba por qué se rechaza.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('resolver_ajuste_cxc', { p_ajuste: id, p_aprobar: aprobar, p_nota: nota });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: aprobar ? 'Ajuste aprobado.' : 'Ajuste rechazado.' };
}

/** R2 · Genera las cuotas de un pedido ya confirmado según sus términos. */
export async function generarCuotas(pedido: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('generar_cuotas_pedido', { p_pedido: pedido });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: `${data} cuota${data === 1 ? '' : 's'} generada${data === 1 ? '' : 's'}.` };
}

/** R2 · Une un saldo inicial (factura de antes del sistema) a la cuota de su pedido, sin cobrar dos veces. */
export async function unirSaldoInicial(saldo: string, pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const numero = texto(f, 'numero');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('unir_saldo_inicial', { p_saldo: saldo, p_pedido: pedido, p_numero: numero ? Number(numero) : null });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Saldo inicial unido a la cuota del pedido.' };
}

export interface CuotaEditada {
  numero: number; toneladas: number | null; monto: number; termino: string; vence_regla: string;
  vence_dias: number | null; vence_hecho: string | null; vence_el: string | null; nota: string | null;
}

/** R2 · Guarda las cuotas del pedido (deben cuadrar con lo que vale el pedido; lo valida la base). */
export async function guardarCuotas(pedido: string, cuotas: CuotaEditada[]): Promise<Resultado> {
  if (!cuotas.length) return { ok: false, mensaje: 'Indique al menos una cuota.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_cuotas_pedido', { p_pedido: pedido, p_cuotas: cuotas });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Cuotas guardadas.' };
}
