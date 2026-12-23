import { detalleError, mensajeError } from '@/lib/errores';
import 'server-only';
import { createHash } from 'node:crypto';
import { headers } from 'next/headers';
import QRCode from 'qrcode';
import { createClient } from '@supabase/supabase-js';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import {
  armarContrato, COLUMNAS_CONTRATO, COLUMNAS_CONTRATO_W5B, nombreArchivoContrato,
  type Contrato, type EventoContrato, type PlantillaContrato,
} from '@/lib/contrato';
import { pdfContrato } from './ContratoPdf';

type Supabase = Awaited<ReturnType<typeof crearClienteServidor>>;

const sinMigracion = (m: string) => m.includes('Could not find') || m.includes('does not exist');

/**
 * Next junta en una sola las lecturas GET iguales dentro de una misma página: después de emitir, la segunda lectura
 * devolvía el resultado viejo («no se pudo leer»). Con una señal propia cada lectura va de verdad a la base.
 */
const fresca = () => new AbortController().signal;

/** Plantilla de cláusulas: la vigente o, mientras no haya, el último borrador. */
export async function plantillaContrato(supabase: Supabase): Promise<PlantillaContrato | null> {
  const { data } = await supabase.from('plantillas_contrato').select('version, estado, clausulas').neq('estado', 'reemplazada').order('version', { ascending: false });
  const lista = (data ?? []) as PlantillaContrato[];
  return lista.find((p) => p.estado === 'vigente') ?? lista[0] ?? null;
}

/** Contrato vigente de una cotización (null si no hay o si falta la migración). */
export async function contratoVigente(cotizacion: string): Promise<Contrato | null> {
  const supabase = await crearClienteServidor();
  for (const columnas of [COLUMNAS_CONTRATO_W5B, COLUMNAS_CONTRATO]) {
    const { data, error } = await supabase.from('contratos').select(columnas).eq('cotizacion_id', cotizacion).is('anulado_en', null)
      .abortSignal(fresca()).maybeSingle();
    if (!error) return (data as Contrato | null) ?? null;
    if (!sinMigracion(error.message)) {
      console.error('contratoVigente', error.message);
      return null;
    }
  }
  return null;
}

/** Dirección del panel que atiende el pedido (para el QR y los enlaces). */
async function basePanel(): Promise<string> {
  const h = await headers();
  const host = h.get('x-forwarded-host') ?? h.get('host') ?? 'reynales-rastreo-despacho.netlify.app';
  const protocolo = host.startsWith('localhost') ? 'http' : 'https';
  return `${protocolo}://${host}`;
}

/** Dirección pública de la verificación. */
export async function urlVerificacion(codigo: string): Promise<string> {
  return `${await basePanel()}/v/${codigo}`;
}

export type ResultadoContrato =
  | { ok: true; contrato: Contrato; nuevo: boolean; firmaAutomatica: boolean; falta: string[] }
  | { ok: false; mensaje: string };

/**
 * W5a · Genera el contrato de una proforma aprobada (si no existe): arma el contenido y lo emite (la base calcula la huella
 * y aplica la firma automática de Reynales). Si ya existe, lo devuelve. La copia en PDF la guarda la ficha al mostrarse
 * (GuardarCopiaContrato), fuera del dibujo de la página.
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
    return { ok: false, mensaje: sinMigracion(error.message) ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error) };
  }
  const r = data as { id: string; nuevo: boolean; firma_automatica?: boolean; falta?: string[] };
  const contrato = await contratoVigente(cotizacion);
  if (!contrato) return { ok: false, mensaje: 'El contrato se generó, pero no se pudo leer. Recargue la página.' };
  return { ok: true, contrato, nuevo: r.nuevo, firmaAutomatica: !!r.firma_automatica, falta: r.falta ?? [] };
}

interface DatosDibujo {
  contrato: Contrato;
  eventos: EventoContrato[];
  firmaReynales: string | null;
  firmaCliente: string | null;
  base: string;
}

const limpiar = (b64: unknown) => (typeof b64 === 'string' && b64 ? b64.replace(/\s+/g, '') : null);

async function dibujar(d: DatosDibujo): Promise<Buffer> {
  const url = `${d.base}/v/${d.contrato.codigo}`;
  const qr = await QRCode.toDataURL(url, { width: 240, margin: 0, errorCorrectionLevel: 'M' });
  return pdfContrato({ contrato: d.contrato, eventos: d.eventos, firmaReynales: d.firmaReynales, firmaCliente: d.firmaCliente, qr, urlVerificacion: url });
}

/** Bytes del PDF del contrato con sus firmas y su constancia, tal como está ahora (panel, con la sesión). */
export async function dibujarPdfContrato(contrato: Contrato): Promise<Buffer> {
  const supabase = await crearClienteServidor();
  const [{ data: eventos }, { data: firma }, { data: firmaCliente }] = await Promise.all([
    supabase.from('contrato_eventos').select('id, tipo, detalle, en').eq('contrato_id', contrato.id).order('en').abortSignal(fresca()),
    contrato.firma_reynales_en ? supabase.rpc('imagen_firma_contrato', { p_contrato: contrato.id }) : Promise.resolve({ data: null }),
    contrato.firma_cliente_modo === 'celular' ? supabase.rpc('imagen_firma_cliente', { p_contrato: contrato.id }) : Promise.resolve({ data: null }),
  ]);
  return dibujar({
    contrato, eventos: (eventos ?? []) as EventoContrato[], firmaReynales: limpiar(firma), firmaCliente: limpiar(firmaCliente), base: await basePanel(),
  });
}

/**
 * W5b · PDF desde el enlace del cliente (página pública /f/<enlace>/pdf, y lo que descarga WhatsApp para la copia final).
 * Usa la clave pública: la base solo responde con un enlace vigente (o firmado hace menos de 90 días).
 */
export async function pdfContratoPorEnlace(token: string): Promise<{ pdf: Buffer; contrato: Contrato } | null> {
  const anonimo = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await anonimo.rpc('contrato_pdf_por_enlace', { p_token: token });
  if (error || !data) return null;
  const d = data as { contrato: Contrato; eventos: EventoContrato[]; firma_reynales: string | null; firma_cliente: string | null };
  const pdf = await dibujar({
    contrato: d.contrato, eventos: d.eventos ?? [], firmaReynales: limpiar(d.firma_reynales), firmaCliente: limpiar(d.firma_cliente),
    base: await basePanel(),
  });
  return { pdf, contrato: d.contrato };
}

/**
 * Guarda una copia del PDF cuando el contrato cambió de estado (emitido, firmado por Reynales, firmado por el cliente…).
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
  if (e1) {
    console.error('Copia del contrato', contrato.id, e1.message);
    return { ok: false, pdf, mensaje: 'No se pudo guardar la copia del PDF.' };
  }
  const { error } = await supabase.rpc('registrar_pdf_contrato', {
    p_contrato: contrato.id, p_ruta: ruta, p_sha256: createHash('sha256').update(pdf).digest('hex'), p_bytes: pdf.length,
  });
  if (error) return { ok: false, pdf, mensaje: mensajeError(error) };
  return { ok: true, pdf };
}
