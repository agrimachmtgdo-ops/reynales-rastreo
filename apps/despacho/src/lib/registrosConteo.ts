/**
 * Conteo físico con hora de corte: lo que se guardó después del corte, quién hizo cada paso y su Excel.
 *
 * Los libros del corte usan la hora en que se guardó cada registro. Un envasado de las 14:00 cargado a las 16:00 queda fuera y parece
 * un faltante: aquí se resta aparte. Son cuentas de lectura: no cambian la comparación cerrada ni las existencias.
 */
import { CATEGORIA_CONTEO, METODO_CONTEO, respaldoPartida, textoCerteza, type ConteoCorte, type PartidaConteo } from './confiabilidad.ts';
import { corteTexto } from './inventarioCorte.ts';
import { TIPOS_MOVIMIENTO } from './lotesProducidos.ts';

export type ClaseRegistro = 'tardio' | 'por_confirmar' | 'ajuste' | 'posterior';
export interface RegistroPosterior { nombre: string; tipo: string; clase: ClaseRegistro; estimada: boolean; kg: number; al_corte_kg: number; ocurrido_en: string | null; registrado_en: string; registrado_por: string | null }
export interface Anotacion { partida_id: string; nombre: string; responsable: string; es_reconteo: boolean; anotado_por: string | null; anotado_en: string; contado_kg: number | null; anulada_por: string | null; anulada_en: string | null }
/** conteo_corte_registros(). Con el conteo abierto, `ubicaciones` y `filas` llegan vacías: solo se sabe cuántos registros hay. */
export interface RegistrosConteo {
  tardios: number; por_confirmar: number; posteriores: number; ajustes: number;
  ubicaciones: { silo_id: string | null; lote_id: string | null; nombre: string; tardio_kg: number; por_confirmar_kg: number }[] | null;
  filas: RegistroPosterior[] | null; anotaciones: Anotacion[];
  abierto_por: string | null; abierto_en: string; cerrado_por: string | null; cerrado_en: string | null;
}
export const CLASE_REGISTRO: Record<ClaseRegistro, { texto: string; clase: string }> = {
  tardio: { texto: 'Tardío: ocurrió antes del corte', clase: 'oro' }, por_confirmar: { texto: 'Hora por confirmar', clase: 'oro' },
  ajuste: { texto: 'Ajuste posterior', clase: 'rojo' }, posterior: { texto: 'Ocurrió después del corte', clase: '' },
};
const r1 = (n: number) => Math.round(n * 10) / 10;

export interface Explicacion { tardio_kg: number; por_confirmar_kg: number; sin_explicar_kg: number; explicada: boolean }
/** Diferencia que queda al sumar a los libros lo tardío. Null si no hay nada tardío ni por confirmar en esa ubicación. */
export function explicarDiferencia(p: Pick<PartidaConteo, 'silo_id' | 'lote_id' | 'contado_kg' | 'teorico_kg'>, r: RegistrosConteo | null, criterioPct: number): Explicacion | null {
  const u = r?.ubicaciones?.find((x) => (p.silo_id ? x.silo_id === p.silo_id : p.lote_id != null && x.lote_id === p.lote_id));
  if (!u || p.contado_kg == null || p.teorico_kg == null) return null;
  const libros = Number(p.teorico_kg) + Number(u.tardio_kg), resto = r1(Number(p.contado_kg) - libros);
  return { tardio_kg: Number(u.tardio_kg), por_confirmar_kg: Number(u.por_confirmar_kg), sin_explicar_kg: resto, explicada: Number(u.tardio_kg) !== 0 && Math.abs(resto) <= Math.max(0.5, (Math.abs(libros) * criterioPct) / 100) };
}
/** Quién pasó al sistema el dato de la planilla: puede no ser quien contó. */
export const anotadoPor = (r: RegistrosConteo | null, partida: string) => r?.anotaciones.find((a) => a.partida_id === partida)?.anotado_por ?? null;

