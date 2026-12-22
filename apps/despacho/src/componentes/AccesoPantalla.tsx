import Link from 'next/link';
import { puedeAbrir } from '@/lib/accesoPantallas';
import { misPermisos } from '@/lib/permisosServidor';
import { hayLecturasFallidas } from '@/lib/supabase/server';
import AvisoLectura from '@/componentes/AvisoLectura';

/**
 * Al inicio de una pantalla sensible: devuelve el aviso que se muestra en su lugar, o null si el usuario puede abrirla.
 * Va antes de consultar los datos, para no leerlos en vano.
 */
export async function avisoSinAcceso(ruta: string) {
  const { data: permisos } = await misPermisos();
  if (puedeAbrir(ruta, permisos)) return null;
  // Los permisos no se pudieron leer: no es una negativa.
  if (hayLecturasFallidas()) return <AvisoLectura />;
  return (
    <section className="tarjeta">
      <h1>No tiene acceso a esta pantalla</h1>
      <p>Su perfil no la incluye. Si la necesita para su trabajo, pida al administrador que revise sus permisos.</p>
      <p><Link className="boton" href="/pendientes">Ir a Mi trabajo de hoy</Link></p>
    </section>
  );
}

/** Enlace a otra pantalla; quien no puede abrirla ve solo el texto (o nada, con «soloEnlace»). */
export async function EnlacePantalla({ href, className, soloEnlace = false, children }: {
  href: string; className?: string; soloEnlace?: boolean; children: React.ReactNode;
}) {
  const { data: permisos } = await misPermisos();
  if (puedeAbrir(href, permisos)) return <Link href={href} className={className}>{children}</Link>;
  return soloEnlace ? null : <>{children}</>;
}
