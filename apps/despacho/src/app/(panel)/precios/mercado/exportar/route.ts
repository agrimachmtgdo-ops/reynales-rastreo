import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { filasMarcas, leerResumenMercado, SEMANAS_GRAFICO } from '@/lib/mercado';
import { formatoFecha } from '@/lib/pedidos';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta el mercado (SUNAT): semanas por subpartida y competencia por marca de la ventana. */
export async function GET(req: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Solo administración, gerencia y comercial ven el mercado.', { status: 403 });
  const pedidas = Number(new URL(req.url).searchParams.get('semanas'));
  const semanas = SEMANAS_GRAFICO.includes(pedidas as (typeof SEMANAS_GRAFICO)[number]) ? pedidas : 8;
  const { data, error } = await supabase.rpc('mercado_resumen', { p_semanas: semanas });
  if (error) return new Response(`No se pudo exportar: ${error.message}`, { status: 500 });
  const r = leerResumenMercado(data);
  if (!r) return new Response('Todavía no hay datos de la SUNAT.', { status: 404 });
  const nombre = new Map(r.subpartidas.map((s) => [s.subpartida, s.nombre]));
  const encabezado = ['Sección', 'Producto', 'Semana o marca', 'Incoterm', 'Lugar', 'Toneladas', 'FOB mercado (USD/t)', 'CIF mercado (USD/t)', 'Precio (USD/t)', 'Última fecha', 'Nota'];
  const lineas: unknown[][] = [];
  for (const s of [...r.semanas].sort((a, b) => a.subpartida.localeCompare(b.subpartida) || a.semana.localeCompare(b.semana))) {
    lineas.push(['Semana', nombre.get(s.subpartida) ?? s.subpartida, formatoFecha(s.semana), '', '', num(s.toneladas), num(s.fob_t_mercado), num(s.cif_t_mercado), '', '',
      s.toneladas_propias ? `Reynales ${num(s.toneladas_propias)} t aparte` : '']);
  }
  for (const sp of r.subpartidas) {
    for (const m of filasMarcas(r, sp.subpartida)) {
      lineas.push(['Marca (ventana)', sp.nombre, m.marca, m.incoterm, m.lugar, num(m.toneladas), '', '', num(m.precio_t), formatoFecha(m.ultima_fecha),
        [m.propia && 'Reynales', m.otroDestino && 'Otro destino', m.vigilar && 'Vigilar'].filter(Boolean).join(', ')]);
    }
  }
  const hoy = hoyLaPaz();
  return new Response('﻿' + [encabezado.join(';'), ...lineas.map((l) => l.map(celda).join(';'))].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="mercado-sunat-${hoy}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}
