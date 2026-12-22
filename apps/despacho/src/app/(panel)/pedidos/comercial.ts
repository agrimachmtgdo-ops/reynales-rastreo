'use server';
import { createHash } from 'node:crypto';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerNumero } from '@/lib/numeros';
import { DOCUMENTOS_MODO, esTipoDocumento, SALDO_DESDE, SALDO_VENCE, MEDIOS_PAGO_COMERCIAL, SEGUROS, TERMINOS_PAGO } from '@/lib/comercial';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Flujo comercial V0 · condiciones y documentos del pedido (solo administrador y comercial del cliente). */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** Acepta «395», «395,50», «1.395» o «1.395,50» (punto de miles, coma decimal). */
const numero = (v: string | null): number | null => {
  const n = leerNumero(v);
  return n != null && Number.isFinite(n) ? n : null;
};

function mensajeComercial(m: string): string {
  if (m.includes('Could not find') || m.includes('does not exist')) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
  return mensajeError(m);
}

export async function guardarCondiciones(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const precio = numero(texto(f, 'precio_t'));
  const terminos = texto(f, 'terminos_pago');
  const medio = texto(f, 'medio_pago');
  const seguro = texto(f, 'seguro');
  if (!precio || precio <= 0) return { ok: false, mensaje: 'Anote el precio por tonelada.', campo: 'precio_t', errorCampo: 'Dato obligatorio.' };
  if (!TERMINOS_PAGO.some((t) => t.id === terminos)) return { ok: false, mensaje: 'Elija los términos de pago.', campo: 'terminos_pago', errorCampo: 'Dato obligatorio.' };
  if (!MEDIOS_PAGO_COMERCIAL.some((m) => m.id === medio)) return { ok: false, mensaje: 'Elija el medio de pago.', campo: 'medio_pago', errorCampo: 'Dato obligatorio.' };
  if (seguro && !SEGUROS.some((s) => s.id === seguro)) return { ok: false, mensaje: 'Elija quién paga el seguro.', campo: 'seguro' };
  // F3 · Plazo y medio del anticipo: solo si se eligió «hasta cuándo» (vacío = como antes).
  const antVence = texto(f, 'anticipo_vence');
  const anticipo = antVence && terminos === 'anticipo_y_saldo'
    ? {
      anticipo_vence: antVence,
      anticipo_plazo_dias: antVence === 'dias_desde' ? numero(texto(f, 'anticipo_plazo_dias')) : null,
      anticipo_desde: antVence === 'dias_desde' ? texto(f, 'anticipo_desde') : null,
      anticipo_fecha: antVence === 'fecha' ? texto(f, 'anticipo_fecha') : null,
      anticipo_medio: texto(f, 'anticipo_medio'),
      saldo_medio: texto(f, 'saldo_medio'),
    }
    : terminos === 'anticipo_y_saldo' ? {} : { anticipo_vence: null }; // otros términos: se vacía
  // F1 · ¿Cuándo paga el saldo? Vacío = como antes (se lee por los días); si se elige, va a la base con sus datos.
  const vence = texto(f, 'saldo_vence');
  if (vence && !SALDO_VENCE.some((o) => o.id === vence)) return { ok: false, mensaje: 'Elija cuándo se paga el saldo.', campo: 'saldo_vence' };
  const desde = texto(f, 'saldo_desde');
  if (desde && !SALDO_DESDE.some((o) => o.id === desde)) return { ok: false, mensaje: 'Elija desde cuándo corren los días del saldo.', campo: 'saldo_desde' };
  const conSaldo = terminos === 'anticipo_y_saldo' || terminos === 'credito';
  const saldo = vence && conSaldo
    ? {
      saldo_vence: vence,
      saldo_dias: vence === 'antes_embarque' ? 0 : vence === 'dias_desde' ? numero(texto(f, 'saldo_dias')) : null,
      saldo_desde: vence === 'dias_desde' ? desde : null,
      saldo_fecha: vence === 'fecha' ? texto(f, 'saldo_fecha') : null,
    }
    : { saldo_dias: numero(texto(f, 'saldo_dias')) };
  // F2 · Cómo recibe el cliente los documentos (la base lo exige cuando se paga contra documentos).
  const docs = texto(f, 'documentos_modo');
  if (docs && !DOCUMENTOS_MODO.some((m) => m.id === docs)) return { ok: false, mensaje: 'Elija cómo recibe los documentos.', campo: 'documentos_modo' };
  // F4 · Carta de crédito como forma de pago: sus datos (la base los exige); con otros términos se vacían.
  const lc = terminos === 'carta_credito'
    ? {
      lc_plazo: texto(f, 'lc_plazo'), lc_dias: texto(f, 'lc_plazo') === 'dias' ? numero(texto(f, 'lc_dias')) : null,
      lc_banco_emisor: texto(f, 'lc_banco_emisor'), lc_banco_confirmador: texto(f, 'lc_banco_confirmador'), lc_apertura_hasta: texto(f, 'lc_apertura_hasta'),
    }
    : { lc_plazo: null };
  if (terminos === 'carta_credito' && !lc.lc_plazo) return { ok: false, mensaje: 'Elija si la carta de crédito es a la vista o a días.', campo: 'lc_plazo', errorCampo: 'Dato obligatorio.' };
  const datos = {
    precio_t: precio,
    moneda: texto(f, 'moneda') === 'BOB' ? 'BOB' : 'USD',
    tipo_cambio: numero(texto(f, 'tipo_cambio')),
    terminos_pago: terminos,
    anticipo_pct: numero(texto(f, 'anticipo_pct')),
    ...anticipo,
    ...saldo,
    ...(docs ? { documentos_modo: docs } : {}),
    ...lc,
    medio_pago: terminos === 'carta_credito' ? 'carta_credito' : medio,
    seguro: seguro ?? 'comprador',
    tolerancia_pct: numero(texto(f, 'tolerancia_pct')),
    nota: texto(f, 'nota'),
  };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_condiciones_pedido', { p_pedido: pedido, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeComercial(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  return { ok: true, mensaje: 'Condiciones comerciales guardadas.' };
}

