import { descarga } from '@/lib/supabase/server';
import { celdaCsv } from '@/lib/csv';
import { cargarCumplimiento, cargarTransportistas } from '@/lib/cumplimientoServidor';
import { cargarReporte } from '@/lib/reportesServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { fichasTransportistas } from '@/lib/reportes';
import { fichasUnicas, filtrarR2b, leerFiltrosCumplimiento, motivoFalla, textoCausa } from '@/lib/cumplimiento';
import { estadoFalla, excluidaDelControlable, nombreCausaFalla, nombrePunto, NOMBRE_RESPONSABLE, TEXTO_ESTADO } from '@/lib/causasFalla';
import { formatoFecha } from '@/lib/pedidos';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes. celdaCsv neutraliza fórmulas (R1, QA-R9).
const celda = celdaCsv;
const num = (n: number | null | undefined) => (n === null || n === undefined ? '' : String(n).replace('.', ','));
const pct = (p: number | null) => (p === null ? '' : `${Math.round(p * 100)} %`);
const si = (b: boolean | null) => (b === null ? '' : b ? 'Sí' : 'No');

function csv(nombre: string, encabezado: string[], filas: unknown[][]) {
  const cuerpo = [encabezado.join(';'), ...filas.map((f) => f.map(celda).join(';'))].join('\r\n');
  return new Response('﻿' + cuerpo, {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="${nombre}"`,
      'Cache-Control': 'no-store',
    },
  });
}

/** Exporta la vista de cumplimiento (envíos o transportistas) con los mismos filtros de la página. */
async function generar(peticion: Request) {
  const filtros = leerFiltrosCumplimiento(Object.fromEntries(new URL(peticion.url).searchParams.entries()));

  if (filtros.vista === 'transportistas') {
    const [{ lista, error }, viajes, { metas }] = await Promise.all([
      cargarTransportistas(filtros), cargarReporte({ desde: filtros.desde, hasta: filtros.hasta }), cargarMetas(),
    ]);
    if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
    return csv(`transportistas-${filtros.desde}-a-${filtros.hasta}.csv`,
      ['Transportista', 'Camiones pedidos', 'Respondidos', 'Confirmados', 'Confirmación', 'Sin respuesta', 'Con placa', 'Llegaron',
        'Presentación', 'Llegadas con hora', 'Puntuales', 'Puntualidad', 'Ausencias', 'Viajes entregados', 'TN desde fábrica', 'TN desde transbordo', 'Duración mediana (h)',
        'Señal GPS', 'Viajes con señal baja', 'Viajes con incidencias', 'Etapas por el chofer', 'Etapas por el sistema', 'Etapas por despacho'],
      fichasUnicas(lista, fichasTransportistas(viajes.filas, metas.senal_pct / 100)).map((t) => [
        t.transportista, t.pedidos, t.respondidos, t.confirmados, pct(t.pctConfirmacion), t.sin_respuesta, t.asignados, t.llegaron,
        pct(t.pctPresentacion), t.con_hora, t.puntuales, pct(t.pctPuntualidad), t.ausencias,
        t.viaje?.viajes ?? 0, num(t.viaje ? Math.round(t.viaje.toneladas * 100) / 100 : null), num(t.viaje ? Math.round(t.viaje.toneladasTransbordo * 100) / 100 : null),
        num(t.viaje?.duracionMediana == null ? null : Math.round(t.viaje.duracionMediana * 10) / 10),
        pct(t.viaje?.pctSenal ?? null), t.viaje?.viajesSenalBaja ?? '', t.viaje?.conIncidencias ?? '',
        t.viaje?.etapasChofer ?? '', t.viaje?.etapasSistema ?? '', t.viaje?.etapasDespacho ?? '',
      ]));
  }

  const { datos, error } = await cargarCumplimiento(filtros);
  if (error || !datos) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  return csv(`cumplimiento-${filtros.desde}-a-${filtros.hasta}.csv`,
    ['Pedido', 'Envío', 'Cliente', 'Incoterm', 'Destino', 'Se mide', 'Fecha comprometida', 'Fecha real', 'Embarque', 'A tiempo',
      'Días de atraso', 'Ventana del cliente', 'Minutos de atraso', 'TN comprometidas', 'TN reales', 'Recepción confirmada', 'Completo', 'OTIF', 'Resultado', 'Causa', 'Misión',
      'Dónde se mide', 'Causa confirmada', 'Responsable', 'Transportista responsable', 'Estado de la falla', 'Cuenta en OTIF controlable', 'Nota de la causa', 'Validó'],
    filtrarR2b(datos.envios, filtros).map((e) => [
      e.pedido_codigo, e.numero, e.cliente, e.incoterm, e.destino, e.hito === 'carga' ? 'Carga' : 'Entrega',
      formatoFecha(e.comprometida), e.fecha_real ? formatoFecha(e.fecha_real) : '', e.embarque ? formatoFecha(e.embarque) : '',
      si(e.a_tiempo), e.dias_atraso, e.por_hora ? e.ventana ?? '' : '', e.minutos_atraso ?? '', num(e.toneladas_comprometidas), num(e.toneladas_reales), e.recibido_confirmado === undefined ? '' : si(e.recibido_confirmado), si(e.completo), si(e.otif),
      e.otif ? 'A tiempo y completo' : motivoFalla(e), e.otif ? '' : textoCausa(e.causa), e.mision_codigo,
      `${nombrePunto(e.punto)}${e.punto_confirmado ? '' : ' (sin confirmar)'}`,
      e.falla ? nombreCausaFalla(e.falla.causa) : '', e.falla ? NOMBRE_RESPONSABLE[e.falla.responsable] : '', e.falla?.transportista ?? '',
      (() => { const s = estadoFalla(e); return s ? TEXTO_ESTADO[s] : ''; })(),
      e.otif === null ? '' : excluidaDelControlable(e) ? 'No (excluida)' : 'Sí', e.falla?.nota ?? '', e.falla?.validado_por ?? '',
    ]));
}

export const GET = descarga(generar);
