import { descarga } from '@/lib/supabase/server';
import { leerCotizado } from '../datos';

export const dynamic = 'force-dynamic';

const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null, dec = 2) => (n == null ? '' : String(Math.round(n * 10 ** dec) / 10 ** dec).replace('.', ','));

/** Exporta «Cotizado frente a lista» del mes: por producto e Incoterm y por comercial. */
async function generar(req: Request) {
  const d = await leerCotizado(new URL(req.url).searchParams.get('mes') ?? undefined, true);
  if (!d) return new Response('Este reporte lo ven administración, gerencia y comercial.', { status: 403 });
  if ('error' in d) return new Response(`No se pudo exportar: ${d.error}`, { status: 500 });
  const filas: unknown[][] = [
    ['Por producto e Incoterm'],
    ['Producto · Incoterm', 'Cotizaciones', 'Toneladas', 'Lista USD/t', 'Neto prom. USD/t', 'Descuento %', 'USD bajo la lista', 'Bajo piso', 'Sin lista'],
    ...d.porProducto.map((x) => [x.nombre, x.cotizaciones, num(x.toneladas), num(x.lista), num(x.neto), num(x.descuentoPct, 1), num(x.usdBajoLista), x.bajoPiso, x.sinLista]),
    [],
    ['Por comercial'],
    ['Comercial', 'Cotizaciones', 'Toneladas', 'Descuento %', 'USD bajo la lista', 'Bajo piso', 'Aprobadas'],
    ...d.porComercial.map((x) => [x.nombre, x.cotizaciones, num(x.toneladas), num(x.descuentoPct, 1), num(x.usdBajoLista), x.bajoPiso, x.aprobadas]),
  ];
  return new Response('﻿' + filas.map((f) => f.map(celda).join(';')).join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="cotizado-frente-a-lista-${d.mes}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
