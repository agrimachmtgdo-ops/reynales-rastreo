import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { libroXlsx, type Celda } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { ESTADO_OPERACION, ORIGEN_OPERACION, enTransito, fechaCorta, inicioMes, resumenLibro, type FilaLibro } from '@/lib/tesoreria';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const fechaValida = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);

/** E2a · Excel del libro de una cuenta en un período, con saldo corrido (solo suma lo confirmado). */
async function generar(peticion: Request) {
  const url = new URL(peticion.url);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) return new Response('Tesorería la ven administración, gerencia y tesorería.', { status: 403 });
  const cuentaId = url.searchParams.get('cuenta') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(cuentaId)) return new Response('Elija la cuenta.', { status: 400 });
  const hoy = hoyLaPaz();
  const hasta = fechaValida(url.searchParams.get('hasta')) ?? hoy;
  const desde = fechaValida(url.searchParams.get('desde')) ?? inicioMes(hasta);
  const [{ data: cta }, { data, error }] = await Promise.all([
    supabase.from('cuentas_bancarias').select('banco, moneda, ultimos4').eq('id', cuentaId).maybeSingle(),
    supabase.rpc('libro_cuenta', { p_cuenta: cuentaId, p_desde: desde, p_hasta: hasta }),
  ]);
  if (error || !cta) return new Response(`No se pudo exportar: ${error ? detalleError(error) : 'cuenta no encontrada'}`, { status: 500 });
  const c = cta as { banco: string; moneda: 'USD' | 'BOB'; ultimos4: string | null };
  const filas = ((data ?? []) as FilaLibro[]).map((f) => ({ ...f, monto: Number(f.monto), saldo_anterior: Number(f.saldo_anterior) }));
  const anterior = filas[0]?.saldo_anterior ?? 0;
  const r = resumenLibro(filas, anterior);
  const cuerpo: Celda[][] = [[fechaCorta(desde), '', 'Saldo anterior', '', '', '', null, null, anterior, '', '']];
  filas.forEach((f, i) => cuerpo.push([
    fechaCorta(f.fecha_valor ?? f.fecha_esperada), f.numero,
    f.tipo === 'reversa' ? `Reversa de ${f.reversa_de_numero ?? ''}` : f.contraparte ? `Transferencia ${f.direccion === 'sale' ? 'a' : 'desde'} ${f.contraparte}` : f.nota ?? f.concepto_nombre,
    `${f.concepto_codigo} ${f.concepto_nombre}`, f.centro_codigo ?? '', [f.tercero, f.referencia].filter(Boolean).join(' · '),
    f.direccion === 'entra' ? f.monto : null, f.direccion === 'sale' ? f.monto : null, r.saldos[i],
    enTransito(f) && f.estado === 'confirmado' ? 'En tránsito' : f.anulado ? 'Sin efecto' : ESTADO_OPERACION[f.estado],
    ORIGEN_OPERACION[f.origen] ?? f.origen,
  ]));
  const moneda = c.moneda === 'USD' ? 'USD' : 'Bs';
  const titulo = [
    `Libro de tesorería · ${c.banco} · ${moneda}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`,
    `Período: ${fechaCorta(desde)} al ${fechaCorta(hasta)} · emitido el ${fechaCorta(hoy)} · el saldo solo suma lo confirmado · saldo final ${moneda} ${r.final.toLocaleString('es-BO', { minimumFractionDigits: 2 })}`,
  ];
  const libro = libroXlsx([{
    nombre: 'Libro', titulo,
    encabezado: ['Fecha', 'N.º', 'Detalle', 'Concepto', 'Centro', 'Tercero / referencia', `Entra (${moneda})`, `Sale (${moneda})`, 'Saldo', 'Estado', 'Origen'],
    filas: cuerpo, anchos: [12, 11, 40, 34, 10, 34, 14, 14, 14, 14, 12],
  }]);
  const sufijo = c.banco.normalize('NFD').replace(/[^\w]+/g, '-').replace(/^-|-$/g, '').toLowerCase();
  return respuestaXlsx(libro, `libro-${sufijo}-${moneda.toLowerCase()}-${desde}-${hasta}.xlsx`);
}

export const GET = descarga(generar);
