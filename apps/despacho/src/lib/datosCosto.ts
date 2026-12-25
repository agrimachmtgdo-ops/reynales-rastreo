import { celdaCsv } from '@/lib/csv';
import { presentacionTexto, type Presentacion } from '@/lib/turnos';

/** Etapa 2: datos de planta para el costo por tonelada (turno_datos_costo / lote_datos_costo en la base). */
export interface DatosCosto {
  turnos: { id: string; fecha: string; linea: string; turno: string | null; estado: string }[];
  horas_programadas: number;
  minutos_parada: number;
  paradas: number;
  horas_efectivas: number;
  consumo: { silo: string | null; material: string; clase: string | null; kg: number }[];
  consumo_kg: number;
  mermas: { motivo: string | null; grupo: string | null; kg: number }[];
  merma_kg: number;
  envasado: { producto: string | null; presentacion: Presentacion | null; kg: number; bolsas: number | null; liberado_kg: number }[];
  envasado_kg: number;
  liberado_kg: number;
  bolsas: number;
  energia: { equipo: string; apertura: number | null; cierre: number | null; kwh: number | null; incompletas: number }[];
  kwh: number | null;
  kg_h_efectivo: number | null;
  rendimiento_pct: number | null;
  /** Encargo B (migración 20280217000100): horas reales del turno (apertura a cierre), horas de horómetro y la salida
   * que cuenta (al silo en harina, envasado en soya). Sin la migración no vienen. */
  horas_turno?: number;
  horas_horometro?: number | null;
  horometro?: { equipo: string; horas: number }[];
  salida_kg?: number;
  lote?: { codigo: string; estado: string; producto: string | null; envasado_kg: number; bolsas: number; liberado_kg: number };
}

export const GRUPO_MERMA: Record<string, string> = {
  descarte: 'Descarte (valoración por validar)', his_ext: 'HIS-EXT', partido: 'Partido', reproceso: 'Reproceso (vuelve a la línea)', harina: 'Harina',
};

/** Número para Excel en español: coma decimal, sin separador de miles. */
const num = (n: number | null | undefined) => (n == null ? '' : String(Number(n)).replace('.', ','));

/**
 * Filas del CSV en el orden de la hoja «Lote» de la plantilla de costo: soya ingresada, harina liberada,
 * energía, bolsas y horas; después el detalle (consumo por silo, mermas, envasado y paradas).
 */
export function csvDatosCosto(d: DatosCosto, titulo: string, porDeclarar = 0): string {
  const filas: (string | number | null)[][] = [
    ['Datos para el costo', titulo, '', ''],
    ['Turnos', d.turnos.map((t) => `${t.fecha} ${t.linea} ${t.turno ?? ''} (${t.estado})`).join(' | '), '', ''],
    [],
    ['Concepto', 'Cantidad', 'Unidad', 'Detalle'],
    ['Soya ingresada (consumo)', num(d.consumo_kg), 'kg', 'Todo lo consumido de los silos, sin lo anulado'],
    ['Harina liberada', num(d.lote ? d.lote.liberado_kg : d.liberado_kg), 'kg', d.lote ? `Lote ${d.lote.codigo} (${d.lote.estado})` : 'Envasado en lotes liberados por calidad'],
    ['Energía', num(d.kwh), 'kWh', d.kwh == null ? 'Sin lecturas completas de apertura y cierre' : 'Lectura de cierre − lectura de apertura'],
    ['Bolsas', num(d.lote ? d.lote.bolsas : d.bolsas), 'unidades', d.lote ? `Lote ${d.lote.codigo}` : 'Envasado del turno'],
    ['Horas programadas', num(d.horas_programadas), 'h', d.horas_turno != null ? 'Horario de la plantilla (referencia)' : ''],
    ...(d.horas_turno != null ? [['Horas del turno', num(d.horas_turno), 'h', 'Apertura (o «la línea corrió desde») a cierre']] : []),
    ...(d.horas_horometro != null ? [['Horas de horómetro', num(d.horas_horometro), 'h', (d.horometro ?? []).map((x) => `${x.equipo} ${num(x.horas)} h`).join(' · ')]] : []),
    ['Paradas', num(d.minutos_parada), 'min', `${d.paradas} parada${d.paradas === 1 ? '' : 's'}${d.horas_turno != null ? ' · solo lo que cae dentro del turno' : ''}`],
    ['Horas efectivas', num(d.horas_efectivas), 'h', d.horas_turno != null ? 'Horas del turno − paradas' : 'Programadas − paradas'],
    ['Envasado total', num(d.envasado_kg), 'kg', ''],
    ...(d.salida_kg != null ? [['Salida del turno', num(d.salida_kg), 'kg', 'Al silo en harina; envasado en las demás líneas']] : []),
    ['Mermas (sin reproceso)', num(d.merma_kg), 'kg', ''],
    ['Kg por hora efectiva', num(d.kg_h_efectivo), 'kg/h', d.salida_kg != null ? 'Salida ÷ horas efectivas' : 'Envasado ÷ horas efectivas'],
    ...(porDeclarar > 0 ? [['HIS-EXT por declarar', num(porDeclarar), 'kg', 'Consumo pendiente: el costo de materia prima es provisional']] : []),
    porDeclarar > 0 ? ['Rendimiento', '', '%', 'Provisional: faltan consumos por declarar'] : ['Rendimiento', num(d.rendimiento_pct), '%', d.salida_kg != null ? 'Salida ÷ consumo' : 'Envasado ÷ consumo'],
    [],
    ['Consumo por silo', '', '', ''],
    ...d.consumo.map((c) => [`${c.silo ?? 'Sin silo'} · ${c.material}`, num(c.kg), 'kg', c.clase ?? '']),
    [],
    ['Mermas por motivo', '', '', ''],
    ...d.mermas.map((m) => [m.motivo ?? 'Sin motivo', num(m.kg), 'kg', GRUPO_MERMA[m.grupo ?? ''] ?? m.grupo ?? '']),
    [],
    ['Envasado por presentación', '', '', ''],
    ...d.envasado.map((e) => [`${e.producto ?? ''} · ${presentacionTexto(e.presentacion)}`, num(e.kg), 'kg', e.bolsas ? `${e.bolsas} bolsas · liberado ${num(e.liberado_kg)} kg` : `liberado ${num(e.liberado_kg)} kg`]),
    [],
    ['Energía por equipo', '', '', ''],
    ...d.energia.map((e) => [e.equipo, num(e.kwh), 'kWh', `Apertura ${num(e.apertura)} · cierre ${num(e.cierre)}${e.incompletas ? ' · lecturas incompletas' : ''}`]),
  ];
  return '﻿' + filas.map((f) => f.map(celdaCsv).join(';')).join('\r\n');
}

/** Respuesta CSV para descargar (Excel en español). */
export function respuestaCsv(texto: string, archivo: string): Response {
  return new Response(texto, {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="${archivo}"`,
      'Cache-Control': 'no-store',
    },
  });
}
