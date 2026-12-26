import { NextResponse, type NextRequest } from 'next/server';
/** RAMA DE PRUEBA VISUAL: sin sesión, solo /inicio y datos inventados. «?modo=» cambia el caso; «/anchos?w=390» muestra la pantalla a ese ancho. No fusionar. */
export function proxy(request: NextRequest) {
  const u = request.nextUrl, modo = u.searchParams.get('modo');
  if (u.pathname === '/anchos') {
    const w = Number(u.searchParams.get('w')) || 390, h = Number(u.searchParams.get('h')) || 844, ruta = (u.searchParams.get('u') ?? '/inicio').replace(/[^\w/?=&-]/g, ''), y = Number(u.searchParams.get('y')) || 0;
    return new NextResponse(`<!doctype html><meta charset="utf-8"><title>${w} px</title><body style="margin:0;background:#ddd"><iframe id="m" src="${ruta.startsWith('/') && !ruta.startsWith('//') ? ruta : '/inicio'}" style="display:block;margin:0 auto;border:0;width:${w}px;height:${h}px;background:#fff" onload="const d=this.contentDocument;setTimeout(()=>{this.contentWindow.scrollTo(0,${y});document.title='${w} px, contenido '+d.documentElement.scrollWidth+' px, alto '+d.documentElement.scrollHeight},400)"></iframe>`, { headers: { 'content-type': 'text/html; charset=utf-8' } });
  }
  if (modo) { u.searchParams.delete('modo'); const r = NextResponse.redirect(u); r.cookies.set('modo', modo); return r; }
  return u.pathname.startsWith('/inicio') || u.pathname.startsWith('/proto/') || u.pathname === '/' || u.pathname.startsWith('/pendientes') ? NextResponse.next() : new NextResponse('Pantalla fuera de esta prueba visual.', { status: 404, headers: { 'content-type': 'text/plain; charset=utf-8' } });
}
export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico|logo.png|sw.js|manifest.webmanifest|iconos/|.*\\.(?:svg|png|jpg|css)$).*)'] };
