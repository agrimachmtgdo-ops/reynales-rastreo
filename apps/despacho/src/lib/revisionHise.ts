/**
 * Revisión de turnos de harina integral (HISE): cuentas puras de la pantalla «Revisar turno». Con consumos por declarar el
 * balance es provisional y no se muestran rendimientos ni diferencias. La base aplica las mismas reglas al aprobar
 * (alertas_rojas_turno_interna, migración 20280716000100).
 */
import type { ConciliacionHisExt } from './conciliacionHis.ts';
import type { HisExtTurno } from './hisExt.ts';
import type { EnergiaTurno, EstimadoTurno } from './estimado.ts';
import type { CategoriaHoras, OrigenTurno, SiloComprobado } from './origenProduccion.ts';
import type { AlertaTurno } from './revisionTurno.ts';

export type MetodoConsumo = 'pesado' | 'sacos' | 'big_bags' | 'estimado' | 'sin_respaldo';
export interface Determinacion { metodo: MetodoConsumo; unidades: number | null; peso_unidad_kg: number | null; fundamento: string | null; por: string | null; en: string }
export interface ConsumoRevision {
  id: string; clase: 'materia_prima' | 'subproducto' | 'aditivo'; kg: number; silo: string | null; silo_nombre?: string | null; estimada: boolean; calculada: boolean;
  nota: string | null; registrado_en: string; registrado_por: string | null; producto: string | null; lotes: string[]; metodo: Determinacion | null;
}
export interface SiloRevision {
  silo: string; capacidad_kg: number | null; antes_kg: number; turno_kg: number; otros_turnos_kg: number; envasado_kg: number; ajustes_kg: number; saldo_kg: number;
  turnos: { turno_id: string; fecha: string; nombre: string | null; kg: number }[];
}
export interface LoteRevision {
  lote_id: string; codigo: string; estado: string; silo: string | null; turno_kg: number; saldo_kg: number; total_kg: number; turnos: number; envasado_kg: number;
  envasados: { lote_id: string; codigo: string; estado: string; kg: number; saldo_kg: number; retenido_kg: number | null; disponible_kg: number | null; impedimento: string | null }[];
}
export interface AvanceRevision { id: string; clave: string; estado: 'borrador' | 'en_gestion' | 'sin_respaldo' | 'justificado' | 'declarado'; responsable: string | null; nota: string | null; datos: Record<string, string> | null; por: string | null; en: string }
export interface ConstanciaHis { nota: string | null; registrado_kg: number; por: string | null; en: string; anulado_en: string | null; anulado_por: string | null; motivo: string | null }
/** turno_revision_ver en la base: todo lo que necesita la pantalla, en una lectura. */
export interface RevisionHise {
  aplica: boolean; his_ext_por_registro: boolean; his_ext: HisExtTurno | null; rechaza: string | null; opera: boolean; avanza: boolean; aprobado: boolean; justifica: boolean;
  proceso: { inicial_kg: number | null; final_kg: number | null }; faltante_kg: number | null;
  conciliacion: ConciliacionHisExt | null;
  equipos: { id: string; nombre: string; oficial: boolean; en_pruebas: boolean; lectura: boolean }[];
  consumos: ConsumoRevision[]; silos: SiloRevision[]; lotes: LoteRevision[]; avances: AvanceRevision[]; constancias: ConstanciaHis[];
}

const r1 = (n: number) => Math.round(n * 10) / 10 + 0;
/** Kilos con su decimal cuando lo tienen: 1.234,5 kg. */
export const kg1 = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const n1 = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });

export const pendienteHis = (v: RevisionHise) => (v.his_ext_por_registro ? Math.max(0, Number(v.his_ext?.pendiente_kg ?? 0)) : 0);
/** HIS-EXT marcado como dato histórico sin respaldo: sigue impidiendo aprobar. */
/** Nadie dijo si se usó HIS-EXT y en libros no hay saldo: falta la respuesta, no unos kilos. */
export const hisSinRespuesta = (v: RevisionHise) => pendienteHis(v) <= 0 && !!v.his_ext?.entrega?.sin_declarar;
export const hisSinRespaldo = (v: RevisionHise) => pendienteHis(v) > 0 && ultimoAvance(v, 'his_ext')?.estado === 'sin_respaldo';
/** Último avance guardado de una observación (los borradores no cuentan). */
export const ultimoAvance = (v: RevisionHise, clave: string) => v.avances.find((a) => a.clave === clave && a.estado !== 'borrador') ?? null;
export const borradorHis = (v: RevisionHise) => (pendienteHis(v) > 0 ? v.avances.find((a) => a.clave === 'his_ext' && a.estado === 'borrador')?.datos ?? null : null);

