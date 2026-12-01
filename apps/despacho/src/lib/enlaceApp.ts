import 'server-only';
import { createClient } from '@supabase/supabase-js';

export interface EnlaceApp {
  /** Enlace de la última APK (https) o null si aún no se cargó. */
  enlace: string | null;
  actualizadoEn: string | null;
}

/**
 * Enlace de descarga de la app de choferes. Lo guarda el administrador en Usuarios → App de choferes
 * (migración 20270117000100). Si la migración aún no está aplicada, usa NEXT_PUBLIC_ENLACE_APP_CHOFER.
 */
export async function obtenerEnlaceApp(): Promise<EnlaceApp> {
  const respaldo = process.env.NEXT_PUBLIC_ENLACE_APP_CHOFER?.trim() || null;
  try {
    const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await supabase.rpc('enlace_app_chofer');
    const fila = (Array.isArray(data) ? data[0] : data) as { enlace: string | null; actualizado_en: string | null } | null;
    if (error || !fila?.enlace) return { enlace: respaldo, actualizadoEn: null };
    return { enlace: fila.enlace, actualizadoEn: fila.actualizado_en };
  } catch {
    return { enlace: respaldo, actualizadoEn: null };
  }
}
