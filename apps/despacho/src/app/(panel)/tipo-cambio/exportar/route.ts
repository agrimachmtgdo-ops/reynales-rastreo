import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import type { DiaTipoCambio } from '@/lib/tipoCambio';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | string | null) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta todo el historial del tipo de cambio (un renglón por día). */
async function generar() {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('tipos_cambio')
    .select('fecha, bs_por_usd, fuente, fecha_corte, valor_bcb, motivo').order('fecha', { ascending: false });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const encabezado = ['Vigente el día', 'Bs por dólar', 'Origen', 'Fecha de corte BCB', 'Valor publicado por el BCB', 'Motivo'];
  const lineas = ((data ?? []) as DiaTipoCambio[]).map((d) => [
    formatoFecha(d.fecha), num(d.bs_por_usd), d.fuente === 'manual' ? 'Manual' : 'BCB',
    d.fecha_corte ? formatoFecha(d.fecha_corte) : '', num(d.valor_bcb), d.motivo ?? '',
  ].map(celda).join(';'));
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="tipo-de-cambio-${hoyLaPaz()}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