// ───────────── C · Consumos ─────────────
export type EstadoConsumo = { texto: string; clase: '' | 'verde' | 'oro' | 'rojo' };
/** Cómo se conoce la cantidad. Sin dato se dice que falta: no se supone que se pesó. */
export function metodoConsumo(c: Pick<ConsumoRevision, 'calculada' | 'metodo' | 'estimada' | 'nota'>): { texto: string; detalle: string | null; estado: EstadoConsumo } {
  if (c.calculada) return { texto: 'Cálculo por receta', detalle: 'Con el rendimiento teórico', estado: { texto: 'Calculada', clase: '' } };
  const m = c.metodo;
  if (!m) return c.estimada ? { texto: 'Estimación', detalle: c.nota, estado: { texto: 'Estimada', clase: 'oro' } } : { texto: 'Sin indicar', detalle: c.nota, estado: { texto: 'Falta el método', clase: 'oro' } };
  const cuenta = m.unidades != null && m.peso_unidad_kg != null ? `${n1(m.unidades)} × ${n1(m.peso_unidad_kg)} kg` : null;
  const detalle = [cuenta, m.fundamento].filter(Boolean).join(' · ') || null;
  if (m.metodo === 'pesado') return { texto: 'Pesaje real', detalle, estado: { texto: 'Registrada', clase: 'verde' } };
  if (m.metodo === 'sacos') return { texto: 'Conteo de sacos', detalle, estado: { texto: 'Registrada', clase: 'verde' } };
  if (m.metodo === 'big_bags') return { texto: 'Conteo de big bags', detalle, estado: { texto: 'Registrada', clase: 'verde' } };
  if (m.metodo === 'estimado') return { texto: 'Estimación', detalle, estado: { texto: 'Estimada', clase: 'oro' } };
  return { texto: 'Sin respaldo', detalle, estado: { texto: 'Sin respaldo', clase: 'rojo' } };
}
/** Participación en la mezcla. Con consumos por declarar no se calcula: el total todavía no se conoce. */
export function participacion(v: RevisionHise, kg: number): number | null {
  const total = v.consumos.reduce((s, c) => s + Number(c.kg), 0);
  return pendienteHis(v) > 0 || total <= 0 ? null : r1((kg / total) * 100);
}
export const faltaMetodo = (c: ConsumoRevision) => !c.calculada && !c.metodo && !c.estimada;

// ───────────── F · Balance ─────────────
export type EstadoBalance = 'abierto' | 'provisional' | 'desviacion' | 'calculado' | 'comprobado';
export interface BalanceHise {
  estado: EstadoBalance; ingredientesKg: number; hisKg: number; soyaKg: number; entraKg: number; pendienteKg: number; necesariaKg: number | null;
  produccionKg: number; variacionProcesoKg: number | null; mermaKg: number; perdidaPrevistaKg: number;
  /** null con consumos por declarar: no se presenta. */
  diferenciaKg: number | null; diferenciaPct: number | null; rendimientoPct: number | null; semaforo: 'verde' | 'ambar' | 'rojo' | 'gris'; rojoDesdePct: number; rendimientoTeorico: number | null;
}
/**
 * Entró = producción + merma comprobada + pérdida prevista + variación de proceso + diferencia. La pérdida prevista sale del
 * rendimiento teórico y no es una merma medida; la merma registrada es parte de ella y no se suma dos veces.
 */
