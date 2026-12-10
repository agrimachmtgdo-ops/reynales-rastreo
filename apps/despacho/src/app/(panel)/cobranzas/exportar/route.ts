import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import { ESTADO_ABONO, estadoCuota, movimientos, nombreCuota, type AbonoCxc } from '@/lib/cobranzas';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null) => (n == null ? '' : String(n).replace('.', ','));

/** Cobranzas · Excel con los movimientos de cada cliente (cargos, ajustes y abonos) y su saldo corrido. */
export async function GET() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) return new Response('Cobranzas la ven administración, gerencia, tesorería y comercial.', { status: 403 });
  const [{ data: cli }, { data: ctas }, todo] = await Promise.all([
    supabase.from('clientes').select('id, razon_social'),
    supabase.from('cuentas_bancarias').select('id, banco, ultimos4'),
    leerCuentaCliente(supabase, null),
  ]);
  if (todo.error) return new Response(`No se pudo exportar: ${todo.error.message}`, { status: 500 });
  const hoy = hoyLaPaz();
  const nombres = new Map(((cli ?? []) as { id: string; razon_social: string }[]).map((c) => [c.id, c.razon_social]));
  const cuentas = new Map(((ctas ?? []) as { id: string; banco: string; ultimos4: string }[]).map((c) => [c.id, `${c.banco} …${c.ultimos4}`]));
  const etiqueta = (b: AbonoCxc) => ['Abono', b.cuenta_id ? cuentas.get(b.cuenta_id) : b.medio, b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  const encabezado = ['Cliente', 'Moneda', 'Fecha', 'Tipo', 'Documento', 'Detalle', 'Cargo', 'Abono', 'Saldo', 'Estado'];
  const lineas: string[] = [];
  const ids = [...new Set([...todo.cuotas.map((q) => q.cliente_id), ...todo.abonos.map((b) => b.cliente_id)])]
    .sort((a, b) => (nombres.get(a) ?? '').localeCompare(nombres.get(b) ?? ''));
  for (const id of ids) {
    const cuotas = todo.cuotas.filter((q) => q.cliente_id === id);
    const abonos = todo.abonos.filter((b) => b.cliente_id === id);
    const monedas = [...new Set([...cuotas.map((q) => q.moneda), ...abonos.map((b) => b.moneda)])];
    for (const m of monedas) {
      for (const x of movimientos(m, cuotas, abonos, todo.ajustes.filter((j) => j.cliente_id === id), hoy, { formato: formatoFecha, etiquetaAbono: etiqueta })) {
        lineas.push([nombres.get(id) ?? '', m === 'USD' ? 'USD' : 'Bs', formatoFecha(x.fecha), x.tipo, x.titulo, x.detalle.trim(), num(x.cargo || null), num(x.abono || null), num(x.saldo), x.estado].map(celda).join(';'));
      }
    }
  }
  // Hoja de cuotas abiertas al final (para el seguimiento de vencimientos).
  lineas.push('', ['Cuotas abiertas', 'Moneda', 'Vence', 'Término', 'Cuota', 'Factura', 'Monto', 'Pagado', 'Saldo', 'Estado'].join(';'));
  for (const q of todo.cuotas.filter((x) => x.saldo > 0)) {
    lineas.push([nombres.get(q.cliente_id) ?? '', q.moneda === 'USD' ? 'USD' : 'Bs', formatoFecha(q.vence_el), q.termino, nombreCuota(q), q.factura_numero ?? '',
      num(q.monto + q.ajustes), num(q.pagado), num(q.saldo), estadoCuota(q, hoy).texto].map(celda).join(';'));
  }
  lineas.push('', ['Abonos declarados sin confirmar', '', 'Fecha valor', '', 'Depósito', '', '', 'Monto', '', 'Estado'].join(';'));
  for (const b of todo.abonos.filter((x) => x.estado === 'declarado')) {
    lineas.push([nombres.get(b.cliente_id) ?? '', b.moneda === 'USD' ? 'USD' : 'Bs', formatoFecha(b.fecha_valor), '', etiqueta(b), '', '', num(b.monto), '', ESTADO_ABONO[b.estado]].map(celda).join(';'));
  }
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="cobranzas-${hoy}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}
