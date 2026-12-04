import type { Metadata } from 'next';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import ColaPlanta from './ColaPlanta';

export const metadata: Metadata = { title: 'Planta · Industrias Reynales' };

/**
 * Sección de la tableta de cada línea (diseño Subframe «Turno en tableta - v1»): botones grandes,
 * sin menú del panel. La usan la cuenta «planta», producción y el administrador.
 */
export default async function LayoutPlanta({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims) redirect('/login');
  const [{ data: perfil }, { data: permisos }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', data.claims.sub).maybeSingle(),
    consultarPermisos(supabase),
  ]);
  if (!perfil?.activo || !permisos.operaPlanta) redirect('/');
  return (
    <div className="pl-app">
      <header className="pl-barra">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/logo.png" alt="Industrias Reynales" />
        <Link href="/planta" className="pl-barra-titulo">Turnos de planta</Link>
        <ColaPlanta />
        <span className="pl-barra-usuario">{perfil.nombre}</span>
        {!permisos.soloPlanta && <Link href="/produccion/turnos" className="boton secundario boton-chico">Ir al panel</Link>}
        <form action="/auth/salir" method="post"><button className="boton secundario boton-chico">Salir</button></form>
      </header>
      <main className="pl-contenido">{children}</main>
    </div>
  );
}