export function balanceHise({ v, estimado, produccionKg, mermaKg, toleranciaPct, comprobada = false, abierto = false, margenPct = 2 }: {
  v: RevisionHise; estimado: EstimadoTurno | null; produccionKg: number; mermaKg: number; toleranciaPct: number; comprobada?: boolean; abierto?: boolean; margenPct?: number;
}): BalanceHise {
  const suma = (f: (c: ConsumoRevision) => boolean) => r1(v.consumos.filter(f).reduce((s, c) => s + Number(c.kg), 0));
  const ingredientesKg = suma((c) => c.clase === 'aditivo'), hisKg = suma((c) => c.clase === 'subproducto'), soyaKg = suma((c) => c.clase === 'materia_prima');
  const entraKg = r1(ingredientesKg + hisKg + soyaKg);
  const teorico = estimado?.rendimiento_teorico_kg_t != null ? Number(estimado.rendimiento_teorico_kg_t) : null;
  const pendienteKg = pendienteHis(v);
  const ini = v.proceso.inicial_kg, fin = v.proceso.final_kg;
  const variacionProcesoKg = ini != null && fin != null ? r1(Number(fin) - Number(ini)) : null;
  const perdidaPrevistaKg = r1(Math.max(0, (hisKg + soyaKg) * (1 - (teorico ?? 1000) / 1000) - mermaKg));
  const dif = r1(entraKg - produccionKg - mermaKg - perdidaPrevistaKg - (variacionProcesoKg ?? 0));
  const pct = entraKg > 0 ? r1((dif / entraKg) * 100) : null;
  const rojoDesdePct = toleranciaPct + margenPct;
  const parcial = pendienteKg > 0 || abierto || entraKg <= 0;
  const a = Math.abs(pct ?? 0);
  const semaforo = parcial ? 'gris' : a <= toleranciaPct ? 'verde' : a <= rojoDesdePct ? 'ambar' : 'rojo';
  return {
    estado: abierto ? 'abierto' : pendienteKg > 0 ? 'provisional' : semaforo === 'rojo' || semaforo === 'ambar' ? 'desviacion' : comprobada ? 'comprobado' : 'calculado',
    ingredientesKg, hisKg, soyaKg, entraKg, pendienteKg, necesariaKg: estimado?.materia_prima_kg != null ? r1(Number(estimado.materia_prima_kg) + ingredientesKg) : null,
    produccionKg, variacionProcesoKg, mermaKg, perdidaPrevistaKg, diferenciaKg: parcial ? null : dif, diferenciaPct: parcial ? null : pct,
    rendimientoPct: parcial ? null : r1((produccionKg / entraKg) * 100), semaforo, rojoDesdePct, rendimientoTeorico: teorico,
  };
}
export const TEXTO_BALANCE: Record<EstadoBalance, { sello: string; clase: 'verde' | 'ambar' | 'rojo' | 'gris'; texto: string }> = {
  abierto: { sello: 'Turno abierto', clase: 'gris', texto: 'El balance se calcula al cerrar el turno.' },
  provisional: { sello: 'Provisional', clase: 'ambar', texto: 'Balance provisional. Existen consumos pendientes de declaración.' },
  desviacion: { sello: 'Con desviación', clase: 'rojo', texto: 'Los consumos están completos y las cantidades no cuadran: revise pesajes, horas y producto en proceso antes de decidir.' },
  calculado: { sello: 'Completo, sin comprobar', clase: 'gris', texto: 'La soya y la producción salen del rendimiento teórico y de las horas: el balance cuadra por construcción y no demuestra la eficiencia del turno.' },
  comprobado: { sello: 'Conciliado', clase: 'verde', texto: 'Consumos completos y silo con control físico antes y después.' },
};
/** De dónde sale cada número, para auditoría. El cociente parcial se muestra solo aquí y no es un rendimiento. */
export function detalleMatematico(b: BalanceHise, e: EstimadoTurno | null): { concepto: string; cuenta: string; resultado: string }[] {
  const ext = e?.extrusoras ?? [];
  const f = Number(e?.factor ?? 1);
  const filas = [{ concepto: 'Producción estimada', cuenta: ext.map((x) => `${n1(x.marcha_h)} h × ${n1(x.capacidad_kg_h)} kg/h × ${f.toLocaleString('es-BO')}`).join(' + ') || 'Sin horas', resultado: kg1(b.produccionKg) }];
  if (b.rendimientoTeorico && e?.materia_prima_kg != null) {
    filas.push({ concepto: 'Soya y HIS-EXT necesarios', cuenta: `(${n1(b.produccionKg)} − ${n1(b.ingredientesKg)}) ÷ ${(b.rendimientoTeorico / 1000).toLocaleString('es-BO')}`, resultado: kg1(Number(e.materia_prima_kg)) });
    filas.push({ concepto: 'Soya asentada', cuenta: `${n1(Number(e.materia_prima_kg))} − ${n1(b.hisKg)} de HIS-EXT${b.pendienteKg > 0 ? ` − ${n1(b.pendienteKg)} por declarar` : ''}`, resultado: kg1(b.soyaKg) });
  }
  filas.push({ concepto: 'Pérdida prevista', cuenta: `${n1(b.hisKg + b.soyaKg)} × ${n1(100 - Number(b.rendimientoTeorico ?? 1000) / 10)} %${b.mermaKg > 0 ? ` − ${n1(b.mermaKg)} de merma registrada` : ''}`, resultado: kg1(b.perdidaPrevistaKg) });
  if (b.entraKg > 0) {
    const parcial = b.pendienteKg > 0;
    filas.push({ concepto: parcial ? 'Cociente parcial (no es un rendimiento)' : 'Producción ÷ materia prima', cuenta: `${n1(b.produccionKg)} ÷ ${n1(b.entraKg)}${parcial ? ', sin los consumos por declarar' : ''}`, resultado: `${n1(r1((b.produccionKg / b.entraKg) * 100))} %` });
  }
  return filas;
}