export interface DatosDocumentoComercial { tipo: string; descripcion: string | null; ruta: string; mime: string }

/**
 * Registra un documento ya subido al almacenamiento «comercial». La huella SHA-256 se calcula aquí, en el
 * servidor, sobre el archivo tal como quedó guardado (no sobre lo que diga el navegador).
 */
export async function registrarDocumentoComercial(pedido: string, d: DatosDocumentoComercial): Promise<{ ok: boolean; mensaje: string }> {
  if (!esTipoDocumento(d.tipo)) return { ok: false, mensaje: 'Elija qué documento es.' };
  if (!d.ruta.startsWith(`pedidos/${pedido}/`)) return { ok: false, mensaje: 'La ruta del archivo no corresponde a este pedido.' };
  const supabase = await crearClienteServidor();
  const { data: archivo, error: e1 } = await supabase.storage.from('comercial').download(d.ruta);
  if (e1 || !archivo) return { ok: false, mensaje: 'No se pudo leer el archivo subido. Vuelva a intentarlo.' };
  const bytes = Buffer.from(await archivo.arrayBuffer());
  const sha256 = createHash('sha256').update(bytes).digest('hex');
  const { error } = await supabase.rpc('registrar_documento_comercial', {
    p_pedido: pedido, p_tipo: d.tipo, p_descripcion: d.descripcion, p_ruta: d.ruta, p_sha256: sha256, p_bytes: bytes.length, p_mime: d.mime,
  });
  if (error) return { ok: false, mensaje: mensajeComercial(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  return { ok: true, mensaje: 'Documento guardado con su huella.' };
}

export async function anularDocumentoComercial(pedido: string, documento: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_documento_comercial', { p_id: documento, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeComercial(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  return { ok: true, mensaje: 'Documento anulado. Queda en el historial.' };
}
