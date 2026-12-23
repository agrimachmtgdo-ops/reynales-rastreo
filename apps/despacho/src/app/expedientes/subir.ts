'use client';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { pedirRuta, registrarVersion } from './acciones';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

/** Un XML o un Excel puede llegar sin tipo desde el equipo: se deduce por la extensión; el servidor lo comprueba después. */
export const tipoDe = (a: File) => a.type || ({ xml: 'application/xml', xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', pdf: 'application/pdf' } as Record<string, string>)[a.name.split('.').pop()?.toLowerCase() ?? ''] || '';

/** Sube un archivo al depósito privado y lo registra como versión del documento. */
export async function subirVersion(p: { archivo: File; documento: string; expediente: string | null; variante: string; motivo: string }, decir: (t: string) => void): Promise<ResultadoFormulario> {
  const mime = tipoDe(p.archivo); const { ruta, error } = await pedirRuta(p.documento, mime);
  if (!ruta) return { ok: false, mensaje: error ?? 'No se admite ese archivo.' };
  decir('Subiendo…');
  const s = await crearClienteNavegador().storage.from('gd').upload(ruta, p.archivo, { contentType: mime, upsert: false });
  if (s.error) return { ok: false, mensaje: 'No se pudo subir el archivo. Revise la señal e intente de nuevo.' };
  decir('Comprobando…');
  return registrarVersion({ documento: p.documento, ruta, mime, nombre: p.archivo.name, variante: p.variante, motivo: p.motivo, expediente: p.expediente });
}
