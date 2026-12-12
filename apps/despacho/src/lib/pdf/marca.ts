import 'server-only';
import { empresaPublica } from '../empresa';
import { LOGO_SITIO, motivoSinCopiaFija } from '../empresaDatos';
import { LOGO_PNG } from './logo';

/** Nombre, razón social y logo de la empresa para los PDF (Fase 0 B). */
export type MarcaPdf = { nombre: string; razonSocial: string; logo: string | null };

/** Los datos de la empresa no están listos para una copia fija: no se guarda y el usuario vuelve a intentarlo. */
export class MarcaNoDisponible extends Error {}

/**
 * El logo del sitio va incrustado (no depende de archivos públicos en el servidor). Un logo subido desde
 * Configuración se descarga y se incrusta.
 * - Para PDF que se descargan y se vuelven a armar cada vez (despachos, alarmas, kárdex…): si la base no responde o el
 *   logo no se puede descargar, el PDF sale con el respaldo o sin logo.
 * - Para copias fijas con huella (proforma y contrato: { copiaFija: true }): en esos casos lanza MarcaNoDisponible, así
 *   no se guarda una copia con «Panel» o sin logo, y la pantalla muestra «Vuelva a intentarlo».
 */
export async function marcaPdf(opciones: { copiaFija?: boolean } = {}): Promise<MarcaPdf> {
  const e = await empresaPublica();
  const logo = await logoIncrustado(e.logo_url);
  if (opciones.copiaFija) {
    const motivo = motivoSinCopiaFija(e, logo);
    if (motivo) throw new MarcaNoDisponible(motivo);
  }
  return { nombre: e.nombre_corto, razonSocial: e.razon_social, logo };
}

async function logoIncrustado(url: string | null): Promise<string | null> {
  if (!url) return null;
  if (url === LOGO_SITIO) return LOGO_PNG;
  if (!url.startsWith('https://') && !url.startsWith('http://localhost') && !url.startsWith('http://127.0.0.1')) return null;
  try {
    const r = await fetch(url, { next: { revalidate: 3600 }, signal: AbortSignal.timeout(4000) });
    const tipo = (r.headers.get('content-type') ?? '').split(';')[0]?.trim() ?? '';
    if (!r.ok || !['image/png', 'image/jpeg'].includes(tipo)) return null;
    return `data:${tipo};base64,${Buffer.from(await r.arrayBuffer()).toString('base64')}`;
  } catch {
    return null;
  }
}
