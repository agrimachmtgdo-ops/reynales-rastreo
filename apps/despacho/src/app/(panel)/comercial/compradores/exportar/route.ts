import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { ADUANAS, SUBPARTIDA_GRANO, SUBPARTIDA_HARINA, TEXTO_OPORTUNIDAD, nombreEmpresa, nombreMarca, textoRelacion, type FiltroAduanas, type ListaCompradores } from '@/lib/compradores';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta la lista de Compradores del Perú (mismos filtros de producto y aduanas que la pantalla). */
export async function GET(req: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Solo administración, gerencia y comercial ven los compradores.', { status: 403 });
  const sp = new URL(req.url).searchParams;
  const sub = sp.get('sub') === SUBPARTIDA_GRANO ? SUBPARTIDA_GRANO : SUBPARTIDA_HARINA;
  const ad = ADUANAS.includes(sp.get('ad') as FiltroAduanas) ? (sp.get('ad') as FiltroAduanas) : 'desaguadero';
  const { data, error } = await supabase.rpc('mercado_compradores', { p_subpartida: sub, p_aduanas: ad, p_semanas: 8 });
  if (error) return new Response(`No se pudo exportar: ${error.message}`, { status: 500 });
  const l = data as ListaCompradores;
  if (!l?.hay_datos) return new Response('Todavía no hay datos de la SUNAT.', { status: 404 });
  const encabezado = ['RUC', 'Comprador', 'Relación', 'Cliente registrado', 'Toneladas del periodo', 'Compra por mes (t)', 'Últimos 30 días (t)', '30 días anteriores (t)',
    'Tendencia %', 'FOB (USD/t)', 'CIF (USD/t)', 'Precio en frontera', 'Marcas (t)', 'Con marca Reynales (t)', 'Aduanas', 'Primera', 'Última', 'Oportunidad'];
  const filas = (l.compradores ?? []).map((c) => [
    c.ruc, nombreEmpresa(c.importador), textoRelacion(c.relacion), c.cliente ?? '', num(c.toneladas), num(c.compra_mes), num(c.t_30), num(c.t_30_previos),
    num(c.tendencia_pct), num(c.fob_t), num(c.cif_t), c.comparable ? 'Sí' : 'No',
    c.marcas.map((m) => `${nombreMarca(m.marca)} ${num(m.toneladas)}`).join(', '), num(c.propia_t),
    (c.aduanas ?? []).map((a) => a.nombre).join(', '), c.primera ?? '', c.ultima ?? '',
    c.oportunidad ? `${TEXTO_OPORTUNIDAD[c.oportunidad.tipo]}: ${c.oportunidad.detalle}` : '',
  ]);
  const csv = '﻿' + [encabezado, ...filas].map((f) => f.map(celda).join(';')).join('\r\n');
  const nombre = `compradores-${sub === SUBPARTIDA_GRANO ? 'grano' : 'harina'}-${ad}-${l.hasta ?? ''}.csv`;
  return new Response(csv, { headers: { 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': `attachment; filename="${nombre}"` } });
}
