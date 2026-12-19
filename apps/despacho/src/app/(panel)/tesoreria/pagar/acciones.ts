'use server';
import { createHash } from 'node:crypto';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import type { Prioridad, TipoDocumentoCxp, TipoRetencion } from '@/lib/cxp';
import { mensajeError } from '@/lib/errores';

/**
 * ERP · E5a · acciones de cuentas por pagar. Las reglas (quién aprueba, retención validada, bancarización,
 * maní y estiba fuera, número repetido) viven en la base: 20280207000100_erp_e5a_cxp.sql.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de cuentas por pagar (20280207000100_erp_e5a_cxp.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/tesoreria/pagar');
  revalidatePath('/tesoreria/pagar/nuevo');
}

async function rpc(nombre: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(nombre, args);
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: ok };
}

export interface DatosDocumentoCxp {
  tercero_id: string; tipo: TipoDocumentoCxp; numero_proveedor: string | null; fecha: string; moneda: 'BOB' | 'USD'; monto: number;
  concepto_id: string; centro_id: string | null; descripcion: string | null; acuerdo: string | null; respaldo_ruta: string | null;
  retencion_tipo: TipoRetencion; retencion_vence: string | null; cuotas: { monto: number; vence: string; prioridad: Prioridad }[];
}

export type RespuestaCxp = { ok: true; mensaje: string; id: string; estado: string } | { ok: false; mensaje: string };

/** Huella del respaldo ya subido a «tesoreria/cxp/…» (calculada aquí sobre el archivo guardado). */
async function huella(ruta: string | null): Promise<{ ok: true; sha: string | null } | { ok: false; mensaje: string }> {
  if (!ruta) return { ok: true, sha: null };
  if (!/^cxp\/\d{4}\/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$/i.test(ruta)) return { ok: false, mensaje: 'El respaldo no es válido. Vuelva a adjuntarlo.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.storage.from('tesoreria').download(ruta);
  if (error || !data) return { ok: false, mensaje: 'No se pudo leer el respaldo subido. Vuelva a intentarlo.' };
  return { ok: true, sha: createHash('sha256').update(Buffer.from(await data.arrayBuffer())).digest('hex') };
}

const ESTADO_TEXTO: Record<string, string> = {
  aprobado: 'quedó aprobado: es deuda desde ya',
  por_aprobar: 'quedó por aprobar',
};

/** Registra (o corrige, si se pasa id) un documento por pagar. */
export async function guardarDocumentoCxp(datos: DatosDocumentoCxp, id: string | null = null): Promise<RespuestaCxp> {
  const h = await huella(datos.respaldo_ruta);
  if (!h.ok) return h;
  const supabase = await crearClienteServidor();
  const p_datos = { ...datos, respaldo_sha256: h.sha };
  let docId = id;
  if (id) {
    const { error } = await supabase.rpc('corregir_documento_cxp', { p_id: id, p_datos });
    if (error) return { ok: false, mensaje: mensaje(error) };
  } else {
    const { data, error } = await supabase.rpc('registrar_documento_cxp', { p_datos });
    if (error) {
      if (error.code === '23505') return { ok: false, mensaje: 'Ese respaldo o ese número de documento ya está registrado.' };
      return { ok: false, mensaje: mensaje(error) };
    }
    docId = data as string;
  }
  const { data: doc } = await supabase.from('cxp_documentos').select('numero, estado').eq('id', docId!).maybeSingle();
  const d = doc as { numero: string; estado: string } | null;
  refrescar();
  return {
    ok: true, id: docId!, estado: d?.estado ?? 'por_aprobar',
    mensaje: `${d?.numero ?? 'El documento'} ${ESTADO_TEXTO[d?.estado ?? 'por_aprobar'] ?? 'se guardó'}.`,
  };
}

export async function aprobarDocumentoCxp(id: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_documento_cxp', { p_id: id });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: data === 'aprobado' ? 'Aprobado: ya es deuda.' : 'Aprobación registrada: falta otra persona.' };
}

export async function observarDocumentoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('observar_documento_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Observado: vuelve a quien lo registró.');
}

export async function anularDocumentoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_documento_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Documento anulado.');
}

export async function reprogramarCuotaCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('reprogramar_cuota_cxp', { p_cuota: id, p_fecha: texto(f, 'fecha'), p_motivo: texto(f, 'motivo') ?? '' },
    'Fecha cambiada. El vencimiento del contrato se conserva.');
}

export async function prioridadCuotaCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('prioridad_cuota_cxp', { p_cuota: id, p_prioridad: texto(f, 'prioridad') ?? 'normal' }, 'Prioridad cambiada.');
}

export async function disputaDocumentoCxp(id: string, enDisputa: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('disputa_documento_cxp', { p_id: id, p_en_disputa: enDisputa, p_motivo: texto(f, 'motivo') ?? '' },
    enDisputa ? 'Marcado en disputa: no entra en la propuesta de pagos.' : 'Disputa cerrada.');
}

export async function guardarRetencionCxp(tipo: 'bienes' | 'servicios', _: Resultado | null, f: FormData): Promise<Resultado> {
  const num = (k: string) => {
    const v = texto(f, k);
    return v === null ? null : Number(v.replace(',', '.'));
  };
  return rpc('guardar_retencion_cxp', {
    p_datos: { tipo, validada: f.get('validada') === 'on', iue: num('iue'), it: num('it'), nota: texto(f, 'nota') },
  }, 'Retención guardada.');
}

// --- E5b · pagar lo elegido y anular un pago --------------------------------
export interface DatosPagoCxp {
  clave: string; cuenta_id: string; medio: string; fecha: string; referencia: string | null; nota: string | null;
  comprobante_ruta: string | null; cuotas: { cuota_id: string; monto: number }[];
}

export async function pagarCuotasCxp(datos: DatosPagoCxp): Promise<{ ok: true; mensaje: string } | { ok: false; mensaje: string }> {
  if (datos.comprobante_ruta && !/^cxp\/\d{4}\/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$/i.test(datos.comprobante_ruta)) {
    return { ok: false, mensaje: 'El comprobante no es válido. Vuelva a adjuntarlo.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('pagar_cuotas_cxp', { p_datos: datos });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
      return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de pagos (20280208000100_erp_e5b_pagos_cxp.sql).' };
    }
    return { ok: false, mensaje: mensajeError(error) };
  }
  const pagos = (data ?? []) as { numero: string; tercero: string; operacion_id: string | null }[];
  refrescar();
  revalidatePath('/tesoreria/pagar/pagos');
  revalidatePath('/tesoreria/revisar');
  const sinLibro = pagos.some((p) => !p.operacion_id);
  return {
    ok: true,
    mensaje: `${pagos.length === 1 ? 'Se registró el pago' : `Se registraron ${pagos.length} pagos`} (${pagos.map((p) => p.numero).join(', ')}). `
      + (sinLibro ? 'Con fecha hasta el corte: rebaja la deuda pero no entra al libro.' : 'Quedan «Por revisar» en el libro: otra persona los confirma al verlos en el banco o la caja.'),
  };
}

export async function anularPagoCxp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const r = await rpc('anular_pago_cxp', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Pago anulado: la deuda vuelve y el libro se corrige solo.');
  revalidatePath('/tesoreria/pagar/pagos');
  revalidatePath('/tesoreria/libro');
  return r;
}
