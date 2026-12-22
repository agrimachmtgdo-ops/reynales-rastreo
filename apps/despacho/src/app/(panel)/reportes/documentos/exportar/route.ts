import { descarga } from '@/lib/supabase/server';
import { celdaCsv } from '@/lib/csv';
import { cargarDocumentosReporte } from '@/lib/documentosReporteServidor';
import { analizarMision, nombreDoc, nombrePais } from '@/lib/documentosReporte';
import type { ItemExpediente } from '@/lib/documentos';
import { leerFiltros } from '@/lib/reportes';
import { fechaHoraBolivia } from '@/lib/programa';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes. celdaCsv neutraliza fórmulas (R1, QA-R9).
const celda = celdaCsv;
const lista = (items: ItemExpediente[]) => items.map((i) => `${nombreDoc(i.documento)}${i.placa ? ` (${i.placa})` : ''}`).join(', ');

/** Exporta el expediente: un renglón por misión que salió de fábrica en el período. */
async function generar(peticion: Request) {
  const filtros = leerFiltros(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const { misiones, error } = await cargarDocumentosReporte(filtros.desde, filtros.hasta, { cliente: filtros.cliente, pais: filtros.pais });
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const encabezado = [
    'Misión', 'Cliente', 'Destino', 'País', 'Estado', 'Salida de fábrica', 'Documentos exigidos', 'Completo al salir',
    'Faltaba al salir', 'Completo hoy', 'Falta hoy',
  ];
  const lineas = misiones.map(analizarMision).map((a) => [
    a.mision.codigo, a.mision.cliente, a.mision.destino, nombrePais(a.mision.pais), a.entregada ? 'Entregada' : 'En curso',
    fechaHoraBolivia(a.mision.salida), a.mision.items.length,
    a.exigeAlSalir ? (a.completoAlSalir ? 'Sí' : 'No') : 'No exige', lista(a.faltabanAlSalir),
    a.completoHoy ? 'Sí' : 'No', lista(a.faltanHoy),
  ].map(celda).join(';'));
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="documentos-${filtros.desde}-a-${filtros.hasta}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
