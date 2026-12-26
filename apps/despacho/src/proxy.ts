import { NextResponse, type NextRequest } from 'next/server';
/** RAMA DE PRUEBA VISUAL: sin sesión, solo /inicio y datos inventados. «?modo=» cambia el caso; «/anchos?w=390» muestra la pantalla a ese ancho. No fusionar. */
export function proxy(request: NextRequest) {
  const u = request.nextUrl, modo = u.searchParams.get('modo');
  if (u.pathname === '/anchos') {
    const w = Number(u.searchParams.get('w')) || 390, h = Number(u.searchParams.get('h')) || 844, ruta = (u.searchParams.get('u') ?? '/inicio').replace(/[^\w/?=&-]/g, ''), y = Number(u.searchParams.get('y')) || 0;
    const n = Math.min(8, Number(u.searchParams.get('n')) || 1), src = ruta.startsWith('/') && !ruta.startsWith('//') ? ruta : '/inicio';
    // n columnas: cada una muestra el tramo siguiente de la misma pantalla. La barra fija solo queda en la primera.
    const marco = (k: number) => `<iframe src="${src}" style="flex:none;border:0;width:${w}px;height:${h}px;background:#fff" onload="const w=this.contentWindow,d=this.contentDocument;setTimeout(()=>{for(const x of d.querySelectorAll('body *')){const p=w.getComputedStyle(x).position;if(p==='sticky')x.style.setProperty('position',${y + k * h}>0?'static':'relative','important');if(p==='fixed')x.style.setProperty('display','none','important')}d.documentElement.style.scrollbarWidth='none';const a=d.documentElement.scrollHeight;d.body.style.setProperty('padding-bottom','${h}px','important');w.scrollTo({top:${y + k * h},behavior:'instant'});document.title='${w} px, contenido '+d.documentElement.scrollWidth+' px, alto '+a},1800)"></iframe>`;
    return new NextResponse(`<!doctype html><meta charset="utf-8"><title>${w} px</title><body style="margin:0;display:flex;gap:8px;background:#ddd">${Array.from({ length: n }, (_, k) => marco(k)).join('')}`, { headers: { 'content-type': 'text/html; charset=utf-8' } });
  }
  if (modo) { u.searchParams.delete('modo'); const r = NextResponse.redirect(u); r.cookies.set('modo', modo); return r; }
  return u.pathname.startsWith('/inicio') || u.pathname.startsWith('/proto/') || u.pathname === '/' || u.pathname.startsWith('/pendientes') ? NextResponse.next() : new NextResponse('Pantalla fuera de esta prueba visual.', { status: 404, headers: { 'content-type': 'text/plain; charset=utf-8' } });
}
export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico|logo.png|sw.js|manifest.webmanifest|iconos/|.*\\.(?:svg|png|jpg|css)$).*)'] };
