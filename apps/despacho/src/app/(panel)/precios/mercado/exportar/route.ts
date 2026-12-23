import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { filasMarcas, leerResumenMercado, SEMANAS_GRAFICO, TEXTO_EXCLUSION } from '@/lib/mercado';
import { formatoFecha } from '@/lib/pedidos';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta el mercado (SUNAT): semanas por subpartida y competencia por marca de la ventana. */
async function generar(req: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Solo administración, gerencia y comercial ven el mercado.', { status: 403 });
  const pedidas = Number(new URL(req.url).searchParams.get('semanas'));
  const semanas = SEMANAS_GRAFICO.includes(pedidas as (typeof SEMANAS_GRAFICO)[number]) ? pedidas : 8;
  const { data, error } = await supabase.rpc('mercado_resumen', { p_semanas: semanas, p_todas: true });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const r = leerResumenMercado(data);
  if (!r) return new Response('Todavía no hay datos de la SUNAT.', { status: 404 });
  const nombre = new Map(r.subpartidas.map((s) => [s.subpartida, s.nombre]));
  const v2 = r.version >= 2;
  const encabezado = ['Sección', 'Producto', 'Semana o marca', 'Incoterm', 'Lugar', 'Toneladas', 'FOB mercado (USD/t)', 'CIF mercado (USD/t)',
    v2 ? 'Precio (USD/t; marcas: puesto en frontera, FOB SUNAT)' : 'Precio (USD/t)', 'Última fecha', 'Nota'];
  const lineas: unknown[][] = [];
  if (v2) {
    for (const c of r.comparacion) {
      const flete = c.flete ? `flete a frontera ${num(c.flete.usd_t)} USD/t; comparable ${num(c.comparable)}` : '';
      lineas.push(['Comparación', nombre.get(c.subpartida) ?? c.subpartida, `Nuestra lista ${num(c.nuestro_precio)} (piso ${num(c.precio_piso)})`, c.incoterm, c.lugar, '',
        c.punto_comparacion === 'CIF' ? '' : num(c.mercado), c.punto_comparacion === 'CIF' ? num(c.mercado) : '', num(c.diferencia_pct), '',
        [c.frente_a, flete, c.estado === 'falta_tarifa' ? 'Falta tarifa' : '', c.rango_base_min != null ? `rango base ${num(c.rango_base_min)}–${num(c.rango_base_max)}` : '']
          .filter(Boolean).join('; ')]);
    }
    for (const x of r.exclusiones) {
      lineas.push(['Fuera del promedio', nombre.get(x.subpartida) ?? x.subpartida, TEXTO_EXCLUSION[x.motivo] ?? x.motivo, '', '', num(x.toneladas), num(x.fob_prom), '', '', '',
        `${x.declaraciones} declaraciones${x.importadores ? `; ${x.importadores}` : ''}`]);
    }
  }
  for (const s of [...r.semanas].sort((a, b) => a.subpartida.localeCompare(b.subpartida) || a.semana.localeCompare(b.semana))) {
    lineas.push(['Semana', nombre.get(s.subpartida) ?? s.subpartida, formatoFecha(s.semana), '', '', num(s.toneladas), num(s.fob_t_mercado), num(s.cif_t_mercado), '', '',
      s.toneladas_propias ? `Propias ${num(s.toneladas_propias)} t aparte` : '']);
  }
  for (const sp of r.subpartidas) {
    for (const m of filasMarcas(r, sp.subpartida)) {
      lineas.push(['Marca (ventana)', sp.nombre, m.marca, m.incoterm, m.lugar, num(m.toneladas), '', '', num(m.precio_t), formatoFecha(m.ultima_fecha),
        [m.propia && 'Propia', m.otroDestino && 'Otro destino', m.excluida && (TEXTO_EXCLUSION[m.excluida] ?? m.excluida), m.vigilar && 'Vigilar']
          .filter(Boolean).join(', ')]);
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

export const GET = descarga(generar);
