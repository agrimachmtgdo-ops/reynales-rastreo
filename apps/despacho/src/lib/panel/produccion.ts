/**
 * Panel gerencial · Producción (PG-02). Junta lo que ya calculan el tablero, los reportes y el cumplimiento del plan; no vuelve
 * a calcular producción. Harina y leche van siempre por separado y el envasado de harina no suma: es un traslado de silo a saco.
 */
import { fechaBo } from '../fechas.ts';
import { resumenCumplimiento, type Cumplimiento } from '../planAprobado.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import type { TurnoManoObra } from '../manoObra.ts';
import { NO_PRUEBA, balancePeriodo, consumoCircular, faltantes, partesConsumo, tablaDosCifras, tablaRespaldo, tablasBalance, type EnProceso, type EventoBalance } from './balance.ts';
import { FALTA, certezaDe, cifra, kgCelda, num, sinCifra, suma, type CeldaTabla, type Falta, type Grafico, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { cambio, textoTramo, type Periodo } from './periodo.ts';

/** Turno de turnos_produccion(). */
export interface TurnoPanel {
  id: string; fecha: string; linea: string; linea_id: string; turno: string | null; estado: string; estimado: boolean; fuente: string | null; marcha_h: number | null; horario_h: number | null;
  parada_min: number | null; llenado_kg: number | null; envasado_kg: number | null; disponibilidad_pct: number | null;
}
export interface DatosProduccion { lineas: ResumenLinea[]; previas: ResumenLinea[] | null; turnos: TurnoPanel[]; cumplimiento: Cumplimiento | null; manoObra: TurnoManoObra[]; error?: boolean;
  /** Registros de consumo, producto y merma de cada turno; null: no se pudieron leer. Solo se piden en la vista de Producción. */
  eventos?: EventoBalance[] | null; proceso?: EnProceso[] | null;
  /** Conteo a ciegas: quien cuenta no ve consumos ni envasado, porque con ellos se deduce un saldo. */
  oculto?: { falta: Falta; nota: string } | null;
  /** Partes que no se pudieron leer: no es lo mismo que no tener registro. */
  sinTurnos?: boolean; sinJefes?: boolean; sinPrevias?: boolean }

const ESTADO_TURNO: Record<string, string> = { abierto: 'En marcha', cerrado: 'Cerrado, sin aprobar', aprobado: 'Aprobado' };
const FUENTE = 'Turnos de planta';
const rotulo = (l: ResumenLinea) => l.linea.toLowerCase();
/** Con algún turno en el tramo. Una línea sin turnos, o con turnos sin kilos anotados, no produjo cero: no hay registro. */
const conRegistro = (l: ResumenLinea | undefined) => !!l && Number(l.turnos) > 0;
export const producidoKg = (l: ResumenLinea | undefined): number | null => (conRegistro(l) ? num(l!.produccion_kg) || null : null);

export function indicadorProduccion(l: ResumenLinea, previa: ResumenLinea | undefined, p: Periodo): Indicador {
  const valor = producidoKg(l), prov = Number(l.provisionales) || 0;
  return {
    id: `produccion-${l.codigo ?? l.linea_id}`, nombre: `Producción de ${rotulo(l)}`, valor, unidad: 'kg', certeza: l.estimado ? 'estimado' : 'declarado',
    falta: valor === null ? 'registro' : prov > 0 ? 'validacion' : undefined,
    alcance: `${l.turnos} ${l.turnos === 1 ? 'turno' : 'turnos'}, ${l.aprobados} ${l.aprobados === 1 ? 'aprobado' : 'aprobados'}`,
    nota: l.estimado ? 'Calculada con horas de marcha por kilos por hora. No es un peso.' : 'Sacos declarados por el jefe de turno, a peso nominal.',
    comparacion: cambio(valor, producidoKg(previa), p), fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/tablero', tono: 'neutro',
  };
}

/**
 * Rendimiento: solo se muestra con el balance cerrado. Un balance provisional no da un rendimiento definitivo. Y si el consumo se calculó a partir de lo
 * producido, la división devuelve ese mismo supuesto: es un rendimiento aparente, siempre por validar, y nunca una medida de la planta ni de su gente.
 */
export function indicadorRendimiento(l: ResumenLinea, p: Periodo, d?: Pick<DatosProduccion, 'eventos' | 'turnos' | 'proceso'>): Indicador {
  const ts = d?.turnos.filter((t) => t.linea_id === l.linea_id && t.estado !== 'abierto') ?? [], circular = !!d?.eventos && consumoCircular(d.eventos, new Set(ts.map((t) => t.id))) > 0;
  if (conRegistro(l) && circular) {
    const b = balancePeriodo(ts, d!.eventos!, l.estimado, d!.proceso ?? []), aparente = { id: `rendimiento-${l.codigo ?? l.linea_id}`, nombre: `Rendimiento aparente, ${rotulo(l)}`, unidad: '%' as const, certeza: 'estimado' as const, alcance: 'Todo lo que salió sobre todo lo que entró', fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/balance' };
    if (!b.entra || b.sinEntradas > 0) return sinCifra(aparente, 'insuficiente', `Hay días producidos sin entrada anotada. ${NO_PRUEBA}`);
    return { ...aparente, valor: (b.sale / b.entra) * 100, falta: 'validacion', nota: `${NO_PRUEBA} El consumo se estimó a partir de lo producido: el resultado repite ese supuesto.`, tono: 'neutro' };
  }
  const base = { id: `rendimiento-${l.codigo ?? l.linea_id}`, nombre: `Rendimiento de ${rotulo(l)}`, unidad: '%' as const, certeza: 'calculado' as const, alcance: 'Producto terminado sobre soya consumida', fuente: 'Cierre del día', corte: textoTramo(p), enlace: '/produccion/balance' };
  if (!conRegistro(l)) return sinCifra(base, 'registro', 'No hay turnos en el período.');
  if (l.estimado) return sinCifra(base, 'insuficiente', 'La producción de esta línea es estimada: el sistema calcula el rendimiento, no lo mide.');
  if (Number(l.dias_sin_cierre) > 0) return sinCifra(base, 'validacion', `${l.dias_sin_cierre} ${l.dias_sin_cierre === 1 ? 'día' : 'días'} sin cierre: el balance es provisional.`);
  if (Number(l.provisionales) > 0) return sinCifra(base, 'validacion', `${l.provisionales} ${l.provisionales === 1 ? 'turno' : 'turnos'} sin aprobar: el balance es provisional.`);
  const v = num(l.rendimiento_pct);
  return v === null ? sinCifra(base, 'insuficiente', 'Falta el consumo de soya para calcularlo.') : { ...base, valor: v, tono: 'neutro' };
}

/** Lo que nadie declaró no es cero: se muestra pendiente de registro. */
function declarado(id: string, nombre: string, l: ResumenLinea, kg: unknown, p: Periodo, nota: string): Indicador {
  const v = num(kg);
  const base = { id: `${id}-${l.codigo ?? l.linea_id}`, nombre: `${nombre}, ${rotulo(l)}`, unidad: 'kg' as const, certeza: 'declarado' as const, alcance: nota, fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/tablero' };
  return v ? { ...base, valor: v, tono: 'neutro' } : sinCifra(base, 'registro', 'Ningún turno del período lo declaró.');
}

/** Pérdida de verdad. La base junta en «merma» todo lo que no fue producto: aquí se quitan HIS-EXT y descarte, que tienen su propio renglón. */
export const mermaKg = (l: Pick<ResumenLinea, 'merma_kg' | 'his_ext_kg' | 'descarte_kg'>): number | null => { const v = (num(l.merma_kg) ?? 0) - (num(l.his_ext_kg) ?? 0) - (num(l.descarte_kg) ?? 0); return v > 0.5 ? Math.round(v * 10) / 10 : null; };

/** Cómo se obtuvo un consumo. Sin los registros no se puede saber: queda por validar y nunca se da por declarado. */
function origen(l: ResumenLinea, d: Pick<DatosProduccion, 'eventos' | 'turnos'>, clase?: (c: string | null) => boolean): Pick<Indicador, 'certeza' | 'partes' | 'falta'> {
  if (!d.eventos) return { certeza: 'estimado', falta: 'validacion' };
  const partes = partesConsumo(d.eventos, new Set(d.turnos.filter((t) => t.linea_id === l.linea_id).map((t) => t.id)), clase), certeza = certezaDe(partes);
  return { certeza, partes, falta: certeza === 'medido' ? undefined : partes.some((x) => x.certeza === 'estimado') || Number(l.provisionales) > 0 ? 'validacion' : undefined };
}
/** Todo lo que entró a la línea: soya, aditivos y HIS-EXT que vuelve. Si falta el total no se lo reemplaza por la soya sola. */
export function indicadorEntradas(l: ResumenLinea, d: Pick<DatosProduccion, 'eventos' | 'turnos'>, p: Periodo): Indicador {
  const base = { id: `entradas-${l.codigo ?? l.linea_id}`, nombre: `Todo lo que entró, ${rotulo(l)}`, unidad: 'kg' as const, certeza: 'declarado' as const, alcance: 'Soya, aditivos y HIS-EXT que vuelve', fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/balance' };
  const total = num(l.materia_prima_kg), soya = num(l.soya_kg);
  if (total) return { ...base, valor: total, ...origen(l, d), tono: 'neutro' };
  if (soya) return sinCifra(base, 'validacion', `Solo figura la soya (${cifra(soya, 'kg')}); falta el total de lo que entró.`);
  return sinCifra(base, 'registro', (producidoKg(l) ?? 0) > 0 ? `Hay ${cifra(producidoKg(l)!, 'kg')} producidos y ninguna entrada registrada.` : 'Ningún turno del período lo registró.');
}
/** La soya sola. Es una parte de lo que entra: no se compara con la producción. */
export function indicadorSoya(l: ResumenLinea, d: Pick<DatosProduccion, 'eventos' | 'turnos'>, p: Periodo): Indicador {
  const base = { id: `soya-${l.codigo ?? l.linea_id}`, nombre: `Soya consumida, ${rotulo(l)}`, unidad: 'kg' as const, certeza: 'declarado' as const, alcance: 'Solo la soya, sin aditivos ni HIS-EXT', fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/mezcla' };
  const soya = num(l.soya_kg), total = num(l.materia_prima_kg);
  return soya ? { ...base, valor: soya, ...origen(l, d, (c) => c === 'materia_prima'), nota: total && total > soya ? `Es el ${cifra((soya / total) * 100, '%')} de lo que entró.` : undefined, tono: 'neutro' } : sinCifra(base, 'registro', 'Ningún turno del período la registró.');
}
/** Lo que entró menos lo que salió, con todos los insumos. Mientras falten registros es provisional y no se llama consumo faltante. */
export function indicadorDiferencia(l: ResumenLinea, d: DatosProduccion, p: Periodo): Indicador {
  const base = { id: `diferencia-${l.codigo ?? l.linea_id}`, nombre: `Diferencia del balance, ${rotulo(l)}`, unidad: 'kg' as const, certeza: 'calculado' as const, alcance: 'Todo lo que entró menos todo lo que salió', fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/balance' };
  if (!d.eventos) return sinCifra(base, 'lectura', 'No se pudieron leer los registros de los turnos.');
  const ts = d.turnos.filter((t) => t.linea_id === l.linea_id && t.estado !== 'abierto'), b = balancePeriodo(ts, d.eventos, l.estimado, d.proceso ?? []), fs = faltantes(l, d.turnos, d.eventos, d.proceso ?? null);
  if (b.diferencia === null) return sinCifra(base, 'insuficiente', 'No hay entradas registradas.');
  return { ...base, valor: b.diferencia, falta: fs.length ? 'validacion' : undefined, meta: `${cifra((b.diferencia / b.entra) * 100, '%')} de lo que entró`, nota: `No es merma comprobada: balance ${fs.length ? 'provisional' : 'completo'}. Puede ser producto en proceso, humedad que se pierde o un registro que falta.${b.sinEntradas > 0 ? ` No cuenta ${cifra(b.sinEntradas, 'kg')} producidos en días sin entradas anotadas.` : ''}`, tono: 'neutro' };
}

/** Producción contra el plan aprobado: los mismos totales que Cumplimiento del plan (días cerrados, sin hoy). */
export function indicadorPlan(c: Cumplimiento | null, hoy: string, p: Periodo): Indicador {
  const base = { id: 'plan', nombre: 'Cumplimiento del plan', unidad: '%' as const, certeza: 'calculado' as const, alcance: 'Producido sobre plan, días cerrados con plan', fuente: 'Plan aprobado y turnos', corte: textoTramo(p),
    enlace: `/produccion/cumplimiento?desde=${p.desde}&hasta=${p.hasta}` };
  if (!c) return sinCifra(base, 'lectura', 'No se pudo leer el plan.');
  const r = resumenCumplimiento(c, hoy);
  if (r.totalPct === null) return sinCifra(base, 'registro', 'No hay días cerrados con plan aprobado en el período.');
  const cerrados = new Set(c.dias.filter((d) => d.fecha < hoy).map((d) => d.fecha)).size, conPlan = new Set(c.dias.filter((d) => d.fecha < hoy && Number(d.plan_kg) > 0).map((d) => d.fecha)).size;
  return { ...base, valor: r.totalPct, meta: `Plan ${cifra(r.totalPlanKg, 'kg')}`, nota: conPlan < cerrados ? `Solo ${conPlan} de ${cerrados} días producidos tienen plan.` : undefined,
    tono: r.totalPct >= 95 ? 'bien' : r.totalPct >= 80 ? 'atencion' : 'alerta' };
}

export function graficosPlan(c: Cumplimiento | null, lineas: ResumenLinea[]): Grafico[] {
  if (!c) return [];
  const estimada = new Map(lineas.map((l) => [l.linea_id, l.estimado]));
  const ids = [...new Map(c.dias.map((d) => [d.linea_id, d.linea])).entries()];
  return ids.map(([id, linea]) => ({
    id: `plan-${id}`, titulo: `${linea}: producción y plan por día`, unidad: 'kg' as const, real: estimada.get(id) ? 'Producción estimada' : 'Producción declarada', meta: 'Plan aprobado',
    nota: 'Un día sin raya no tiene plan aprobado. Suma lotes, como Cumplimiento del plan: puede no coincidir con el Tablero.',
    puntos: c.dias.filter((d) => d.linea_id === id).sort((a, b) => a.fecha.localeCompare(b.fecha)).slice(-31)
      .map((d) => ({ etiqueta: fechaBo(d.fecha), real: num(d.real_kg), meta: num(d.plan_kg), estimado: !!estimada.get(id) })),
  }));
}

const HORAS: Record<string, string> = { horometro: 'horómetro en prueba', mixta: 'horómetro en prueba', manual: 'declaradas', horario: 'por horario', desconocido: 'sin registro' };
/** Turno por turno, con su jefe, sus horas, sus paradas, el plan y lo producido. */
export function tablaTurnos(d: DatosProduccion): Tabla {
  const jefe = new Map(d.manoObra.map((t) => [t.turno_id, t.jefe]));
  const meta = new Map((d.cumplimiento?.turnos ?? []).map((t) => [t.id, t.meta_kg]));
  const filas = d.turnos.map((t): CeldaTabla[] => {
    const kg = num(t.estimado ? t.llenado_kg : t.envasado_kg), plan = num(meta.get(t.id)), h = num(t.marcha_h), abierto = t.estado === 'abierto';
    // Un turno cerrado sin kilos anotados no produjo cero: falta el registro.
    const real = kg || null;
    return [
      { t: fechaBo(t.fecha) }, { t: t.linea }, { t: t.turno ?? 'Sin turno' }, { t: jefe.get(t.id) ?? (d.sinJefes ? FALTA.lectura : FALTA.registro), tono: jefe.get(t.id) ? undefined : 'neutro' },
      { t: ESTADO_TURNO[t.estado] ?? t.estado, tono: t.estado === 'aprobado' ? 'bien' : 'atencion' },
      h === null ? { t: FALTA.registro, v: null } : { t: `${cifra(h, 'h')}, ${HORAS[t.fuente ?? ''] ?? 'sin registro'}`, v: h },
      t.parada_min ? { t: `${Math.round(t.parada_min)} min`, v: Math.round(t.parada_min) } : { t: 'Sin paradas anotadas', v: null },
      plan ? kgCelda(plan) : { t: 'Sin plan', v: null }, abierto && !real ? { t: 'Turno en marcha', v: null } : kgCelda(real),
      { t: t.estimado ? 'Estimada' : 'Declarada' },
      plan && real !== null && !abierto ? { t: `${cifra((real / plan) * 100, '%')}`, v: Math.round((real / plan) * 1000) / 10 } : { t: '—', v: null },
    ];
  });
  return {
    id: 'turnos', titulo: 'Turnos del período', nota: 'Más reciente primero. Las horas sin arranque ni parada salen del horario del turno.',
    columnas: [{ t: 'Fecha' }, { t: 'Línea' }, { t: 'Turno' }, { t: 'Jefe' }, { t: 'Estado' }, { t: 'Horas de marcha', der: true }, { t: 'Paradas', der: true }, { t: 'Plan', der: true }, { t: 'Producción', der: true }, { t: 'Tipo de dato' }, { t: 'Avance', der: true }],
    filas, vacio: d.sinTurnos ? 'No se pudieron leer los turnos.' : 'No hay turnos registrados en el período.', enlace: { t: 'Abrir turnos', href: '/produccion/turnos' },
  };
}

/** Con esto y la producción se puede sacar cuánto queda en un silo o cuánta soya hay. */
const REVELA = /^(entradas|soya|diferencia|rendimiento|envasado|his|descarte|merma)/;
export function seccionesProduccion(d: DatosProduccion, p: Periodo, hoy: string): Seccion[] {
  const previa = (l: ResumenLinea) => d.previas?.find((x) => x.linea_id === l.linea_id);
  const horas = (l: ResumenLinea): Indicador => {
    const base = { id: `horas-${l.codigo ?? l.linea_id}`, nombre: `Horas de marcha, ${rotulo(l)}`, unidad: 'h' as const, certeza: (l.horas?.fuente === 'manual' ? 'declarado' : 'estimado') as Indicador['certeza'], fuente: FUENTE, corte: textoTramo(p), enlace: '/produccion/reportes',
      alcance: `De ${cifra(Number(l.horas?.horario_h ?? 0), 'h')} de horario; paradas anotadas: ${cifra(Number(l.horas?.parada_min ?? 0) / 60, 'h')}` };
    const v = num(l.horas?.marcha_h);
    if (!conRegistro(l) || !v) return sinCifra(base, 'registro', 'Ningún turno del período tiene horas.');
    const reloj = l.horas.fuente === 'horometro' || l.horas.fuente === 'mixta';
    return { ...base, valor: v, falta: reloj ? 'validacion' : undefined, nota: reloj ? 'Incluye horómetros en prueba: no son una medición.' : l.horas.fuente === 'horario' ? 'Salen del horario del turno, sin arranque ni parada.' : undefined, tono: 'neutro' };
  };
  const costo = (l: ResumenLinea) => sinCifra({ id: `costo-${l.codigo ?? l.linea_id}`, nombre: `Costo por tonelada, ${rotulo(l)}`, unidad: 'USD', certeza: 'calculado', alcance: 'Costo de planta aprobado', fuente: 'Costos por mes', corte: textoTramo(p), enlace: '/reportes' }, 'insuficiente', 'Depende de un costo del mes aprobado; ver Finanzas y rentabilidad.');
  const ciego = !!d.oculto, ver = (is: Indicador[]) => (ciego ? is.filter((i) => !REVELA.test(i.id)) : is);
  return [
    { titulo: 'Plan y producción', nota: 'Cada línea por separado: harina y leche no se suman.', indicadores: [...d.lineas.map((l) => { const i = indicadorProduccion(l, previa(l), p); return d.sinPrevias && p.previo ? { ...i, comparacion: 'No se pudo leer el tramo anterior' } : i; }), indicadorPlan(d.cumplimiento, hoy, p)], graficos: graficosPlan(d.cumplimiento, d.lineas) },
    ...d.lineas.map((l): Seccion => ({
      titulo: l.linea, nota: d.oculto ? `${d.oculto.nota} Tampoco se muestran consumos ni envasado, porque con ellos se deduce un saldo.` : l.estimado ? 'Producción estimada por horas. Envasar es trasladar de silo a saco: no es otra producción.' : 'Producción declarada en sacos.',
      indicadores: ver([
        indicadorEntradas(l, d, p), indicadorSoya(l, d, p), ...(d.eventos !== undefined ? [indicadorDiferencia(l, d, p)] : []), indicadorRendimiento(l, p, d), horas(l),
        ...(l.estimado && l.harina ? [((): Indicador => {
          const v = num(l.harina.envasado_silo_kg), base = { id: 'envasado', nombre: 'Harina envasada desde silo', unidad: 'kg' as const, certeza: 'declarado' as const, alcance: 'Traslado a sacos o big bags; no suma a la producción', fuente: 'Envasado', corte: textoTramo(p), enlace: '/produccion/envasado' };
          return v ? { ...base, valor: v, tono: 'neutro' } : sinCifra(base, 'registro', 'No hay envasados registrados en el período.');
        })()] : []),
        declarado('his', 'HIS-EXT', l, l.his_ext_kg, p, l.estimado ? 'Insumo que vuelve a la extrusora' : 'Subproducto que va a la extrusora; no es merma'), declarado('descarte', 'Descarte comercializable', l, l.descarte_kg, p, 'Se vende; no es merma'),
        declarado('merma', 'Merma y otros destinos', l, mermaKg(l), p, 'Pérdidas, grano partido y lo que pasa a harina, sin HIS-EXT ni descarte'), costo(l),
      ]),
      tablas: d.eventos !== undefined && !ciego ? tablasBalance(l, d.turnos, d.eventos, d.proceso ?? null) : [],
    })),
    ...(d.eventos && !ciego ? [{ titulo: 'Respaldo de las cifras', tablas: [tablaRespaldo(d.lineas, d.turnos, d.eventos, p), ...[tablaDosCifras(d.lineas, d.cumplimiento)].filter((t): t is Tabla => !!t)] }] : []),
    { titulo: 'Detalle por turno', tablas: [{ ...tablaTurnos(d), plegada: true }] },
  ];
}

export const totalProducido = (ls: ResumenLinea[]): number | null => { const v = ls.map(producidoKg).filter((x): x is number => x !== null); return v.length ? suma(v) : null; };
export type { Falta };
