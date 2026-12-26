import { NextResponse, type NextRequest } from 'next/server';

/** RAMA DE PRUEBA VISUAL: solo páginas fijas con datos inventados, sin ninguna conexión con el ERP. No fusionar. */
export function proxy(request: NextRequest) {
  return request.nextUrl.pathname.startsWith('/proto/') ? NextResponse.next() : new NextResponse('Pantalla fuera de esta prueba visual.', { status: 404, headers: { 'content-type': 'text/plain; charset=utf-8' } });
}
export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'] };
