import 'server-only';
import { createHash } from 'node:crypto';
import { headers } from 'next/headers';
import QRCode from 'qrcode';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { armarContrato, COLUMNAS_CONTRATO, nombreArchivoContrato, type Contrato, type EventoContrato, type PlantillaContrato } from '@/lib/contrato';
import { pdfContrato } from './ContratoPdf';

type Supabase = Awaited<ReturnType<typeof crearClienteServidor>>;

const sinMigracion = (m: string) => m.includes('Could not find') || m.includes('does not exist');

/** Plantilla de cláusulas: la vigente o, mientras no haya, el último borrador. */
export async function plantillaContrato(supabase: Supabase): Promise<PlantillaContrato | null> {
  const { data } = await supabase.from('plantillas_contrato').select('version, estado, clausulas').neq('estado', 'reemplazada').order('version', { ascending: false });
  const lista = (data ?? []) as PlantillaContrato[];
  return lista.find((p) => p.estado === 'vigente') ?? lista[0] ?? null;
}

/** Contrato vigente de una cotización (null si no hay o si falta la migración). */
export async function contratoVigente(cotizacion: string): Promise<Contrato | null> {
  const supabase = await crearClienteServidor();
  // Justo después de crear el contrato la lectura puede fallar por un instante: se reintenta dos veces.
  for (let intento = 0; intento < 3; intento++) {
    const { data, error } = await supabase.from('contratos').select(COLUMNAS_CONTRATO).eq('cotizacion_id', cotizacion).is('anulado_en', null).maybeSingle();
    if (!error) return (data as Contrato | null) ?? null;
    console.error('contratoVigente', error.message);
    await new Promise((r) => setTimeout(r, 400 * (intento + 1)));
  }
  return null;
}

/** Dirección pública de la verificación (la del panel que atiende el pedido). */
export async function urlVerificacion(codigo: string): Promise<string> {
  const h = await headers();
  const host = h.get('x-forwarded-host') ?? h.get('host') ?? 'reynales-rastreo-despacho.netlify.app';
  const protocolo = host.startsWith('localhost') ? 'http' : 'https';
  return `${protocolo}://${host}/v/${codigo}`;
}

export type ResultadoContrato =
  | { ok: true; contrato: Contrato; nuevo: boolean; firmaAutomatica: boolean; falta: string[] }
  | { ok: false; mensaje: string };

/**
 * W5a · Genera el contrato de una proforma aprobada (si no existe): arma el contenido, lo emite (la base calcula la huella
 * y aplica la firma automática de Reynales) y guarda el PDF. Si ya existe, lo devuelve.
 */
export async function asegurarContrato(cotizacion: string): Promise<ResultadoContrato> {
  const existente = await contratoVigente(cotizacion);
  if (existente) return { ok: true, contrato: existente, nuevo: false, firmaAutomatica: false, falta: [] };
  const datos = await cargarCotizacionImpresa(cotizacion);
  if (!datos) return { ok: false, mensaje: 'La cotización no existe o no tiene permiso para ver sus precios.' };
  if (datos.c.estado !== 'aprobada') return { ok: false, mensaje: 'El contrato se genera cuando el cliente aprueba la proforma.' };
  const supabase = await crearClienteServidor();
  const contenido = armarContrato(datos, await plantillaContrato(supabase));
  const { data, error } = await supabase.rpc('emitir_contrato', { p_cotizacion: cotizacion, p_contenido: contenido });
  if (error) {
    return { ok: false, mensaje: sinMigracion(error.message) ? 'Falta aplicar en Supabase la migración del contrato (W5a).' : error.message };
  }
  const r = data as { id: string; nuevo: boolean; firma_automatica?: boolean; falta?: string[] };
  const contrato = await contratoVigente(cotizacion);
  if (!contrato) return { ok: false, mensaje: 'El contrato se generó, pero no se pudo leer. Recargue la página.' };
  await guardarPdfContrato(contrato);
  return { ok: true, contrato: (await contratoVigente(cotizacion)) ?? contrato, nuevo: r.nuevo, firmaAutomatica: !!r.firma_automatica, falta: r.falta ?? [] };
}

/** Bytes del PDF del contrato con sus firmas y su constancia, tal como está ahora. */
export async function dibujarPdfContrato(contrato: Contrato): Promise<Buffer> {
  const supabase = await crearClienteServidor();
  const url = await urlVerificacion(contrato.codigo);
  const [{ data: eventos }, { data: firma }, qr] = await Promise.all([
    supabase.from('contrato_eventos').select('id, tipo, detalle, en').eq('contrato_id', contrato.id).order('en'),
    contrato.firma_reynales_en ? supabase.rpc('imagen_firma_contrato', { p_contrato: contrato.id }) : Promise.resolve({ data: null }),
    QRCode.toDataURL(url, { width: 240, margin: 0, errorCorrectionLevel: 'M' }),
  ]);
  return pdfContrato({
    contrato,
    eventos: (eventos ?? []) as EventoContrato[],
    firmaReynales: typeof firma === 'string' && firma ? firma.replace(/\s+/g, '') : null,
    qr,
    urlVerificacion: url,
  });
}

/**
 * Guarda una copia del PDF cuando el contrato cambió de estado (emitido, firmado por Reynales…).
 * Quien no puede subir documentos de ese cliente (gerencia) no guarda: el PDF se le entrega igual al abrirlo.
 */
export async function guardarPdfContrato(contrato: Contrato): Promise<{ ok: boolean; pdf?: Buffer; mensaje?: string }> {
  let pdf: Buffer;
  try {
    pdf = await dibujarPdfContrato(contrato);
  } catch (e) {
    console.error('PDF del contrato', contrato.id, e);
    return { ok: false, mensaje: 'No se pudo armar el PDF del contrato. Vuelva a intentarlo.' };
  }
  if (contrato.pdf_ruta && contrato.pdf_estado === contrato.estado) return { ok: true, pdf };
  const supabase = await crearClienteServidor();
  const ruta = `cotizaciones/${contrato.cotizacion_id}/${nombreArchivoContrato(contrato.numero).replace(/\s+/g, '-').replace(/\.pdf$/, '')}-${contrato.estado}-${Date.now().toString(36)}.pdf`;
  const { error: e1 } = await supabase.storage.from('comercial').upload(ruta, pdf, { contentType: 'application/pdf', upsert: false });
  if (e1) return { ok: false, pdf, mensaje: 'No se pudo guardar la copia del PDF.' };
  const { error } = await supabase.rpc('registrar_pdf_contrato', {
    p_contrato: contrato.id, p_ruta: ruta, p_sha256: createHash('sha256').update(pdf).digest('hex'), p_bytes: pdf.length,
  });
  if (error) return { ok: false, pdf, mensaje: error.message };
  return { ok: true, pdf };
}
