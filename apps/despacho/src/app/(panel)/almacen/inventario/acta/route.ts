import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { fechaHoraBo } from '@/lib/fechas';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { empresaPublica } from '@/lib/empresa';
import { pdfTablas } from '@/lib/pdf/TablaPdf';
import { COLUMNAS_ACTA, ESTADO_JORNADA, TIPO_JORNADA, filasActa, notasActa, type Jornada } from '@/lib/inventarioV22';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';
const texto = (t: string, status: number) => new Response(t, { status, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });

/** Acta de una jornada de inventario, en PDF o Excel, con los mismos datos. La base no la entrega durante el conteo ni a quien no ve libros. */
async function generar(peticion: Request) {
  const q = new URL(peticion.url).searchParams, id = q.get('id') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(id)) return texto('Elija un acta.', 400);
  const s = await crearClienteServidor(), [{ data, error }, autor] = await Promise.all([s.rpc('alm_jornada_ver', { p_id: id }), nombreUsuario(s)]), j = data as Jornada | null;
  if (error) return texto('No se pudo leer el acta. Vuelva a intentarlo.', 500);
  if (!j) return texto('Esa acta no existe.', 404);
  if (!j.ve_libros) return texto(j.estado === 'en_conteo' ? 'El acta se genera al cerrar el conteo: durante el conteo no se entregan saldos.' : 'El acta con libros la descargan Producción, Gerencia y el administrador.', 403);
  const emitido = fechaHoraBo(new Date().toISOString()), nombre = `acta-inventario-${j.codigo}`, lineas = [`${j.codigo} · ${TIPO_JORNADA[j.tipo]} · Corte ${fechaHoraBo(j.corte)} (hora de Bolivia) · ${ESTADO_JORNADA[j.estado]}`, `Abrió ${j.abrio ?? 'sin dato'} · Diferencia = físico − libros al corte con registros tardíos`];
  if (q.get('formato') === 'excel') {
    const libro = libroXlsx([{ nombre: 'Inventario', titulo: [`${(await empresaPublica()).nombre_corto} · Acta de inventario físico`, ...lineas, `Emitido ${emitido} por ${autor}`], encabezado: COLUMNAS_ACTA, anchos: [30, 18, 24, 18, 14, 12, 12, 13, 20, 18, 34, 40], filas: filasActa(j) }, { nombre: 'Respaldo', encabezado: ['Registro', 'Fecha y hora', 'Detalle'], anchos: [24, 18, 100], filas: notasActa(j) }]);
    return new Response(new Uint8Array(libro), { headers: { 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'Content-Disposition': `attachment; filename="${nombre}.xlsx"`, 'Cache-Control': 'no-store' } });
  }
  const anchos = [96, 58, 82, 62, 50, 44, 46, 50, 60, 54, 70], der = [4, 5, 6, 7];
  const pdf = await pdfTablas({ titulo: 'Acta de inventario físico', subtitulo: 'Almacenes de Yacuiba · cifras en kg', lineas, autor, emitido, firmas: ['Contó', 'Recontó', 'Supervisó', 'Gerencia o administrador'],
    tablas: [{ columnas: COLUMNAS_ACTA.map((t, i) => ({ t, w: anchos[i], der: der.includes(i) })), filas: filasActa(j).map((celdas) => ({ celdas })) }, { titulo: 'Respaldo y bitácora', columnas: [{ t: 'Registro', w: 90 }, { t: 'Fecha y hora', w: 80 }, { t: 'Detalle' }], filas: notasActa(j).map((celdas) => ({ celdas })) }] });
  return new Response(new Uint8Array(pdf), { headers: { 'Content-Type': 'application/pdf', 'Content-Disposition': `inline; filename="${nombre}.pdf"`, 'Cache-Control': 'no-store' } });
}
export const GET = descarga(generar);
