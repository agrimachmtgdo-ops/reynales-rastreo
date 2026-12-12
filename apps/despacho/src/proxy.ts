import { NextResponse, type NextRequest } from 'next/server';
import { createServerClient } from '@supabase/ssr';

/**
 * Se ejecuta antes de cada página: renueva la sesión y envía a /login a quien no la tenga
 * (salvo la página pública de seguimiento para clientes).
 */
export async function proxy(request: NextRequest) {
  // La página de seguimiento para clientes es pública: no usa sesión ni cookies.
  // La página para instalar la app de choferes también es pública, la verificación del contrato (QR, W5a)
  // y el enlace de firma del cliente con su PDF (W5b: la base solo responde a un enlace vigente).
  if (request.nextUrl.pathname.startsWith('/seguimiento/') || request.nextUrl.pathname === '/instalar' || /^\/v\/[0-9A-Za-z]{10}$/.test(request.nextUrl.pathname) || /^\/f\/[0-9a-f]{32}(\/pdf)?$/.test(request.nextUrl.pathname)) {
    const publica = NextResponse.next();
    publica.headers.set('X-Robots-Tag', 'noindex, nofollow');
    // La firma del contrato (/f) no usa mapas: no envía su dirección (con el código secreto) a ningún otro sitio.
    // El seguimiento sí usa el mapa de Google, cuya clave necesita el dominio de origen.
    publica.headers.set('Referrer-Policy', request.nextUrl.pathname.startsWith('/f/') ? 'no-referrer' : 'strict-origin-when-cross-origin');
    return publica;
  }

  let respuesta = NextResponse.next({ request });

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll: (lista) => {
          lista.forEach(({ name, value }) => request.cookies.set(name, value));
          respuesta = NextResponse.next({ request });
          lista.forEach(({ name, value, options }) => respuesta.cookies.set(name, value, options));
        },
      },
    },
  );

  // getClaims verifica la firma del token en el propio servidor (sin ir a Supabase en cada clic);
  // solo consulta a Supabase cuando hay que renovar la sesión.
  const { data } = await supabase.auth.getClaims();
  const user = data?.claims ?? null;

  const enLogin = request.nextUrl.pathname.startsWith('/login');
  if (!user && !enLogin) {
    const url = request.nextUrl.clone();
    url.pathname = '/login';
    return NextResponse.redirect(url);
  }
  if (user && enLogin) {
    const url = request.nextUrl.clone();
    url.pathname = '/';
    return NextResponse.redirect(url);
  }
  return respuesta;
}

export const config = {
  // Fuera de la sesión: archivos fijos y lo que necesita el panel instalable (manifest, service worker,
  // íconos y la página «Sin conexión»), que el navegador pide sin iniciar sesión.
  matcher: ['/((?!_next/static|_next/image|favicon.ico|logo.png|sw.js|manifest.webmanifest|sin-conexion|iconos/|.*\\.(?:svg|png|jpg|css)$).*)'],
};
