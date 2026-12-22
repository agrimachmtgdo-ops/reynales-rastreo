import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { libroXlsx, type Celda } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { fechaCorta } from '@/lib/tesoreria';
import { desdePorDefecto, leerEstadoCuenta } from '@/lib/finanzas';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const fechaValida = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);

/** F1 · Excel del estado de cuenta de un tercero (una hoja por moneda), con saldo corrido. */
async function generar(peticion: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('Tercero no válido.', { status: 400 });
  const url = new URL(peticion.url);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) return new Response('Los saldos de terceros los ven administración, gerencia y tesorería.', { status: 403 });
  const hoy = hoyLaPaz();
  const hasta = fechaValida(url.searchParams.get('hasta')) ?? hoy;
  const desde = fechaValida(url.searchParams.get('desde')) ?? desdePorDefecto(hasta);
  const [{ data: ter }, { data, error }] = await Promise.all([
    supabase.from('terceros').select('nombre, documento').eq('id', id).maybeSingle(),
    supabase.rpc('fin_estado_cuenta', { p_tercero: id, p_desde: desde, p_hasta: hasta }),
  ]);
  if (error || !ter) return new Response(`No se pudo exportar: ${error ? detalleError(error) : 'tercero no encontrado'}`, { status: 500 });
  const t = ter as { nombre: string; documento: string | null };
  const movs = leerEstadoCuenta(data);
  const monedas = [...new Set(movs.map((m) => m.moneda))].sort();
  const hojas = (monedas.length ? monedas : ['BOB' as const]).map((mon) => {
    const nom = mon === 'USD' ? 'USD' : 'Bs';
    const filas: Celda[][] = movs.filter((m) => m.moneda === mon).map((m) => [
      fechaCorta(m.fecha), m.tipo, m.documento ?? '', m.detalle ?? '', m.debe || null, m.haber || null, m.saldo,
    ]);
    return {
      nombre: nom,
      titulo: [
        `Estado de cuenta · ${t.nombre}${t.documento ? ` · NIT / CI ${t.documento}` : ''} · ${nom}`,
        `Período: ${fechaCorta(desde)} al ${fechaCorta(hasta)} · emitido el ${fechaCorta(hoy)} · saldo positivo: nos debe; negativo: le debemos`,
      ],
      encabezado: ['Fecha', 'Movimiento', 'Documento', 'Detalle', `Debe (${nom})`, `Haber (${nom})`, 'Saldo'],
      filas, anchos: [12, 16, 22, 40, 14, 14, 14],
    };
  });
  const sufijo = t.nombre.normalize('NFD').replace(/[^\w]+/g, '-').replace(/^-|-$/g, '').toLowerCase();
  return respuestaXlsx(libroXlsx(hojas), `estado-cuenta-${sufijo}-${desde}-${hasta}.xlsx`);
}

export const GET = descarga(generar);
