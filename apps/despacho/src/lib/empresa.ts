import 'server-only';
import { cache } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { normalizarEmpresa, normalizarEmpresaPublica, respaldoEmpresa, type Empresa, type EmpresaLeida, type EmpresaPublica } from './empresaDatos';

/** Etiqueta de la caché de Next: guardar los datos de la empresa la renueva al instante. */
export const ETIQUETA_EMPRESA = 'empresa';

/**
 * Respaldo opcional del sitio (Netlify) si la base no responde o aún no tiene la tabla «empresa»:
 * NEXT_PUBLIC_EMPRESA_NOMBRE, NEXT_PUBLIC_EMPRESA_RAZON_SOCIAL y NEXT_PUBLIC_EMPRESA_LOGO (/logo.png o logo-….png).
 * Sin ellas el respaldo dice «Panel», sin logo.
 */
export function respaldoDelSitio(): EmpresaPublica {
  return respaldoEmpresa({
    nombre: process.env.NEXT_PUBLIC_EMPRESA_NOMBRE,
    razonSocial: process.env.NEXT_PUBLIC_EMPRESA_RAZON_SOCIAL,
    logo: process.env.NEXT_PUBLIC_EMPRESA_LOGO,
    supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL,
  });
}

/**
 * Nombre corto, razón social y logo, sin sesión (función pública empresa_publica). Sirve para lo que se arma antes
 * de iniciar sesión: títulos, manifest, login, firma y verificación de contratos y seguimiento.
 * Se guarda 5 minutos en la caché de Next (y se renueva al guardar en Configuración). Si la base no responde en
 * 4 segundos (por ejemplo al compilar sin internet), usa el respaldo y lo indica con respaldo: true; quien guarda
 * una copia fija de un documento (proforma, contrato) no la guarda con esos datos (ver pdf/marca.ts).
 */
export const empresaPublica = cache(async (): Promise<EmpresaLeida> => {
  const respaldo = respaldoDelSitio();
  const conRespaldo: EmpresaLeida = { ...respaldo, respaldo: true };
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const clave = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !clave) return conRespaldo;
  try {
    const r = await fetch(`${url}/rest/v1/rpc/empresa_publica`, {
      headers: { apikey: clave, Authorization: `Bearer ${clave}`, Accept: 'application/json' },
      next: { revalidate: 300, tags: [ETIQUETA_EMPRESA] },
      signal: AbortSignal.timeout(4000),
    });
    if (!r.ok) return conRespaldo;
    const datos: unknown = await r.json();
    if (!datos || typeof datos !== 'object' || typeof (datos as Record<string, unknown>).nombre_corto !== 'string') return conRespaldo;
    return { ...normalizarEmpresaPublica(datos, respaldo, url), respaldo: false };
  } catch {
    return conRespaldo;
  }
});

/** La fila completa (NIT, dirección, país…) con la sesión del usuario. Si no se puede leer, los datos públicos. */
export async function empresaCompleta(supabase: SupabaseClient): Promise<Empresa> {
  const e = await empresaPublica();
  const publica: EmpresaPublica = { nombre_corto: e.nombre_corto, razon_social: e.razon_social, logo_url: e.logo_url };
  const { data } = await supabase.from('empresa').select('*').maybeSingle();
  return data ? normalizarEmpresa(data, publica, process.env.NEXT_PUBLIC_SUPABASE_URL) : normalizarEmpresa({}, publica);
}
