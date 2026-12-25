import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import MarcoPanel from '@/componentes/MarcoPanel';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';
import './porteria.css';

export async function generateMetadata(): Promise<Metadata> {
  return { title: tituloPagina(await empresaPublica(), 'Portería') };
}

/**
 * Portería (caso 6273PFK, entrega 2): el guardia marca la entrada y la salida de los camiones y ve en un semáforo si
 * pueden salir. Fuera del grupo (panel) para que la cuenta del guardia, que solo ve esta pantalla, no rebote.
 */
export default async function LayoutPorteria({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims) redirect('/login');
  const [{ data: perfil }, { data: permisos }, { data: sede }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', data.claims.sub).maybeSingle(),
    consultarPermisosYModulos(supabase),
    supabase.from('empresa').select('ciudad').maybeSingle(),
  ]);
  if (!perfil?.activo || !permisos.usaPorteria) redirect('/');
  return (
    <MarcoPanel nombre={perfil.nombre ?? data.claims.email ?? ''} permisos={permisos} planta={(sede as { ciudad: string | null } | null)?.ciudad} tactil>
      <div className="pt-pagina">{children}</div>
    </MarcoPanel>
  );
}