// ───────────── B · Extrusoras ─────────────
export interface FilaEquipo {
  id: string; nombre: string; arranque: string | null; parada: string | null; declaradasH: number | null; efectivasH: number | null; paradasMin: number; capacidadKgH: number; factor: number; kg: number;
  kwh: number | null; kwhT: number | null; energiaMedida: boolean; categoria: CategoriaHoras; fuente: string; medicion: string; registradoPor: string | null;
}
/** Un equipo sin horómetro en servicio no marca cero horas: se dice que no hay medición. */
export function textoMedicion(q: { oficial: boolean; en_pruebas: boolean; lectura: boolean } | undefined, x: { fuente?: string; horometro_h?: number | null }): string {
  if (x.horometro_h != null) return `${Number(x.horometro_h).toLocaleString('es-BO', { maximumFractionDigits: 2 })} h de horómetro`;
  if (q?.oficial) return 'Sin medición disponible';
  return q?.en_pruebas ? 'Horómetro no instalado; hay un equipo en pruebas que no se usa' : 'Horómetro no instalado';
}
export function filasEquipos(v: RevisionHise, e: EstimadoTurno | null, energia: EnergiaTurno | null, origen: OrigenTurno | null, paradas: (id: string) => number): FilaEquipo[] {
  const cat = new Map((origen?.horas ?? []).map((h) => [h.id, h.categoria]));
  const eq = new Map(v.equipos.map((q) => [q.id, q]));
  return (e?.extrusoras ?? []).map((x) => {
    const kwh = energia?.equipos.find((y) => y.id === x.id)?.kwh ?? null;
    const categoria: CategoriaHoras = cat.get(x.id) ?? (x.fuente === 'horometro' ? 'medida' : x.fuente === 'manual' ? 'declarada' : x.fuente === 'desconocido' ? 'desconocida' : 'estimada');
    const kg = Number(x.kg);
    return {
      id: x.id, nombre: x.nombre, arranque: x.arranque ?? null, parada: x.parada ?? null, declaradasH: x.horas_efectivas ?? null, efectivasH: x.fuente === 'desconocido' ? null : Number(x.marcha_h),
      paradasMin: paradas(x.id), capacidadKgH: Number(x.capacidad_kg_h), factor: Number(e?.factor ?? 1), kg, kwh: kwh == null ? null : Number(kwh), kwhT: kwh != null && kg > 0 ? r1(Number(kwh) / (kg / 1000)) : null,
      energiaMedida: energia?.kwh_medidor != null, categoria, medicion: textoMedicion(eq.get(x.id), x), registradoPor: x.registrado_por ?? null,
      fuente: { medida: 'Medidas por el horómetro', declarada: 'Declaradas por el jefe', estimada: 'Estimadas con el horario', desconocida: 'Sin registro' }[categoria],
    };
  });
}
/** El OEE no es definitivo si las horas no se midieron, la producción no se comprobó o faltan consumos. */
export function motivosOeeProvisional(v: RevisionHise, equipos: FilaEquipo[], comprobada: boolean): string[] {
  return [
    equipos.some((q) => q.categoria !== 'medida') ? 'las horas son declaradas o estimadas' : null,
    comprobada ? null : 'la producción es estimada',
    pendienteHis(v) > 0 ? 'faltan consumos por declarar' : null,
  ].filter((x): x is string => !!x);
}

