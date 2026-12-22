import { detalleError } from '@/lib/errores';
import 'server-only';
import { createHash } from 'node:crypto';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { nombreArchivoProforma } from '@/lib/proformaArchivo';
import { pdfProforma } from './ProformaPdf';

export type ResultadoPdf =
  | { ok: true; documento: string; nuevo: boolean }
  | { ok: false; mensaje: string; pdf?: Buffer; nombre?: string };

/** Copia fija vigente de la proforma de una cotización (null si todavía no se generó). */
export async function proformaEmitida(cotizacion: string): Promise<{ id: string; ruta: string; bytes: number; subido_en: string } | null> {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('documentos_comerciales').select('id, ruta, bytes, subido_en')
    .eq('cotizacion_id', cotizacion).eq('tipo', 'proforma_emitida').is('anulado_en', null).maybeSingle();
  return (data as { id: string; ruta: string; bytes: number; subido_en: string } | null) ?? null;
}

/**
 * W4a · Genera el PDF de la proforma (con las fichas técnicas) y guarda la copia fija en los documentos de la cotización.
 * Si ya existe, no hace nada. Quien no puede subir documentos de ese cliente (por ejemplo gerencia) recibe el PDF
 * en memoria para descargarlo, sin guardarlo: lo guardará el comercial o el administrador.
 */
export async function asegurarProformaPdf(cotizacion: string): Promise<ResultadoPdf> {
  const existente = await proformaEmitida(cotizacion);
  if (existente) return { ok: true, documento: existente.id, nuevo: false };
  const datos = await cargarCotizacionImpresa(cotizacion);
  if (!datos) return { ok: false, mensaje: 'La cotización no existe o no tiene permiso para ver sus precios.' };
  const { c } = datos;
  if (!c.emitida_en || c.numero == null || ['borrador', 'pendiente_aprobacion'].includes(c.estado)) {
    return { ok: false, mensaje: 'La cotización todavía no se emitió: el PDF se genera al emitirla.' };
  }
  let pdf: Buffer;
  try {
    pdf = await pdfProforma(datos);
  } catch (e) {
    console.error('PDF de la proforma', cotizacion, e);
    return { ok: false, mensaje: 'No se pudo armar el PDF de la proforma. Vuelva a intentarlo.' };
  }
  const nombre = nombreArchivoProforma(c);
  const supabase = await crearClienteServidor();
  const { data: puede } = await supabase.rpc('puede_editar_pedidos', { p_cliente: c.cliente_id });
  if (!puede) return { ok: false, mensaje: 'Solo el comercial del cliente o el administrador guardan la copia fija.', pdf, nombre };

  const ruta = `cotizaciones/${cotizacion}/${nombre.replace(/\.pdf$/, '')}-${Date.now().toString(36)}.pdf`;
  const { error: e1 } = await supabase.storage.from('comercial').upload(ruta, pdf, { contentType: 'application/pdf', upsert: false });
  if (e1) {
    console.error('Subir PDF de la proforma', cotizacion, e1.message);
    return { ok: false, mensaje: 'No se pudo guardar el PDF. Vuelva a intentarlo.', pdf, nombre };
  }
  const { data, error } = await supabase.rpc('registrar_proforma_emitida', {
    p_cotizacion: cotizacion, p_ruta: ruta, p_sha256: createHash('sha256').update(pdf).digest('hex'), p_bytes: pdf.length,
  });
  if (error) {
    console.error('Registrar PDF de la proforma', cotizacion, error.message);
    const otra = await proformaEmitida(cotizacion); // otra persona la generó al mismo tiempo
    if (otra) return { ok: true, documento: otra.id, nuevo: false };
    return {
      ok: false,
      mensaje: error.message.includes('Could not find') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error),
      pdf, nombre,
    };
  }
  return { ok: true, documento: data as string, nuevo: true };
}
