/**
 * Fase 1 · E · Hojas del Excel y del CSV de los reportes del acopio (sin dependencias del servidor: las prueba
 * pruebas/acopioReportes.test.ts). El libro se arma con lib/xlsx.ts (números como números, para que Excel sume).
 *
 * Liquidaciones: una fila por microlote con las columnas del libro Excel de liquidaciones que se usa hoy
 * (Compras_Liquidaciones: fecha, productor, boleta, calibre, % de cada rubro, peso líquido, P/U, descuentos, total
 * descontado, importe, T.C. y estado). El orden exacto de las columnas del libro está por confirmar con Ronald.
 */
import type { Celda, Hoja } from './xlsx.ts';
import { celdaCsv } from './csv.ts';
import { textoEstado } from './acopioCalidad.ts';
import { MONEDAS, numeroLiquidacion, RECLASIFICACIONES, textoEstadoLiquidacion } from './acopioLiquidacion.ts';
import { numeroComprobante, textoMedio, TIPOS_PAGO } from './acopioPagos.ts';
import {
  AGRUPACIONES, agruparRecepcion, antiguedadSaldos, calidadPromedio, columnasLiquidacion, descuentoKgLinea, fechaTexto, kgPorCalibre,
  microlotesPorEstado, pagosPorMedio, REPORTES, saldosPorProductor, TEXTO_VENCIMIENTO, totalesLiquidaciones, totalesRecepcion, vencimiento,
  type FiltrosAcopio, type FilaCalidad, type FilaLiquidacion, type FilaMicrolote, type FilaPago, type FilaRecepcion, type FilaSaldo,
} from './acopioReportes.ts';

export type DatosReporte =
  | { reporte: 'recepcion'; filas: FilaRecepcion[]; microlotes: FilaMicrolote[] }
  | { reporte: 'calidad'; filas: FilaCalidad[] }
  | { reporte: 'microlotes'; filas: FilaMicrolote[] }
  | { reporte: 'liquidaciones'; filas: FilaLiquidacion[] }
  | { reporte: 'saldos'; filas: FilaSaldo[] }
  | { reporte: 'pagos'; filas: FilaPago[] };

/** Lo que va en el título de cada hoja: empresa, filtros en palabras, quién y cuándo. */
export type ContextoHojas = { empresa: string; filtros: string; emitido: string };

const monedaTexto = (m: string) => MONEDAS[m as keyof typeof MONEDAS]?.simbolo ?? m;
const cts = (n: number) => Math.round(n) / 100;
const siNo = (b: boolean) => (b ? 'Sí' : 'No');
const NOMBRE_RUBRO: Record<string, string> = {
  humedad: 'Humedad', dano_mayor: 'Daño mayor', dano_menor: 'Daño menor', impurezas: 'Impurezas', impurezas_criticas: 'Impurezas críticas',
};
export const nombreRubro = (r: string) => NOMBRE_RUBRO[r] ?? (r.charAt(0).toUpperCase() + r.slice(1)).replace(/_/g, ' ');

/** Filtros en palabras para el título: «Del 13/11/2026 al 13/12/2026 · Productor: … · Calibre: …». */
export function textoFiltrosAcopio(f: FiltrosAcopio, nombres: { productor?: string | null; calibre?: string | null }): string {
  return [
    f.reporte === 'saldos' ? 'Saldos a hoy' : `Del ${fechaTexto(f.desde)} al ${fechaTexto(f.hasta)}`,
    nombres.productor ? `Productor: ${nombres.productor}` : null,
    f.zona ? `Comunidad o zona: ${f.zona}` : null,
    nombres.calibre && f.reporte !== 'saldos' && f.reporte !== 'pagos' ? `Calibre: ${nombres.calibre}` : null,
  ].filter(Boolean).join(' · ');
}