// ───────────── E · Producción y existencias ─────────────
export interface PasoExistencia { clave: string; etiqueta: string; kg: number | null; detalle: string; clase?: 'verde' | 'oro' | 'rojo' }
/** El recorrido de la harina. Envasar es pasar del silo al saco: no suma producción. */
export function existenciasHise(v: RevisionHise, produccionKg: number, comprobados: SiloComprobado[], conControl: boolean): PasoExistencia[] {
  const env = v.lotes.flatMap((l) => l.envasados);
  const suma = <T,>(xs: T[], f: (x: T) => number) => r1(xs.reduce((s, x) => s + f(x), 0));
  const compartido = v.lotes.some((l) => Number(l.turnos) > 1);
  const deLote = v.lotes.length === 0 ? 'Sin lote' : `${v.lotes.length === 1 ? `Lote ${v.lotes[0]!.codigo}` : `${v.lotes.length} lotes`}${compartido ? `, de ${Math.max(...v.lotes.map((l) => Number(l.turnos)))} turnos` : ''}`;
  const periodos = comprobados.filter((c) => v.silos.some((s) => s.silo === c.silo) && c.comprobado).map((c) => c.comprobado!);
  const libre = env.filter((x) => x.estado === 'liberado'), espera = env.filter((x) => x.estado !== 'liberado');
  const retenida = r1(suma(espera, (x) => Number(x.saldo_kg)) + suma(libre, (x) => Number(x.retenido_kg ?? 0)));
  return [
    { clave: 'estimada', etiqueta: 'Estimada por horas', kg: produccionKg, detalle: 'Lo que este turno sumó al silo' },
    conControl && periodos.length
      ? { clave: 'comprobada', etiqueta: 'Comprobada', kg: suma(periodos, (p) => Number(p.comprobada_kg)), detalle: `Todo el silo entre dos controles; calculado ${kg1(suma(periodos, (p) => Number(p.calculada_kg)))}`, clase: 'verde' }
      : { clave: 'comprobada', etiqueta: 'Comprobada', kg: null, detalle: 'Falta un control físico del silo antes y después', clase: 'oro' },
    { clave: 'en_silo', etiqueta: 'En silo, por envasar', kg: suma(v.lotes, (l) => Number(l.saldo_kg)), detalle: deLote },
    { clave: 'envasada', etiqueta: 'Envasada', kg: suma(v.lotes, (l) => Number(l.envasado_kg)), detalle: compartido ? 'De todo el lote, no solo de este turno' : 'Pasó del silo a sacos: no es otra producción' },
    { clave: 'liberada', etiqueta: 'Liberada por Calidad', kg: suma(libre, (x) => Number(x.saldo_kg)), detalle: 'Sacos con análisis aprobado', clase: 'verde' },
    { clave: 'retenida', etiqueta: 'Retenida o en análisis', kg: retenida, detalle: 'No se despacha', clase: retenida > 0 ? 'oro' : undefined },
    { clave: 'disponible', etiqueta: 'Disponible para despacho', kg: suma(env, (x) => Number(x.disponible_kg ?? 0)), detalle: 'Liberada y sin reserva' },
  ];
}
/** Diferencia entre lo que dio el control físico del silo y lo calculado. Null sin control. En un silo compartido es de todos sus turnos. */
export function diferenciaFisica(v: RevisionHise, comprobados: SiloComprobado[]): { kg: number; pct: number; calculadaKg: number; comprobadaKg: number; silos: string } | null {
  const c = comprobados.filter((x) => x.comprobado && v.silos.some((s) => s.silo === x.silo));
  const calculadaKg = r1(c.reduce((s, x) => s + Number(x.comprobado!.calculada_kg), 0)), comprobadaKg = r1(c.reduce((s, x) => s + Number(x.comprobado!.comprobada_kg), 0));
  return c.length && calculadaKg > 0 ? { kg: r1(comprobadaKg - calculadaKg), pct: r1(((comprobadaKg - calculadaKg) / calculadaKg) * 100), calculadaKg, comprobadaKg, silos: c.map((x) => x.silo).join(', ') } : null;
}
export const silosSobreCapacidad = (v: RevisionHise) => v.silos.filter((s) => Number(s.capacidad_kg ?? 0) > 0 && Number(s.saldo_kg) > Number(s.capacidad_kg));
/** La justificación escrita de un silo sobre su capacidad. Deja de valer si el exceso creció después: la misma regla de la base. */
export function justificacionSilo(v: RevisionHise, s: Pick<SiloRevision, 'silo' | 'saldo_kg'>): AvanceRevision | null {
  const a = v.avances.find((x) => x.clave === `silo:${s.silo}` && x.estado === 'justificado');
  return a && Number(a.datos?.saldo_kg ?? 0) >= Number(s.saldo_kg) ? a : null;
}

