import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { ESTADOS_APERTURA, EVENTOS, NOMBRE_RUBRO, ordenRubro, SITUACIONES, type AperturaVista } from '@/lib/apertura';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** F2 · Acta de apertura en Excel: resumen por concepto y moneda, documentos y historial. */
async function generar(peticion: Request) {
  const id = new URL(peticion.url).searchParams.get('id') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('Elija la apertura.', { status: 400 });
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_apertura_ver', { p_id: id });
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const a = data as AperturaVista;
  const n = Number;
  const titulo = [`Acta de apertura ${a.numero} · ${a.unidad}`, `${a.empresa ?? ''} · Saldos al ${fechaBo(a.corte)} · ${ESTADOS_APERTURA[a.estado]}`,
    `Preparó: ${a.preparada_por ?? '—'} · Presentó: ${a.presentada_por ?? '—'} · Aprobó: ${a.validada_por ?? '—'}${a.validada_en ? ` (${fechaBo(a.validada_en)})` : ''}`];
  return respuestaXlsx(libroXlsx([
    { nombre: 'Acta', titulo, encabezado: ['Concepto', 'Moneda', 'Ya estaba en el sistema', 'Registrado por la apertura', 'Según documentos', 'Diferencia', 'Explicación', 'Responsable'],
      filas: [...a.cuadro].sort(ordenRubro).map((c) => [NOMBRE_RUBRO[c.rubro], c.moneda, n(c.sistema), n(c.por_registrar), n(c.documentado), n(c.diferencia), c.explicacion, c.responsable]) },
    { nombre: 'Documentos', titulo, texto: [3], encabezado: ['Concepto', 'Moneda', 'Titular', 'Documento', 'Fecha', 'Vencimiento', 'Importe', 'En el sistema', 'Situación', 'Respaldo', 'Responsable', 'Nota'],
      filas: [...a.docs].sort(ordenRubro).map((d) => [NOMBRE_RUBRO[d.rubro], d.moneda, d.titular, d.documento, fechaBo(d.fecha), d.vence ? fechaBo(d.vence) : null, n(d.importe), n(d.sistema), SITUACIONES[d.situacion], d.fuente, d.responsable, d.nota]) },
    { nombre: 'Historial', titulo, encabezado: ['Fecha', 'Usuario', 'Acción', 'Detalle', 'Importe anterior', 'Importe nuevo'],
      filas: a.eventos.map((e) => [fechaHoraBo(e.en), e.quien, EVENTOS[e.accion] ?? e.accion, e.detalle, e.antes === null ? null : n(e.antes), e.despues === null ? null : n(e.despues)]) },
  ]), `acta-apertura-${a.numero}-${a.corte}.xlsx`);
}
export const GET = descarga(generar);
