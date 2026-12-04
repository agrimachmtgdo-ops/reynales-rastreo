'use server';
import { createClient } from '@supabase/supabase-js';
import type { HojaEmpaque } from '@/lib/empaque';
import type { Parametro } from '@/lib/calidad';
import { armarCoa, type AnalisisCoa, type DatosHojaCoa } from '@/lib/coa';
import { composicionCoa } from '@/lib/composicion';

export interface DocumentoCliente { id: string; clave: string; nombre: string; mime: string | null; asignacion_id: string | null; url: string | null }
export interface EntregaCliente {
  asignacion_id: string; placa: string; recibido_por: string; kg_recibidos: number; kg_despachados: number | null;
  novedad: string; sin_guia: boolean; registrada_en: string;
}
/** Lo que la base entrega de cada COA; el certificado se arma aquí con la misma lógica que el panel. */
type CoaCrudo = Omit<DatosHojaCoa, 'coa' | 'emitidoEn'> & { muestreo_tres_etapas: boolean | null; parametros: Parametro[]; analisis: AnalisisCoa[] };

export type RespuestaDocumentos =
  | { estado: 'ok'; documentos: DocumentoCliente[]; entregas: EntregaCliente[]; empaques: HojaEmpaque[]; coas: DatosHojaCoa[] }
  | { estado: 'pin_incorrecto'; restantes: number }
  | { estado: 'bloqueado'; hasta: string }
  | { estado: 'sin_pin' | 'no_disponible' };

/**
 * El cliente pide ver documentos con su PIN. La base valida el PIN (5 intentos) y abre un pase de 2 minutos
 * por archivo; aquí se firma cada archivo por 2 minutos SIN opción de descarga (se muestra en el visor).
 */
export async function verDocumentosCliente(token: string, pin: string): Promise<RespuestaDocumentos> {
  const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await supabase.rpc('seguimiento_documentos_publico', { p_token: token, p_pin: pin.trim() });
  if (error || !data) return { estado: 'no_disponible' };
  const r = data as { estado: string; documentos?: (Omit<DocumentoCliente, 'url'> & { ruta: string })[]; entregas?: EntregaCliente[]; empaques?: HojaEmpaque[]; coas?: CoaCrudo[]; restantes?: number; hasta?: string };
  if (r.estado === 'pin_incorrecto') return { estado: 'pin_incorrecto', restantes: r.restantes ?? 0 };
  if (r.estado === 'bloqueado') return { estado: 'bloqueado', hasta: r.hasta ?? '' };
  if (r.estado !== 'ok') return { estado: r.estado === 'sin_pin' ? 'sin_pin' : 'no_disponible' };
  const docs = r.documentos ?? [];
  const { data: firmadas } = docs.length
    ? await supabase.storage.from('documentos').createSignedUrls(docs.map((d) => d.ruta), 120)
    : { data: [] };
  return {
    estado: 'ok',
    entregas: r.entregas ?? [],
    empaques: r.empaques ?? [],
    // Solo llegan lotes liberados y con número: el certificado es válido.
    coas: (r.coas ?? []).map(({ muestreo_tres_etapas, parametros, analisis, ...c }) => ({
      ...c,
      emitidoEn: c.liberacion?.creado_en ?? null,
      exportador: c.exportador ?? {},
      coa: armarCoa({
        parametros: parametros ?? [], analisis: analisis ?? [], muestreoEtapas: Boolean(muestreo_tres_etapas), liberado: true, motivoLiberacion: c.liberacion?.motivo ?? null,
        composicion: composicionCoa(parametros ?? [], analisis ?? [], c.producto?.clase_tamano),
      }),
    })),
    // La ruta interna no sale al navegador; solo la dirección firmada y temporal.
    documentos: docs.map((d, i) => ({ id: d.id, clave: d.clave, nombre: d.nombre, mime: d.mime, asignacion_id: d.asignacion_id, url: firmadas?.[i]?.signedUrl ?? null })),
  };
}
