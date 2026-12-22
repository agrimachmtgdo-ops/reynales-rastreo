import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import type { Ficha, MovimientoEstado } from '@/lib/ficha';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** F2 · Estado de cuenta de un tercero en Excel: un lado y una moneda por archivo, igual que la pantalla. */
async function generar(peticion: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const p = new URL(peticion.url).searchParams;
  const lado = p.get('lado') === 'pagar' ? 'pagar' : 'cobrar';
  const moneda = p.get('moneda') === 'USD' ? 'USD' : 'BOB';
  const fecha = (k: string) => (/^\d{4}-\d{2}-\d{2}$/.test(p.get(k) ?? '') ? p.get(k) : null);
  const desde = fecha('desde'); const hasta = fecha('hasta') ?? hoyLaPaz();
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('Elija el tercero.', { status: 400 });
  const supabase = await crearClienteServidor();
  const [ficha, estado] = await Promise.all([supabase.rpc('fin_ficha', { p_tercero: id, p_corte: null }), supabase.rpc('fin_tercero_estado', { p_tercero: id, p_lado: lado, p_moneda: moneda, p_desde: desde, p_hasta: hasta })]);
  const error = ficha.error ?? estado.error;
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const f = ficha.data as Ficha;
  const n = (v: number | null) => (v === null ? null : Number(v));
  return respuestaXlsx(libroXlsx([{
    nombre: 'Estado de cuenta',
    titulo: [f.nombre, `Estado de cuenta por ${lado} · ${moneda} · ${desde ? `del ${fechaBo(desde)} al ${fechaBo(hasta)}` : `hasta el ${fechaBo(hasta)}`}`],
    encabezado: ['Fecha', 'Documento', 'Concepto', 'Planta', lado === 'cobrar' ? 'Cargo' : 'Deuda', lado === 'cobrar' ? 'Abono' : 'Pago o anticipo', 'Saldo'], texto: [0, 1],
    filas: ((estado.data ?? []) as MovimientoEstado[]).map((m) => [fechaBo(m.fecha), m.documento, m.concepto, m.unidad ?? (m.tipo === 'anterior' ? null : 'Sin planta'), n(m.cargo), n(m.abono), n(m.saldo)]),
  }]), `estado-de-cuenta-${lado}-${moneda}-${hasta}.xlsx`);
}
export const GET = descarga(generar);