// ───────────── G · Observaciones ─────────────
export type EstadoObservacion = 'bloquea' | 'pide_motivo' | 'por_revisar' | 'resuelto';
export interface Observacion { clave: string; observacion: string; motivo: string; responsable: string; accion: string; estado: EstadoObservacion; ancla?: string; avance: AvanceRevision | null }
export const ESTADO_OBSERVACION: Record<EstadoObservacion, { texto: string; clase: 'rojo' | 'ambar' | 'gris' | 'verde' }> = {
  bloquea: { texto: 'Impide aprobar', clase: 'rojo' }, pide_motivo: { texto: 'Se aprueba con motivo', clase: 'ambar' }, por_revisar: { texto: 'Por revisar', clase: 'gris' }, resuelto: { texto: 'Resuelta', clase: 'verde' },
};
const ORDEN: EstadoObservacion[] = ['bloquea', 'pide_motivo', 'por_revisar', 'resuelto'];
const ACCION_ALERTA: Record<string, { motivo: string; accion: string }> = {
  aprobar_horometro_imposible: { motivo: 'El equipo no puede trabajar más que el turno', accion: 'Corregir la lectura del horómetro' },
  aprobar_oee_imposible: { motivo: 'Un factor pasa de 100 %', accion: 'Revisar horas, paradas y capacidad' },
  aprobar_balance_fuera: { motivo: 'Los consumos están completos y no cuadran con la producción', accion: 'Revisar pesajes, horas y producto en proceso' },
};
/** Todo lo que queda por resolver, con quién y cómo. «Resuelta» sale del dato que faltaba, nunca de un clic. */
export function observaciones({ v, alertas, faltanDatos, jefe, equipos, fisica = null, toleranciaPct = 1 }: {
  v: RevisionHise; alertas: AlertaTurno[]; faltanDatos?: string | null; jefe: string | null; equipos: FilaEquipo[]; fisica?: ReturnType<typeof diferenciaFisica>; toleranciaPct?: number;
}): Observacion[] {
  const quien = jefe ? `${jefe} (jefe del turno)` : 'Jefe del turno';
  const pend = pendienteHis(v), silo = v.his_ext?.silo ?? 'HIS-EXT';
  const lista: Omit<Observacion, 'avance'>[] = [];
  if (pend > 0) {
    lista.push({ clave: 'his_ext', observacion: `HIS-EXT ${hisSinRespaldo(v) ? 'sin respaldo' : 'por declarar'}: hasta ${kg1(pend)}`, motivo: `Nadie registró cuánto salió de ${silo} para este turno`, responsable: quien,
      accion: 'Registrar lo usado o confirmar que no se usó', estado: 'bloquea', ancla: 'his-ext' });
  }
  if (hisSinRespuesta(v)) {
    lista.push({ clave: 'his_ext', observacion: 'Falta decir si se usó HIS-EXT', motivo: `${silo} no tiene saldo en libros, pero eso no dice qué pasó en el turno`, responsable: quien,
      accion: 'Confirmar que no se usó o anotar la incidencia', estado: v.his_ext!.entrega!.obligatoria ? 'bloquea' : 'por_revisar', ancla: 'his-ext' });
  }
  const sin = v.consumos.filter((c) => c.metodo?.metodo === 'sin_respaldo');
  for (const c of sin) lista.push({ clave: `consumo:${c.id}`, observacion: `${c.producto ?? 'Ingrediente'}: ${kg1(c.kg)} sin respaldo`, motivo: c.metodo!.fundamento ?? 'No hay constancia de la cantidad', responsable: quien, accion: 'Pesar, contar o estimar con su fundamento', estado: 'bloquea', ancla: 'consumos' });
  for (const a of alertas) {
    if (['his_ext_por_declarar', 'his_ext_sin_declarar', 'consumo_sin_respaldo', 'silo_sobre_capacidad'].includes(a.clave)) continue;
    const t = ACCION_ALERTA[a.clave];
    lista.push({ clave: a.clave, observacion: a.texto, motivo: t?.motivo ?? (a.nivel === 'rojo' ? 'Dato fuera de lo permitido' : 'Aviso del cierre'), responsable: a.nivel === 'rojo' ? quien : 'Producción', accion: t?.accion ?? 'Revisar antes de aprobar',
      estado: a.bloquea ? 'bloquea' : a.nivel === 'rojo' ? 'pide_motivo' : 'por_revisar' });
  }
  if (faltanDatos) lista.push({ clave: 'faltan_datos', observacion: `Faltan datos del cierre: ${faltanDatos}`, motivo: 'El turno se cerró sin anotarlos', responsable: quien, accion: 'Anotarlos en el turno', estado: 'bloquea' });
  const sinMetodo = v.consumos.filter(faltaMetodo);
  if (sinMetodo.length) lista.push({ clave: 'metodo_consumos', observacion: `Sin método: ${sinMetodo.map((c) => c.producto ?? 'ingrediente').join(', ')}`, motivo: 'No consta si se pesó, se contó o se estimó', responsable: quien, accion: 'Indicar cómo se conoce cada cantidad', estado: 'por_revisar', ancla: 'consumos' });
  const est = equipos.filter((q) => q.categoria === 'estimada' && Number(q.efectivasH ?? 0) > 0);
  if (est.length) lista.push({ clave: 'horas_estimadas', observacion: `Horas estimadas: ${est.map((q) => q.nombre).join(', ')}`, motivo: 'Falta el arranque y la parada', responsable: quien, accion: 'Anotar el arranque y la parada', estado: 'por_revisar', ancla: 'extrusoras' });
  for (const s of silosSobreCapacidad(v)) {
    const j = justificacionSilo(v, s), texto = `${s.silo} figura con ${kg1(s.saldo_kg)} y caben ${kg1(Number(s.capacidad_kg))}`;
    lista.push(j ? { clave: `silo:${s.silo}`, observacion: `${texto}: justificado`, motivo: j.nota ?? 'Justificación escrita', responsable: j.por ?? 'Producción', accion: 'Seguir con el conteo o el envasado que falte', estado: 'resuelto', ancla: 'existencias' }
      : { clave: `silo:${s.silo}`, observacion: texto, motivo: 'Puede faltar envasado por registrar o un conteo del silo', responsable: 'Producción', accion: v.aprobado ? 'Registrar el envasado que falte o contar el silo' : 'Revisar el silo y escribir la justificación', estado: v.aprobado ? 'por_revisar' : 'bloquea', ancla: 'existencias' });
  }
  if (fisica && Math.abs(fisica.pct) > toleranciaPct) {
    lista.push({ clave: 'control_fisico', observacion: `El control de ${fisica.silos} dio ${kg1(Math.abs(fisica.kg))} ${fisica.kg < 0 ? 'menos' : 'más'} que lo calculado`, motivo: `Comprobado ${kg1(fisica.comprobadaKg)}, calculado ${kg1(fisica.calculadaKg)} entre los dos controles`, responsable: 'Producción',
      accion: 'Revisar horas y factor; no ajustar el turno para que cuadre', estado: 'por_revisar', ancla: 'existencias' });
  }
  const vigente = v.constancias.find((c) => !c.anulado_en);
  if (vigente && pend <= 0) lista.push({ clave: 'his_ext', observacion: Number(vigente.registrado_kg) > 0 ? `HIS-EXT declarado: ${kg1(vigente.registrado_kg)}` : 'HIS-EXT: confirmado que no se usó', motivo: vigente.nota ?? 'Constancia del turno', responsable: vigente.por ?? quien, accion: 'Ninguna', estado: 'resuelto', ancla: 'his-ext' });
  return lista.map((o) => ({ ...o, avance: ultimoAvance(v, o.clave) })).map((o) => (o.avance?.responsable && o.estado !== 'resuelto' ? { ...o, responsable: o.avance.responsable } : o))
    .sort((a, b) => ORDEN.indexOf(a.estado) - ORDEN.indexOf(b.estado));
}

