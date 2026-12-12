import 'server-only';
import { cache } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { normalizarEmpresa, normalizarEmpresaPublica, respaldoEmpresa, type Empresa, type EmpresaPublica } from './empresaDatos';

/** Etiqueta de la caché de Next: guardar los datos de la empresa la renueva al instante. */
export const ETIQUETA_EMPRESA = 'empresa';

/**
 * Respaldo opcional del sitio (Netlify) si la base no responde o aún no tiene la tabla «empresa». En la base actual
 * no hace falta definir nada: los datos salen de la base.
 */
export function respaldoDelSitio(): EmpresaPublica {
  return respaldoEmpresa({
    nombre: process.env.NEXT_PUBLIC_EMPRESA_NOMBRE,
    razonSocial: process.env.NEXT_PUBLIC_EMPRESA_RAZON_SOCIAL,
    logo: process.env.NEXT_PUBLIC_EMPRESA_LOGO,
  });
}

/**
 * Nombre corto, razón social y logo, sin sesión (función pública empresa_publica). Sirve para lo que se arma antes
 * de iniciar sesión: títulos, manifest, login, firma y verificación de contratos, seguimiento y la app del chofer.
 * Se guarda 5 minutos en la caché de Next (y se renueva al guardar en Configuración). Si la base no responde en
 * 4 segundos (por ejemplo al compilar sin internet), usa el respaldo y la página se vuelve a armar después.
 */
export const empresaPublica = cache(async (): Promise<EmpresaPublica> => {
  const respaldo = respaldoDelSitio();
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const clave = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !clave) return respaldo;
  try {
    const r = await fetch(`${url}/rest/v1/rpc/empresa_publica`, {
      headers: { apikey: clave, Authorization: `Bearer ${clave}`, Accept: 'application/json' },
      next: { revalidate: 300, tags: [ETIQUETA_EMPRESA] },
      signal: AbortSignal.timeout(4000),
    });
    if (!r.ok) return respaldo;
    const datos: unknown = await r.json();
    return datos ? normalizarEmpresaPublica(datos, respaldo) : respaldo;
  } catch {
    return respaldo;
  }
});

/** La fila completa (NIT, dirección, país…) con la sesión del usuario. Si no se puede leer, los datos públicos. */
export async function empresaCompleta(supabase: SupabaseClient): Promise<Empresa> {
  const publica = await empresaPublica();
  const { data } = await supabase.from('empresa').select('*').maybeSingle();
  return normalizarEmpresa(data ?? publica, publica);
}
