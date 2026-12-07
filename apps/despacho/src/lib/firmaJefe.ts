import 'server-only';
import { cookies } from 'next/headers';

/**
 * T2a: firma del jefe de turno vigente 30 minutos en este navegador, para envasar sin repetir el PIN.
 * La cookie solo la lee el servidor; la base guarda el hash y la ata al usuario y al jefe.
 */
export const COOKIE_FIRMA_JEFE = 'firma_jefe_planta';
export interface FirmaVigente { jefe: string; firma: string; vence: string }

/** Firma vigente guardada en este navegador, o null. */
export async function leerFirmaVigente(): Promise<FirmaVigente | null> {
  const c = (await cookies()).get(COOKIE_FIRMA_JEFE)?.value;
  if (!c) return null;
  try {
    const f = JSON.parse(c) as FirmaVigente;
    return f.jefe && f.firma && Date.parse(f.vence) > Date.now() ? f : null;
  } catch { return null; }
}