/** Hojas del Excel de un conteo cerrado. */
export function hojasConteo(v: ConteoCorte, r: RegistrosConteo | null, empresa: string) {
  const c = v.conteo!, corte = `Corte: ${corteTexto(c.corte)} (hora de La Paz)`;
  const n = (x: number | null | undefined) => (x == null ? null : Number(x)), hora = (x: string | null | undefined) => (x ? corteTexto(x) : null);
  return [
    {
      nombre: 'Comparación', titulo: [`${empresa} · Conteo físico y diferencias`, `${corte}. Abrió: ${r?.abierto_por ?? 'sin dato'}. Cerró: ${r?.cerrado_por ?? 'sin dato'}, ${hora(c.cerrado_en) ?? 'sin hora'}`],
      encabezado: ['Ubicación', 'Clase', 'Producto', 'Contado (kg)', 'Unidades', 'Existencia y confiabilidad', 'En libros al corte (kg)', 'Diferencia (kg)', 'Registros tardíos (kg)', 'Diferencia sin explicar (kg)', 'Hora por confirmar (kg)',
        'Pide reconteo', 'Reconteo (kg)', 'Recontó', 'Hora del reconteo', 'Cómo se midió', 'Contó', 'Anotó', 'Anotado', 'Causa', 'Respaldo', 'Decisión de Gerencia'],
      anchos: [20, 18, 30, 14, 10, 20, 16, 14, 14, 16, 14, 12, 14, 20, 18, 44, 20, 20, 18, 26, 20, 24],
      filas: v.partidas.map((p) => { const e = explicarDiferencia(p, r, c.criterio_reconteo_pct); return [p.nombre, CATEGORIA_CONTEO[p.categoria] ?? p.categoria, p.producto, n(p.contado_kg), n(p.unidades), textoCerteza(p).texto, n(p.teorico_kg), n(p.diferencia_kg),
        e?.tardio_kg ?? 0, e ? e.sin_explicar_kg : n(p.diferencia_kg), e?.por_confirmar_kg ?? 0, p.recontar ? 'Sí' : 'No', n(p.reconteo?.contado_kg), p.reconteo?.responsable ?? null, hora(p.reconteo?.contado_en),
        [METODO_CONTEO[p.metodo] ?? p.metodo, ...respaldoPartida(p), p.nota].filter(Boolean).join('. '), p.responsable, anotadoPor(r, p.id), hora(p.registrado_en), null, null, null]; }),
    },
    {
      nombre: 'Registros después del corte', titulo: ['Movimientos guardados después del corte', corte],
      encabezado: ['Ubicación', 'Situación', 'Movimiento', 'Kilos', 'Kilos de antes del corte', 'Ocurrió', 'Hora estimada por el turno', 'Se guardó', 'Registró'], anchos: [20, 32, 22, 12, 16, 18, 16, 18, 24],
      filas: (r?.filas ?? []).map((f) => [f.nombre, CLASE_REGISTRO[f.clase].texto, TIPOS_MOVIMIENTO[f.tipo] ?? f.tipo, n(f.kg), n(f.al_corte_kg), hora(f.ocurrido_en), f.estimada ? 'Sí' : 'No', hora(f.registrado_en), f.registrado_por]),
    },
    {
      nombre: 'Sin contar', titulo: ['Con saldo en libros y sin contar', corte], encabezado: ['Ubicación', 'En libros al corte (kg)'], anchos: [30, 20], filas: v.sin_contar.map((x) => [x.nombre, n(x.teorico_kg)]),
    },
    {
      nombre: 'Anotaciones', titulo: ['Todas las anotaciones, también las reemplazadas', corte], encabezado: ['Ubicación', 'Contado (kg)', 'Vuelta', 'Contó', 'Anotó', 'Anotado', 'Reemplazada por', 'Reemplazada'], anchos: [20, 14, 12, 22, 22, 18, 22, 18],
      filas: (r?.anotaciones ?? []).map((a) => [a.nombre, n(a.contado_kg), a.es_reconteo ? 'Reconteo' : 'Primera', a.responsable, a.anotado_por, hora(a.anotado_en), a.anulada_por, hora(a.anulada_en)]),
    },
    {
      nombre: 'Cómo leerlo', titulo: ['Cómo leer este reporte'], encabezado: ['Columna', 'Significado'], anchos: [32, 110],
      filas: [
        ['En libros al corte', 'Lo que el sistema tenía guardado a la hora exacta del corte. Lo guardado después no entra, aunque haya ocurrido antes.'],
        ['Registros tardíos', 'Movimientos que ocurrieron antes del corte y se guardaron después. Si un turno cruza el corte, su parte anterior se calcula en proporción al tiempo.'],
        ['Diferencia sin explicar', 'Contado menos libros, después de sumar los registros tardíos. Es lo que hay que investigar.'],
        ['Hora por confirmar', 'Guardados después del corte sin una hora real anotada. No se restan: pregunte a quien los registró.'],
        ['Contó y Anotó', 'Quien contó en planta y el usuario que pasó el dato al sistema.'],
        ['Causa, Respaldo y Decisión', 'En blanco, para completar. Este archivo no cambia ninguna existencia.'],
      ],
    },
  ];
}
