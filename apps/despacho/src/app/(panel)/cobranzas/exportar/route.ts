import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import { libroXlsx, type Celda, type Hoja } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import {
  ESTADO_ABONO, estadoCuenta, estadoCuota, MEDIOS_ABONO, monedasCliente, nombreCuota, nombreMoneda, TERMINOS, type AbonoCxc, type Moneda,
} from '@/lib/cobranzas';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const fechaValida = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const MEDIO = Object.fromEntries(MEDIOS_ABONO.map((m) => [m.id, m.nombre])) as Record<string, string>;
const TIPO = { cargo: 'Cargo', ajuste: 'Nota', abono: 'Abono' } as const;

/**
 * R3 · Excel de Cobranzas. Con ?cliente= es el estado de cuenta de ese cliente (período y moneda de la pantalla);
 * sin cliente, todos. Hojas: Movimientos (saldo corrido por cliente y moneda), Cuotas abiertas y Abonos, con
 * nombres en español (sin nombres internos) y montos como números.
 */
async function generar(peticion: Request) {
  const url = new URL(peticion.url);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) return new Response('Cobranzas la ven administración, gerencia, tesorería y comercial.', { status: 403 });
  const cliente = url.searchParams.get('cliente');
  const hoy = hoyLaPaz();
  const hasta = fechaValida(url.searchParams.get('hasta')) ?? hoy;
  const desde = fechaValida(url.searchParams.get('desde'));
  const monedaPedida = url.searchParams.get('moneda');
  const [{ data: cli }, { data: ctas }, todo] = await Promise.all([
    supabase.from('clientes').select('id, razon_social'),
    supabase.from('cuentas_bancarias').select('id, banco, ultimos4'),
    leerCuentaCliente(supabase, cliente),
  ]);
  if (todo.error) return new Response(`No se pudo exportar: ${detalleError(todo.error)}`, { status: 500 });
  const nombres = new Map(((cli ?? []) as { id: string; razon_social: string }[]).map((c) => [c.id, c.razon_social]));
  const cuentas = new Map(((ctas ?? []) as { id: string; banco: string; ultimos4: string }[]).map((c) => [c.id, `${c.banco} …${c.ultimos4}`]));
  const etiqueta = (b: AbonoCxc) => ['Abono', b.cuenta_id ? cuentas.get(b.cuenta_id) : MEDIO[b.medio] ?? b.medio, b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  const ids = cliente ? [cliente] : [...new Set([...todo.cuotas.map((q) => q.cliente_id), ...todo.abonos.map((b) => b.cliente_id)])]
    .sort((a, b) => (nombres.get(a) ?? '').localeCompare(nombres.get(b) ?? ''));

  const movs: Celda[][] = [];
  for (const id of ids) {
    const cuotas = todo.cuotas.filter((q) => q.cliente_id === id);
    const abonos = todo.abonos.filter((b) => b.cliente_id === id);
    const todas = monedasCliente(cuotas, abonos);
    const monedas: Moneda[] = cliente && (monedaPedida === 'USD' || monedaPedida === 'BOB') && todas.includes(monedaPedida) ? [monedaPedida] : todas;
    for (const m of monedas) {
      const ec = estadoCuenta(m, cuotas, abonos, todo.aplicaciones, todo.ajustes.filter((j) => j.cliente_id === id), { desde, hasta, hoy }, { formato: formatoFecha, etiquetaAbono: etiqueta });
      if (desde) movs.push([nombres.get(id) ?? '', nombreMoneda(m), formatoFecha(desde), 'Saldo anterior', 'Saldo anterior al período', '', null, null, null, ec.anterior, '']);
      for (const f of ec.filas) {
        movs.push([nombres.get(id) ?? '', nombreMoneda(m), formatoFecha(f.fecha), TIPO[f.tipo], f.porConfirmar ? f.titulo.replace(/^Abono/, 'Abono avisado') : f.titulo, f.detalle,
          f.cargo || null, f.abono || null, f.porConfirmar || null, f.saldo, f.estado]);
      }
    }
  }
  const abiertas = todo.cuotas.filter((q) => ids.includes(q.cliente_id) && (q.saldo_confirmado ?? q.saldo) > 0);
  const abonos = todo.abonos.filter((b) => ids.includes(b.cliente_id) && (!desde || b.fecha_valor >= desde) && b.fecha_valor <= hasta);
  const titulo = [
    `Cobranzas · ${cliente ? nombres.get(cliente) ?? 'Cliente' : 'Todos los clientes'}`,
    `Período: ${desde ? formatoFecha(desde) : 'desde el inicio'} al ${formatoFecha(hasta)} · emitido el ${formatoFecha(hoy)} · solo lo confirmado en banco descuenta la deuda`,
  ];
  const hojas: Hoja[] = [
    {
      nombre: 'Movimientos', titulo,
      encabezado: ['Cliente', 'Moneda', 'Fecha', 'Tipo', 'Documento', 'Detalle', 'Cargo', 'Abono confirmado', 'Abono por confirmar', 'Saldo', 'Estado'],
      filas: movs, anchos: [28, 8, 12, 14, 34, 50, 14, 16, 18, 14, 22],
    },
    {
      nombre: 'Cuotas abiertas', titulo,
      encabezado: ['Cliente', 'Moneda', 'Cuota', 'Factura', 'Término', 'Vence', 'Monto', 'Ajustes', 'Pagado confirmado', 'Por confirmar', 'Debe', 'Estado'],
      filas: abiertas.map((q) => [nombres.get(q.cliente_id) ?? '', nombreMoneda(q.moneda), nombreCuota(q), q.factura_numero ?? '', TERMINOS[q.termino] ?? q.termino,
        q.vence_el ? formatoFecha(q.vence_el) : 'Sin vencimiento aún', q.monto, q.ajustes || null, q.pagado_confirmado || null,
        (q.pagado - q.pagado_confirmado) || null, q.saldo_confirmado ?? q.saldo, estadoCuota(q, hoy).texto]),
      anchos: [28, 8, 34, 12, 18, 16, 14, 12, 18, 14, 14, 26],
    },
    {
      nombre: 'Abonos', titulo,
      encabezado: ['Cliente', 'Fecha del depósito', 'Moneda', 'Monto', 'Cuenta / medio', 'N.º de operación', 'Estado', 'Nota'],
      filas: abonos.map((b) => [nombres.get(b.cliente_id) ?? '', formatoFecha(b.fecha_valor), nombreMoneda(b.moneda), b.monto,
        b.cuenta_id ? cuentas.get(b.cuenta_id) ?? '' : MEDIO[b.medio] ?? b.medio, b.numero_operacion ?? '', ESTADO_ABONO[b.estado], b.anulado_motivo ?? b.glosa ?? '']),
      anchos: [28, 16, 8, 14, 24, 18, 20, 40],
    },
  ];
  const sufijo = cliente ? (nombres.get(cliente) ?? 'cliente').normalize('NFD').replace(/[^\w]+/g, '-').replace(/^-|-$/g, '').toLowerCase() : 'todos';
  return respuestaXlsx(libroXlsx(hojas), `cobranzas-${sufijo}-${hoy}.xlsx`);
}

export const GET = descarga(generar);