/** Lo principal en una frase: qué falta y qué hacer, según quién mira. */
export function avisoPrincipal({ v, obs, puedeDevolver, jefe }: { v: RevisionHise; obs: Observacion[]; puedeDevolver: boolean; jefe: string | null }): { tono: 'rojo' | 'ambar' | 'verde'; titulo: string; accion: string } {
  const abiertas = obs.filter((o) => o.estado !== 'resuelto');
  const pend = pendienteHis(v);
  const bloquean = abiertas.filter((o) => o.estado === 'bloquea');
  if (pend > 0) {
    const otras = bloquean.length - 1;
    return { tono: 'rojo', titulo: `Falta saber cuánto HIS-EXT entró a la mezcla (hasta ${kg1(pend)}).`,
      accion: `${v.opera && !v.rechaza ? 'Declárelo en «Declaración de HIS-EXT», o confirme que no se usó.' : puedeDevolver ? `Devuelva el turno a ${jefe ?? 'su jefe'}: el pedido ya está escrito.` : `Lo declara ${jefe ?? 'el jefe del turno'} cuando producción le devuelva el turno.`} Hasta entonces no se calculan el rendimiento ni la diferencia.${otras > 0 ? ` Además, ${otras === 1 ? 'otro punto impide' : `otros ${otras} puntos impiden`} aprobar.` : ''}` };
  }
  if (bloquean.length) return { tono: 'rojo', titulo: `${bloquean[0]!.observacion}.`, accion: `${bloquean[0]!.accion}.${bloquean.length > 1 ? ` Hay ${bloquean.length} puntos que impiden aprobar.` : ''}` };
  if (abiertas.length) return { tono: 'ambar', titulo: abiertas.length === 1 ? 'Queda una observación por revisar.' : `Quedan ${abiertas.length} observaciones por revisar.`, accion: 'Ninguna impide aprobar.' };
  return { tono: 'verde', titulo: 'No quedan observaciones pendientes.', accion: 'El turno puede decidirse.' };
}

