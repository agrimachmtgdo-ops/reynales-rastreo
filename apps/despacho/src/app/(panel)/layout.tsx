import Navegacion from '@/componentes/Navegacion';
import InstalarApp from '@/componentes/InstalarApp';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombrePerfiles } from '@/lib/perfiles';
import { consultarPermisos } from '@/lib/permisosServidor';

/** Iniciales para el círculo del usuario (máximo dos letras). */
function iniciales(nombre: string) {
  const partes = nombre.replace(/@.*/, '').split(/[\s._-]+/).filter(Boolean);
  return ((partes[0]?.[0] ?? '') + (partes[1]?.[0] ?? '')).toUpperCase() || '?';
}

export default async function LayoutPanel({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  const user = data?.claims;
  if (!user) redirect('/login');

  const [{ data: perfil }, { data: permisos }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', user.sub).maybeSingle(),
    consultarPermisos(supabase),
  ]);
  // El operador de transbordo (El Alto) tiene su propia sección para celular.
  if (!perfil?.activo) {
    const { data: operador } = await supabase.rpc('mi_operador');
    if (operador) redirect('/transbordo');
  }

  return (
    <>
      <header className="encabezado">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/logo.png" alt="Industrias Reynales" />
        <Navegacion esAdmin={permisos.esAdmin} />
        <div className="usuario">
          <InstalarApp />
          <span className="avatar" aria-hidden="true">{iniciales(perfil?.nombre ?? user.email ?? '')}</span>
          <span className="usuario-texto">
            <span className="usuario-nombre">{perfil?.nombre ?? user.email}</span>
            <span className="usuario-perfil">{nombrePerfiles(permisos.perfiles)}</span>
          </span>
          <form action="/auth/salir" method="post">
            <button className="boton-salir" title="Cerrar sesión">
              <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
                <path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l-5-5 5-5M5 12h11" />
              </svg>
              <span>Salir</span>
            </button>
          </form>
        </div>
      </header>
      <main className="contenido">
        {perfil?.activo ? (
          children
        ) : (
          <div className="tarjeta">
            <h1>Cuenta pendiente de activación</h1>
            <p>
              Su cuenta existe, pero un administrador debe asignarle uno o más perfiles (administrador, logística, comercial, almacén o gerencia) antes de
              ver la información de los camiones.
            </p>
          </div>
        )}
      </main>
    </>
  );
}
