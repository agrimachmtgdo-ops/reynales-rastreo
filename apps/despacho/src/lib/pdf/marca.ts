import 'server-only';
import { empresaPublica } from '../empresa';
import { LOGO_SITIO } from '../empresaDatos';
import { LOGO_PNG } from './logo';

/** Nombre, razón social y logo de la empresa para los PDF (Fase 0 B). */
export type MarcaPdf = { nombre: string; razonSocial: string; logo: string | null };

/**
 * El logo del sitio va incrustado (no depende de archivos públicos en el servidor). Un logo subido desde
 * Configuración se descarga y se incrusta; si no se puede (sin internet o el archivo no existe), el PDF sale sin logo.
 */
export async function marcaPdf(): Promise<MarcaPdf> {
  const e = await empresaPublica();
  return { nombre: e.nombre_corto, razonSocial: e.razon_social, logo: await logoIncrustado(e.logo_url) };
}

async function logoIncrustado(url: string | null): Promise<string | null> {
  if (!url) return null;
  if (url === LOGO_SITIO) return LOGO_PNG;
  if (!url.startsWith('https://')) return null;
  try {
    const r = await fetch(url, { next: { revalidate: 3600 }, signal: AbortSignal.timeout(4000) });
    const tipo = (r.headers.get('content-type') ?? '').split(';')[0]?.trim() ?? '';
    if (!r.ok || !['image/png', 'image/jpeg'].includes(tipo)) return null;
    return `data:${tipo};base64,${Buffer.from(await r.arrayBuffer()).toString('base64')}`;
  } catch {
    return null;
  }
}