/** El dato exacto que falta, listo para devolver el turno a su responsable. */
export function textoDevolucion(v: RevisionHise, obs: Observacion[]): string {
  const pend = pendienteHis(v);
  const partes = obs.filter((o) => o.estado === 'bloquea' && o.clave !== 'his_ext' && !o.clave.startsWith('silo:')).map((o) => `${o.observacion}. ${o.accion}.`);
  if (pend > 0) partes.unshift(`Declare cuánto HIS-EXT se usó en la mezcla (${v.his_ext?.silo ?? 'HIS-EXT'}, hasta ${kg1(pend)}): kilos pesados, número de big bags con su peso, o confirme que no se usó.`);
  const metodo = v.consumos.filter(faltaMetodo).map((c) => c.producto).filter(Boolean);
  if (partes.length && metodo.length) partes.push(`Indique si se pesó, se contó o se estimó: ${metodo.join(', ')}.`);
  return partes.join(' ').slice(0, 500);
}

// ───────────── D · Vista previa de la declaración ─────────────
export interface FotoHis { produccion_kg: number; ingredientes_kg: number; materia_prima_kg: number | null; his_ext_kg: number; pendiente_kg: number; soya_kg: number; faltante_kg: number }
export interface PreviaHis {
  estado: 'ok' | 'repetido'; huella?: string; antes?: FotoHis; despues?: FotoHis;
  movimientos?: { silo: string | null; lote: string; producto: string | null; kg: number; saldo_kg: number }[];
}
export function lineasPrevia(p: PreviaHis): { concepto: string; antes: number; despues: number }[] {
  if (!p.antes || !p.despues) return [];
  const f = (concepto: string, k: keyof FotoHis) => ({ concepto, antes: Number(p.antes![k] ?? 0), despues: Number(p.despues![k] ?? 0) });
  return [f('HIS-EXT declarado', 'his_ext_kg'), f('Soya calculada', 'soya_kg'), f('Por declarar', 'pendiente_kg'), f('Producción', 'produccion_kg')];
}
/** Lo que cambia el inventario, en una frase para confirmar. */
export function resumenMovimientos(p: PreviaHis): string {
  const m = p.movimientos ?? [];
  if (!m.length) return 'No mueve inventario.';
  return m.map((x) => `${Number(x.kg) < 0 ? 'Salen' : 'Vuelven'} ${kg1(Math.abs(Number(x.kg)))} de ${x.producto ?? 'producto'} ${Number(x.kg) < 0 ? 'de' : 'a'} ${x.silo ?? 'su silo'} (lote ${x.lote}, quedan ${kg1(x.saldo_kg)})`).join('. ') + '.';
}