/** Las hojas del libro de un reporte y la hoja que va al CSV (el detalle). */
export function hojasReporte(d: DatosReporte, f: FiltrosAcopio, c: ContextoHojas): { hojas: Hoja[]; csv: Hoja } {
  const titulo = (sub: string) => [`${c.empresa} · ${REPORTES[d.reporte].titulo}${sub ? ` · ${sub}` : ''}`, c.filtros, c.emitido];
  switch (d.reporte) {
    case 'recepcion': {
      const t = totalesRecepcion(d.filas);
      const grupos = agruparRecepcion(d.filas, f.agrupar);
      const resumen: Hoja = {
        nombre: 'Resumen', titulo: titulo(AGRUPACIONES[f.agrupar]),
        encabezado: [AGRUPACIONES[f.agrupar].replace(/^Por /, '').replace(/^./, (x) => x.toUpperCase()), 'Boletas', 'Productores', 'Sacos', 'Neto (kg)', '% del neto'],
        filas: [
          ...grupos.map((g) => [g.etiqueta, g.boletas, g.productores, g.sacos, g.netoKg, g.pct]),
          ['Total', t.boletas, t.productores, t.sacos, t.netoKg, t.netoKg > 0 ? 100 : 0],
        ],
        anchos: [34, 10, 12, 10, 14, 11],
      };
      const calibres: Hoja = {
        nombre: 'Por calibre', titulo: titulo('Kg por calibre (microlotes sin anular)'),
        encabezado: ['Calibre', 'Microlotes', 'Kg', '% de los kg'],
        filas: kgPorCalibre(d.microlotes).map((x) => [x.calibre, x.microlotes, x.kg, x.pct]),
        anchos: [16, 12, 14, 12],
      };
      const boletas: Hoja = {
        nombre: 'Boletas', titulo: titulo('Detalle por boleta (las anuladas no suman)'),
        encabezado: ['Fecha', 'Boleta', 'Productor', 'Código', 'Comunidad o zona', 'Municipio', 'Sacos', 'Bruto (kg)', 'Tara (kg)', 'Neto (kg)',
          'Kg en microlotes', 'Microlotes', 'Calibres', 'Estado'],
        filas: d.filas.map((b) => [fechaTexto(b.fecha), b.numero, b.productor, b.codigo_productor, b.zona, b.municipio, b.sacos, b.bruto_kg, b.tara_kg,
          b.neto_kg, b.kg_microlotes, b.microlotes, b.calibres, b.anulada ? 'Anulada' : 'Válida']),
        anchos: [12, 10, 28, 10, 20, 16, 8, 11, 10, 11, 14, 11, 14, 10],
      };
      return { hojas: [resumen, calibres, boletas], csv: boletas };
    }
    case 'calidad': {
      const prod = calidadPromedio(d.filas, 'productor');
      const zona = calidadPromedio(d.filas, 'zona');
      const enc = (primera: string) => [primera, 'Muestras', 'Kg', ...prod.rubros.map((r) => `${r.nombre} (${r.unidad})`)];
      const fila = (g: { etiqueta: string; muestras: number; kg: number; valores: Record<string, number | null> }): Celda[] =>
        [g.etiqueta, g.muestras, g.kg, ...prod.rubros.map((r) => g.valores[r.rubro])];
      const anchos = [32, 10, 12, ...prod.rubros.map(() => 14)];
      const porProductor: Hoja = { nombre: 'Por productor', titulo: titulo('Promedio ponderado por kg'), encabezado: enc('Productor'), filas: [...prod.grupos.map(fila), fila(prod.total)], anchos };
      const porZona: Hoja = { nombre: 'Por zona', titulo: titulo('Promedio ponderado por kg'), encabezado: enc('Comunidad o zona'), filas: [...zona.grupos.map(fila), fila(zona.total)], anchos };
      const detalle: Hoja = {
        nombre: 'Detalle', titulo: titulo('Un rubro por fila'),
        encabezado: ['Fecha', 'Boleta', 'Microlote', 'Productor', 'Código', 'Comunidad o zona', 'Calibre', 'Kg', 'Análisis de', 'Rubro', 'Valor', 'Unidad'],
        filas: d.filas.map((x) => [fechaTexto(x.fecha), x.boleta_numero, x.microlote, x.productor, x.codigo_productor, x.zona, x.calibre, x.kg,
          x.origen === 'microlote' ? 'Microlote' : 'Boleta', x.nombre, x.valor, x.unidad]),
        anchos: [12, 10, 16, 28, 10, 20, 9, 11, 12, 20, 10, 8],
      };
      return { hojas: [porProductor, porZona, detalle], csv: detalle };
    }
    case 'microlotes': {
      const estados: Hoja = {
        nombre: 'Por estado', titulo: titulo('Microlotes por estado'),
        encabezado: ['Estado', 'Microlotes', 'Kg'],
        filas: microlotesPorEstado(d.filas).map((x) => [textoEstado(x.estado), x.microlotes, x.kg]),
        anchos: [24, 12, 14],
      };
      const detalle: Hoja = {
        nombre: 'Microlotes', titulo: titulo('Detalle con aflatoxina'),
        encabezado: ['Fecha', 'Boleta', 'Microlote', 'Productor', 'Código', 'Comunidad o zona', 'Calibre', 'Kg', 'Estado', 'Requiere laboratorio',
          'Ubicación', 'Destino', 'Aflatoxina (ppb)', 'B1 (ppb)', 'Límite (ppb)', 'Dictamen', 'Fecha del resultado', 'Laboratorio', 'Certificado', 'Resultados', 'Muestra'],
        filas: d.filas.map((m) => [fechaTexto(m.fecha), m.boleta_numero, m.codigo, m.productor, m.codigo_productor, m.zona, m.calibre, m.kg, textoEstado(m.estado),
          siNo(m.requiere_laboratorio), m.ubicacion, m.destino, m.aflatoxina_ppb, m.aflatoxina_b1_ppb, m.limite_ppb,
          m.dictamen === 'fuera_limite' ? 'Fuera de límite' : m.dictamen === 'dentro_limite' ? 'Dentro del límite' : null,
          fechaTexto(m.resultado_fecha), m.laboratorio, m.certificado, m.resultados, m.muestra]),
        anchos: [12, 10, 16, 28, 10, 20, 9, 11, 22, 10, 16, 20, 12, 10, 11, 16, 12, 18, 14, 10, 8],
      };
      const retenidos: Hoja = { ...detalle, nombre: 'Retenidos', titulo: titulo('Retenidos (decide gerencia)'), filas: detalle.filas.filter((_, i) => d.filas[i]!.estado === 'retenido') };
      return { hojas: [estados, detalle, retenidos], csv: detalle };
    }
    case 'liquidaciones': {
      const { rubros, descuentos } = columnasLiquidacion(d.filas);
      const lineas: Hoja = {
        nombre: 'Liquidaciones', titulo: titulo('Una fila por microlote'),
        encabezado: ['Fecha', 'Liquidación', 'Estado', 'Productor', 'Código', 'CI o NIT', 'Comunidad o zona', 'Municipio', 'Boleta', 'Fecha boleta', 'Microlote',
          'Calibre declarado', 'Calibre liquidado', 'Reclasificación', 'Conteo', 'Peso líq. (kg)', ...rubros.map((r) => `% ${nombreRubro(r)}`), 'P/U', 'Moneda P/U',
          ...descuentos.map((x) => `Desc. ${x.nombre} (por kg)`), 'Total desc. (por kg)', 'Importe bruto', 'Descuentos', 'Importe', 'Moneda', 'T.C.',
          'Aprobada', 'Motivo de anulación'],
        filas: d.filas.map((l) => {
          const desc = new Map(l.descuentos.filter((x) => x.aplica).map((x) => [x.regla, x.monto_kg]));
          return [fechaTexto(l.fecha), numeroLiquidacion(l.numero), textoEstadoLiquidacion(l.estado), l.productor, l.codigo_productor, l.documento, l.zona,
            l.municipio, l.boleta_numero, fechaTexto(l.boleta_fecha), l.microlote, l.clase_declarada, l.clase_liquidada,
            RECLASIFICACIONES[l.reclasificacion as keyof typeof RECLASIFICACIONES] ?? l.reclasificacion, l.conteo, l.kg,
            ...rubros.map((r) => l.valores[r] ?? null), l.precio_kg ?? (l.tramos > 1 ? 'Varios' : null), l.precio_moneda ? monedaTexto(l.precio_moneda) : null,
            ...descuentos.map((x) => desc.get(x.regla) ?? null), descuentoKgLinea(l) || null, l.importe_bruto,
            Math.round((l.importe_bruto - l.importe) * 100) / 100, l.importe, monedaTexto(l.moneda), l.tipo_cambio,
            l.aprobado_en ? fechaTexto(l.aprobado_en) : null, l.anulada_motivo];
        }),
        anchos: [12, 11, 13, 28, 10, 12, 20, 16, 9, 12, 16, 10, 10, 14, 8, 12, ...rubros.map(() => 11), 9, 9, ...descuentos.map(() => 14), 12, 13, 12, 13, 8, 8, 12, 26],
      };
      const totales: Hoja = {
        nombre: 'Totales', titulo: titulo('Por estado y moneda (suma de las líneas)'),
        encabezado: ['Estado', 'Moneda', 'Liquidaciones', 'Kg', 'Importe bruto', 'Importe'],
        filas: totalesLiquidaciones(d.filas).map((x) => [textoEstadoLiquidacion(x.estado), monedaTexto(x.moneda), x.liquidaciones, x.kg, x.bruto, x.importe]),
        anchos: [14, 8, 14, 14, 15, 15],
      };
      return { hojas: [lineas, totales], csv: lineas };
    }
    case 'saldos': {
      const porProductor: Hoja = {
        nombre: 'Por productor', titulo: titulo('Saldos a hoy por productor'),
        encabezado: ['Productor', 'Código', 'Comunidad o zona', 'Moneda', 'Liquidaciones con saldo', 'Por pagar', 'A favor de la empresa', 'Neto', 'Vencido', 'Vence esta semana', 'Días de la más antigua'],
        filas: saldosPorProductor(d.filas).map((x) => [x.productor, x.codigo, x.zona, monedaTexto(x.moneda), x.cuentas, cts(x.porPagarCts), cts(x.aFavorCts), cts(x.netoCts),
          cts(x.vencidoCts), cts(x.venceSemanaCts), x.masAntigua]),
        anchos: [28, 10, 20, 8, 12, 14, 14, 14, 14, 14, 12],
      };
      const ant = antiguedadSaldos(d.filas);
      const antiguedad: Hoja = {
        nombre: 'Antigüedad', titulo: titulo('Saldo de las liquidaciones por días desde su aprobación'),
        encabezado: ['Moneda', 'Tramo', 'Liquidaciones', 'Saldo'],
        filas: ant.flatMap((a) => [
          ...a.tramos.map((t) => [monedaTexto(a.moneda), t.titulo, t.cuentas, cts(t.saldoCts)] as Celda[]),
          [monedaTexto(a.moneda), 'Total por pagar', a.tramos.reduce((x, t) => x + t.cuentas, 0), cts(a.porPagarCts)],
          [monedaTexto(a.moneda), 'Vencido', a.vencidas, cts(a.vencidoCts)],
          [monedaTexto(a.moneda), 'Vence esta semana', a.vencenSemana, cts(a.venceSemanaCts)],
          [monedaTexto(a.moneda), 'A favor de la empresa (anticipos y pagos sin aplicar)', null, cts(a.aFavorCts)],
          [monedaTexto(a.moneda), 'Neto a pagar', null, cts(a.netoCts)],
        ]),
        anchos: [8, 46, 14, 14],
      };
      const detalle: Hoja = {
        nombre: 'Detalle', titulo: titulo('Cada liquidación con saldo y cada pago o anticipo con algo a favor'),
        encabezado: ['Productor', 'Código', 'Comunidad o zona', 'Tipo', 'Documento', 'Fecha', 'Aprobada', 'Vence', 'Moneda', 'Monto', 'Saldo', 'Días', 'Vencimiento', 'Avisos'],
        filas: d.filas.map((s) => [s.productor, s.codigo_productor, s.zona, s.tipo === 'cuenta' ? 'Por pagar' : 'A favor de la empresa',
          s.tipo === 'cuenta' ? numeroLiquidacion(s.numero) : numeroComprobante(s.numero), fechaTexto(s.fecha), fechaTexto(s.aprobada), fechaTexto(s.vence_el),
          monedaTexto(s.moneda), cts(s.monto_cts), cts(s.saldo_cts), s.dias_antiguedad, s.tipo === 'cuenta' ? TEXTO_VENCIMIENTO[vencimiento(s.dias_vencida)] : null, s.avisos]),
        anchos: [28, 10, 20, 20, 12, 12, 12, 12, 8, 14, 14, 8, 18, 30],
      };
      return { hojas: [porProductor, antiguedad, detalle], csv: detalle };
    }
    case 'pagos': {
      const medios: Hoja = {
        nombre: 'Por medio', titulo: titulo('Pagos y anticipos vigentes por medio'),
        encabezado: ['Medio', 'Moneda', 'Pagos', 'Anticipos', 'Monto', 'Aplicado', 'A favor de la empresa'],
        filas: pagosPorMedio(d.filas).map((x) => [textoMedio(x.medio), monedaTexto(x.moneda), x.pagos, x.anticipos, cts(x.montoCts), cts(x.aplicadoCts), cts(x.disponibleCts)]),
        anchos: [16, 8, 9, 10, 14, 14, 16],
      };
      const detalle: Hoja = {
        nombre: 'Pagos', titulo: titulo('Detalle (los anulados no suman)'),
        encabezado: ['Fecha', 'Comprobante', 'Tipo', 'Productor', 'Código', 'Comunidad o zona', 'Medio', 'Referencia', 'Moneda', 'Monto', 'T.C.', 'Aplicado',
          'A favor de la empresa', 'Liquidaciones', 'Estado', 'Motivo de anulación', 'Observaciones'],
        filas: d.filas.map((p) => [fechaTexto(p.fecha), numeroComprobante(p.numero), TIPOS_PAGO[p.tipo as keyof typeof TIPOS_PAGO] ?? p.tipo, p.productor,
          p.codigo_productor, p.zona, textoMedio(p.medio), p.referencia, monedaTexto(p.moneda), cts(p.monto_cts), p.tipo_cambio, cts(p.aplicado_cts),
          cts(p.disponible_cts), p.liquidaciones, p.anulado ? 'Anulado' : 'Vigente', p.anulado_motivo, p.observaciones]),
        anchos: [12, 12, 20, 28, 10, 20, 14, 16, 8, 13, 8, 13, 14, 24, 10, 26, 26],
      };
      return { hojas: [medios, detalle], csv: detalle };
    }
  }
}

/** CSV para Excel en español: «;», decimales con coma, BOM para las tildes; título, encabezado y filas. */
export function csvDeHoja(h: Hoja): string {
  const celda = (v: Celda) => (typeof v === 'number' ? (Number.isFinite(v) ? String(v).replace('.', ',') : '')
    : typeof v === 'boolean' ? (v ? 'Sí' : 'No') : celdaCsv(v));
  const lineas = [...(h.titulo ?? []).map((t) => celdaCsv(t)), '', h.encabezado.map(celdaCsv).join(';'), ...h.filas.map((f) => f.map(celda).join(';'))];
  return `﻿${lineas.join('\r\n')}\r\n`;
}

/** «acopio-liquidaciones-2026-11-14-a-2026-12-13» (sin extensión). */
export const nombreArchivo = (f: FiltrosAcopio, hoy: string) =>
  f.reporte === 'saldos' ? `acopio-saldos-${hoy}` : `acopio-${f.reporte}-${f.desde}-a-${f.hasta}`;
