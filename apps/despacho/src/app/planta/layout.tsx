import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import MarcoPanel from '@/componentes/MarcoPanel';
import ColaPlanta from './ColaPlanta';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';
import './turnoPlanta.css';

export async function generateMetadata(): Promise<Metadata> {
  return { title: tituloPagina(await empresaPublica(), 'Turnos') };
}

/**
 * Registro de turnos de cada línea, dentro del panel (diseño Subframe «Registro de turnos - v2»):
 * menú lateral en la computadora y barra inferior en el celular. La usan la cuenta «planta»
 * (solo ve Turnos), producción y el administrador.
 */
export default async function LayoutPlanta({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims) redirect('/login');
  const [{ data: perfil }, { data: permisos }, { data: sede }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', data.claims.sub).maybeSingle(),
    consultarPermisosYModulos(supabase),
    supabase.from('empresa').select('ciudad').maybeSingle(),
  ]);
  if (!perfil?.activo || !permisos.operaPlanta) redirect('/');
  return (
    <MarcoPanel nombre={perfil.nombre ?? data.claims.email ?? ''} permisos={permisos} planta={(sede as { ciudad: string | null } | null)?.ciudad} tactil arriba={<ColaPlanta cuenta={{ id: data.claims.sub, nombre: perfil.nombre ?? '', planta: (sede as { ciudad: string | null } | null)?.ciudad }} />}>
      <div className="tn-pagina">{children}</div>
    </MarcoPanel>
  );
}
