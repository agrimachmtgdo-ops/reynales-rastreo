/**
 * Panel gerencial · Centro de control de producción (01.02). Nueve accesos dentro de la vista Producción: solo deciden qué se muestra en cada uno. Las cuentas vienen de los módulos
 * que ya existían y de conciliación, proyección, paradas y mezcla. Harina y soya para leche nunca se suman. Aquí no se registra, aprueba ni corrige nada.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import { resumenCumplimiento } from '../planAprobado.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import type { SiloExistencia } from '../existenciasSilos.ts';
import { ultimaMedicion } from '../existenciasSilos.ts';
import { nombreEstadoLote } from '../lotesProducidos.ts';
import { NO_PRUEBA, balancePeriodo, faltantes, tablaRespaldo, type EventoBalance } from './balance.ts';
import { alLimite, capacidadHarina, ritmoHarina, tablaRitmos, textoRitmo, tablaCapacidad, type Capacidad } from './capacidad.ts';
import { cierresPendientes, contarCierres, porDeclararDe, tablaCierres, textoCierres, type CierrePendiente, type CierreRegistrado } from './cierres.ts';
import { proximas, tablaCobertura, tablaProximas, type Cubierto, type PlazoPedido } from './cobertura.ts';
import { conciliar, origenes, tablaConciliacion, tablaLotesSinTurno, tablaOrigenes, type Conciliacion, type LoteInicial, type LoteSinTurno } from './conciliacion.ts';
import { CAUSA, causa, type TurnoRegistro } from './desempeno.ts';
import { enCurso, type EnCurso } from './enCurso.ts';
import { hace, lineasHoy, type LineaHoy } from './hoy.ts';
import { indicadorAutonomia, tablaMaterias } from './inventario.ts';
import { ingredientes, tablaHisExt, tablaMezcla, type Formula, type Salida, type SiloMaterial } from './mezcla.ts';
import { cifra, kgCelda, kgExacto, num, sinCifra, suma, type CeldaTabla, type ClaseDecision, type Decision, type Indicador, type Seccion, type Tabla, type Tono } from './modelo.ts';
import { minutosNetos, tablasParadas, textoHorometro, type EquipoLinea, type Parada } from './paradas.ts';
import { textoTramo } from './periodo.ts';
import { graficosPlan, indicadorPlan, indicadorProduccion, seccionesProduccion, type DatosProduccion, type TurnoPanel } from './produccion.ts';
import { enHoras, horasRestantes, lectura, proyectar, ritmoRequerido, type Supuestos } from './proyeccion.ts';
import type { DatosPanel, Parte } from './vistas.ts';

export const ACCESOS = [
  { id: 'resumen', texto: 'Resumen' }, { id: 'plan', texto: 'Plan' }, { id: 'harina', texto: 'Harina' }, { id: 'leche', texto: 'Soya para leche' }, { id: 'materiales', texto: 'Materiales' },
  { id: 'eficiencia', texto: 'Eficiencia' }, { id: 'personal', texto: 'Personal' }, { id: 'costos', texto: 'Costos' }, { id: 'confiabilidad', texto: 'Confiabilidad' },
] as const;
export type AccesoCentro = (typeof ACCESOS)[number]['id'];
export const leerAcceso = (v: string | undefined): AccesoCentro => (ACCESOS.some((x) => x.id === v) ? (v as AccesoCentro) : 'resumen');
export const LINEAS = [{ id: 'harina', texto: 'Harina integral' }, { id: 'leche', texto: 'Soya para leche' }] as const;
export type CodigoLinea = (typeof LINEAS)[number]['id'];
export const leerLinea = (v: string | undefined): CodigoLinea | null => (LINEAS.some((x) => x.id === v) ? (v as CodigoLinea) : null);
/** Qué se lee en cada acceso: lo que no se va a mostrar no se consulta. */
export const PARTES_ACCESO: Record<AccesoCentro, Parte[]> = {
  resumen: ['hoy', 'produccion', 'balance', 'centro', 'pendientes'], plan: ['hoy', 'produccion', 'centro', 'cobertura'], harina: ['hoy', 'produccion', 'balance', 'centro'], leche: ['hoy', 'produccion', 'balance', 'centro'], materiales: ['hoy', 'produccion', 'balance', 'centro', 'inventario'],
  eficiencia: ['hoy', 'produccion', 'centro'], personal: ['produccion', 'balance', 'desempeno'], costos: ['produccion', 'centro'], confiabilidad: ['hoy', 'produccion', 'balance', 'centro'],
};

/** Costo industrial aprobado de un producto en un mes. */
export interface CostoMes { mes: string; producto: string; version: number; usd_t: number; toneladas: number | null; aprobado: string | null }
export interface DatosCentro {
  /** null: no se pudo leer. */ paradas: Parada[] | null; equipos: EquipoLinea[]; silos: Map<string, SiloMaterial>; lotes: LoteSinTurno[] | null; nombresLote: Map<string, { codigo: string; estado: string }>;
  motivos: Map<string, string>; productos: Map<string, string>; /** Clases comerciales activas de cada línea. */ clases: Map<string, string[]>;
  /** undefined: no se pudo leer; null: no hay ninguna aprobada. */ formula: Formula | null | undefined; /** Turnos del período con lectura de energía. */ energia: number | null; costos: CostoMes[] | null; /** Último día con cierre, por línea. */ cierres: Map<string, string> | null;
  /** Lotes de cada adición, según su movimiento. */ salidas?: Map<string, Salida[]>; /** Existencias de partida del período. */ iniciales?: LoteInicial[] | null; /** Cierres del día del período; null si no se pudieron leer. */ cierresDia?: CierreRegistrado[] | null; /** Desde cuándo cierra por día cada línea. */ cierreDesde?: Map<string, string | null>;
}
export interface DatosCobertura { pedidos: Cubierto[] | null; plazos?: Map<string, PlazoPedido>; oculto: boolean }

const esDe = (l: Pick<ResumenLinea, 'codigo' | 'estimado'>, c: CodigoLinea) => (l.codigo ? l.codigo === c : (c === 'harina') === l.estimado);
export const codigoDe = (l: Pick<ResumenLinea, 'codigo' | 'estimado'>): CodigoLinea => (esDe(l, 'harina') ? 'harina' : 'leche');
const kgTurno = (t: TurnoPanel) => num(t.estimado ? t.llenado_kg : t.envasado_kg) || null;

/** Lo de un solo turno, con la misma forma que el resumen de la línea. */
function lineaDeTurno(l: ResumenLinea, t: TurnoPanel | undefined, eventos: EventoBalance[]): ResumenLinea {
  const es = eventos.filter((e) => e.turno_id === t?.id), kg = (f: (e: EventoBalance) => boolean) => suma(es.filter(f).map((e) => Number(e.kg))), merma = (d: string) => kg((e) => e.tipo === 'merma' && (e.destino ?? 'descarte') === d), n = t ? 1 : 0, aprobado = t?.estado === 'aprobado' ? 1 : 0;
  return { ...l, turnos: n, aprobados: aprobado, provisionales: n - aprobado, produccion_kg: t ? kgTurno(t) ?? 0 : 0, llenado_kg: num(t?.llenado_kg) ?? 0, envasado_kg: num(t?.envasado_kg) ?? 0, materia_prima_kg: kg((e) => e.tipo === 'consumo'), soya_kg: kg((e) => e.tipo === 'consumo' && e.clase === 'materia_prima'), aditivos_kg: kg((e) => e.tipo === 'consumo' && e.clase === 'aditivo'),
    his_ext_kg: merma('his_ext'), descarte_kg: merma('descarte'), reproceso_kg: 0, merma_kg: kg((e) => e.tipo === 'merma'), rendimiento_pct: null, dias_con_rendimiento: 0, dias_sin_cierre: 0, oee: null, dias: [], productos: [], harina: l.harina && { ...l.harina, envasado_silo_kg: 0, cortes: [] },
    horas: { ...l.horas, horario_h: num(t?.horario_h) ?? 0, marcha_h: num(t?.marcha_h) ?? 0, parada_min: num(t?.parada_min) ?? 0 } };
}
/** Deja solo la línea elegida y, si se pidió, el último turno del día de planta. Ninguna cifra se vuelve a calcular con otro universo: se quitan filas enteras. */
export function recortar(d: DatosPanel, linea: CodigoLinea | null, turno = false): DatosPanel {
  const pr = d.produccion;
  if (!pr || pr.error || (!linea && !turno)) return d;
  const lineas = linea ? pr.lineas.filter((l) => esDe(l, linea)) : pr.lineas, ids = new Set(lineas.map((l) => l.linea_id)), vigentes = new Set<string>();
  if (turno) for (const id of ids) { const o = (d.planta?.turnos ?? []).filter((t) => t.linea_id === id && t.fecha === d.planta!.dia).sort((a, b) => (b.abierto_en ?? '').localeCompare(a.abierto_en ?? '')), t = o.find((x) => x.estado === 'abierto') ?? o[0]; if (t) vigentes.add(t.id); }
  const va = (x: { linea_id: string }, id: string) => ids.has(x.linea_id) && (!turno || vigentes.has(id)), turnos = pr.turnos.filter((t) => va(t, t.id)), propios = new Set(turnos.map((t) => t.id)), eventos = pr.eventos && (turno ? pr.eventos.filter((e) => propios.has(e.turno_id)) : pr.eventos), c = pr.cumplimiento, metas = c?.turnos.filter((t) => va(t, t.id)) ?? [];
  const produccion: DatosProduccion = { ...pr, turnos, eventos, manoObra: pr.manoObra.filter((t) => va(t, t.turno_id)), lineas: turno ? lineas.map((l) => lineaDeTurno(l, turnos.find((t) => t.linea_id === l.linea_id), eventos ?? [])) : lineas, previas: turno ? null : pr.previas?.filter((l) => ids.has(l.linea_id)) ?? null,
    cumplimiento: c && { ...c, turnos: metas, dias: turno ? metas.map((t) => ({ fecha: t.fecha, linea_id: t.linea_id, linea: t.linea, plan_kg: t.meta_kg, real_kg: t.real_kg })) : c.dias.filter((x) => ids.has(x.linea_id)) } };
  return { ...d, produccion, centro: d.centro && { ...d.centro, paradas: d.centro.paradas?.filter((x) => va(x, x.turno_id)) ?? null, lotes: turno ? [] : d.centro.lotes?.filter((x) => !linea || x.linea_id === null || ids.has(x.linea_id)) ?? null } };
}

/** Capacidad de los silos con lo que ya se leyó para saber si hay un conteo a ciegas. */
export function capacidadCentro(d: DatosPanel): Capacidad | null { const l = d.produccion?.lineas.find((x) => x.estimado); return d.saldoSilos ? capacidadHarina(d.saldoSilos, ritmoHarina(l, nominalDe(d, l)), cursoDe(d)) : null; }
/** Lo que el turno abierto de harina ya hizo y no anotó. */
export function cursoDe(d: DatosPanel): EnCurso | null { const l = d.produccion?.lineas.find((x) => x.estimado); return enCurso(d.planta, l?.linea_id, ritmoHarina(l, nominalDe(d, l)).ritmo); }
export const cierresDe = (d: DatosPanel): CierrePendiente[] => (d.produccion && !d.produccion.error ? cierresPendientes(d.produccion.lineas, d.produccion.turnos, d.planta?.turnos ?? [], d.centro?.cierresDia ?? null, d.planta?.ahora ?? d.leido, d.centro?.cierreDesde, porDeclararDe(d)) : []);
/** Kilos por hora de las máquinas juntas: la suma de sus capacidades nominales o, si no están cargadas, la de la línea. */
export function nominalDe(d: DatosPanel, l: Pick<ResumenLinea, 'linea_id' | 'capacidad_kg_h'> | undefined): number | null {
  const eq = d.centro?.equipos.filter((e) => e.linea_id === l?.linea_id && e.capacidad) ?? [];
  return eq.length ? suma(eq.map((e) => e.capacidad)) : num(l?.capacidad_kg_h) || null;
}
export const conciliaciones = (d: DatosPanel): Conciliacion[] => (d.produccion && !d.produccion.error ? d.produccion.lineas.map((l) => conciliar(l, { ...d.produccion!, lotes: d.centro?.lotes ?? null }, d.planta?.dia ?? d.hoy)).filter((x): x is Conciliacion => !!x) : []);

/** Supuestos con que arranca la proyección de harina: lo registrado hoy, la meta de hoy, las horas que quedan y el ritmo con que el ERP estima cada turno. La capacidad nominal es el tope. */
export function supuestosHoy(d: DatosPanel): { s: Supuestos; nominal: number } | null {
  const l = d.produccion?.lineas.find((x) => x.estimado), h = l && d.planta ? lineasHoy([l], d.planta)[0]! : null, { nominal, ritmo } = ritmoHarina(l, nominalDe(d, l)), cap = capacidadCentro(d), curso = cursoDe(d)?.kg ?? 0;
  if (!h || !nominal || !ritmo || !d.planta?.resumen) return null;
  // Lo que el turno abierto ya hizo cuenta en el día y ocupa lugar, aunque nadie lo haya anotado. Va aparte para que se vea que es una estimación.
  return { nominal, s: { hecho: (h.produccion.kg ?? 0) + curso, sinAnotar: curso, meta: h.plan.kg, horas: Math.round(horasRestantes(d.planta.dia, d.planta.ahora) * 10) / 10, paradas: 0, ritmo, envasado: 0, espacio: cap?.proyectado ?? null, insumos: null } };
}

/** Las dos líneas del Centro de control: el período elegido arriba y, aparte, el estado de ahora. */
export interface TarjetaLinea { codigo: CodigoLinea; h: LineaHoy; periodo: Indicador; meta: { t: string; pct: number | null }; /** Lo de hoy cuando el período es otro. */ hoy: string | null; senal: string; proyeccion: { t: string; tono?: Tono }; confianza: { t: string; tono?: Tono }; horario: string }
export function tarjetasLinea(d: DatosPanel): TarjetaLinea[] {
  const pr = d.produccion, planta = d.planta;
  if (!pr || pr.error || !planta) return [];
  return pr.lineas.map((l): TarjetaLinea => {
    const h = lineasHoy([l], planta)[0]!, dias = pr.cumplimiento?.dias.filter((x) => x.linea_id === l.linea_id) ?? [], unDia = d.periodo.desde === d.periodo.hasta && d.periodo.hasta === planta.dia, usar = unDia ? dias : dias.filter((x) => x.fecha < planta.dia), con = usar.filter((x) => (num(x.plan_kg) ?? 0) > 0), plan = suma(con.map((x) => num(x.plan_kg))), kg = num(l.produccion_kg) || null;
    const pct = !plan ? null : unDia ? (kg === null ? null : (kg / plan) * 100) : (suma(con.map((x) => num(x.real_kg))) / plan) * 100, sup = l.estimado ? supuestosHoy({ ...d, produccion: { ...pr, lineas: [l] } }) : null, p = sup && proyectar(sup.s, sup.nominal), eq = d.centro?.equipos.filter((e) => e.linea_id === l.linea_id && e.conHorometro) ?? [];
    const t = (planta.turnos ?? []).filter((x) => x.linea_id === l.linea_id && (x.estado === 'abierto' || x.fecha === planta.dia)).sort((a, b) => (b.abierto_en ?? '').localeCompare(a.abierto_en ?? ''))[0], prov = Number(l.provisionales) || 0;
    return {
      codigo: codigoDe(l), h, periodo: indicadorProduccion(l, pr.previas?.find((x) => x.linea_id === l.linea_id), d.periodo),
      meta: !pr.cumplimiento ? { t: 'No se pudo leer el plan', pct: null } : !plan ? { t: unDia ? 'Sin meta aprobada' : 'Sin días cerrados con meta', pct: null } : { pct, t: unDia ? `${pct === null ? '' : `${cifra(pct, '%')} de `}${cifra(plan, 'kg')} de meta${kg !== null && kg < plan ? `. Faltan ${cifra(plan - kg, 'kg')}` : ''}` : `${cifra(pct!, '%')} de la meta en ${con.length} ${con.length === 1 ? 'día cerrado' : 'días cerrados'}` },
      hoy: unDia ? null : `Hoy ${h.produccion.kg ? h.produccion.t : h.produccion.t.toLowerCase().replace(/ hoy$/, '')}${h.avance.pct !== null ? `, ${h.avance.t} de la meta` : ''}`,
      senal: h.fisico.t !== 'Marcha sin confirmar' ? h.fisico.t : eq.some((e) => e.enServicio) ? 'Sin señal del horómetro' : eq.length ? `Horómetros: ${textoHorometro(eq[0]!).toLowerCase()}` : 'La línea no tiene horómetro',
      horario: t?.abierto_en ? `${fechaHoraBo(t.abierto_en).slice(11)} a ${t.cerrado_en ? fechaHoraBo(t.cerrado_en).slice(11) : 'ahora'}` : 'Sin turno hoy',
      proyeccion: !l.estimado ? { t: 'Sin confirmar: falta un ritmo validado' } : !sup || !p ? { t: 'Sin base para proyectar' } : !sup.s.meta ? { t: 'Sin meta con la que comparar' } : { t: p.falta ? `Faltarían ${cifra(p.falta, 'kg')}. Limita: ${p.limita === 'espacio' ? 'el espacio' : p.limita === 'horas' ? 'las horas' : 'sin horas'}` : 'Alcanza la meta al ritmo que estima el ERP', tono: p.falta ? 'atencion' : undefined },
      confianza: !Number(l.turnos) ? { t: 'Sin turnos' } : { t: prov ? `${prov} de ${l.turnos} ${Number(l.turnos) === 1 ? 'turno' : 'turnos'} sin aprobar` : 'Todos los turnos aprobados', tono: prov ? 'atencion' : 'bien' },
    };
  });
}

/** Cuánto respaldo tienen las cifras a la vista. Cada renglón es un control distinto: no se promedian. */
export function respaldo(d: DatosPanel): { t: string; v: string; tono?: Tono }[] {
  const pr = d.produccion;
  if (!pr || pr.error) return [];
  const ts = suma(pr.lineas.map((l) => Number(l.turnos))), prov = suma(pr.lineas.map((l) => Number(l.provisionales))), pesado = suma((pr.eventos ?? []).filter((e) => e.tipo === 'envasado' && e.peso_origen === 'pesado').map((e) => Number(e.kg))), cs = conciliaciones(d), residual = suma(cs.map((x) => Math.abs(x.residual))), eq = d.centro?.equipos.filter((e) => e.conHorometro) ?? [];
  return [
    { t: 'Turnos sin aprobar', v: ts ? `${prov} de ${ts}` : 'Sin turnos', tono: prov ? 'atencion' : undefined },
    ...(d.centro ? [{ t: 'Cierres', v: `${textoCierres(cierresDe(d))}${d.centro.cierresDia === null ? '. Los del día no se pudieron leer' : ''}`, tono: contarCierres(cierresDe(d)).vencidos ? 'alerta' as const : undefined }] : []),
    { t: 'Producción pesada', v: !pr.eventos ? 'No se pudo leer' : pesado ? cifra(pesado, 'kg') : 'Ninguna', tono: pesado ? undefined : 'atencion' },
    ...(pr.oculto ? [] : [{ t: 'Tablero y Cumplimiento', v: !cs.length ? 'Sin conciliar' : !cs.some((x) => x.diferencia) ? 'Coinciden' : residual ? `${kgExacto(residual).t} sin explicar` : 'No coinciden; causas explicadas', tono: cs.some((x) => x.diferencia) ? 'atencion' as const : undefined }]),
    ...(eq.length ? [{ t: 'Horómetros', v: eq.every((e) => e.enServicio) ? 'En servicio' : textoHorometro(eq.find((e) => !e.enServicio)!) }] : []),
    { t: 'Fórmula vigente', v: d.centro?.formula === undefined ? 'No se pudo leer' : d.centro.formula ? `${d.centro.formula.codigo}, versión ${d.centro.formula.version}` : 'Ninguna aprobada', tono: d.centro?.formula === null ? 'atencion' : undefined },
  ];
}

/** Un asunto de producción: lo ve el panel o lo dice un aviso ya abierto. */
export interface Caso { id: string; clase: ClaseDecision; titulo: string; dato: string; consecuencia: string; responsable: string; plazo: string; vencido: boolean; desde: string | null; enlace: string; corto?: string }
const ORDEN: ClaseDecision[] = ['seguridad', 'calidad', 'parada', 'comercial', 'economica', 'seguimiento'];
const SIN_PLAZO = { plazo: 'Sin plazo fijado', vencido: false, desde: null };
/** Lo que el panel deduce de las cifras. El responsable es el área que tiene el registro; el plazo no se inventa. */
export function casosPanel(d: DatosPanel, ir: (a: AccesoCentro) => string): Caso[] {
  const r: Caso[] = [], pr = d.produccion, cap = capacidadCentro(d), llenos = alLimite(cap), ciego = !!pr?.oculto;
  if (llenos.length) r.push({ id: 'espacio', clase: 'parada', titulo: 'Verificar dónde descargar antes de seguir', corto: `${llenos.length === 1 ? 'Un silo' : `${llenos.length} silos`} al límite en libros`, dato: `${llenos.map((x) => x.codigo).join(' y ')} al límite. Espacio en libros: ${cifra(cap!.libre, 'kg')}`, consecuencia: 'Si no hay espacio real, la línea para o la harina se derrama.', responsable: 'Almacenes', enlace: ir('materiales'), ...SIN_PLAZO });
  const pend = cierresDe(d), dias = (xs: string[]) => [...new Set(xs)].sort().map((x) => fechaBo(x).slice(0, 5)).join(', ');
  if (pr && !pr.error && pr.eventos && !ciego) for (const l of pr.lineas) {
    // Un día cuyo cierre todavía está en plazo no es un registro que falte: se muestra en Cierres, no como asunto.
    const enPlazo = new Set(pend.filter((x) => x.que === 'dia' && x.linea_id === l.linea_id && x.situacion === 'en-plazo').map((x) => x.fecha)), ts = pr.turnos.filter((t) => t.linea_id === l.linea_id && t.estado !== 'abierto' && !enPlazo.has(t.fecha)), b = balancePeriodo(ts, pr.eventos, l.estimado, pr.proceso ?? []);
    if (b.sinEntradas > 0) { const con = [...new Set(ts.filter((t) => (kgTurno(t) ?? 0) > 0 && !pr.eventos!.some((e) => e.tipo === 'consumo' && ts.some((x) => x.id === e.turno_id && x.fecha === t.fecha))).map((t) => t.fecha))].sort(); r.push({ id: `entradas-${l.linea_id}`, clase: 'economica', titulo: `Completar lo que entró a ${l.linea.toLowerCase()}`, corto: `${cifra(b.sinEntradas, 'kg')} sin entradas anotadas`, dato: `${cifra(b.sinEntradas, 'kg')} producidos el ${dias(con)} sin consumo ni cierre`, consecuencia: 'El balance queda incompleto y el rendimiento no se puede calcular.', responsable: 'Producción', enlace: ir(codigoDe(l)), ...SIN_PLAZO, desde: con[0] ?? null }); }
  }
  const tarde = pend.filter((x) => x.situacion === 'vencido');
  if (tarde.length) r.push({ id: 'cierres-vencidos', clase: 'seguimiento', titulo: 'Hacer los cierres vencidos', corto: tarde.length === 1 ? 'Un cierre vencido' : `${tarde.length} cierres vencidos`, dato: tarde.slice(0, 4).map((x) => `${x.que === 'dia' ? 'Día' : 'Turno'} ${fechaBo(x.fecha).slice(0, 5)}, ${x.linea.toLowerCase()}`).join('. '), consecuencia: 'Lo que entró y salió esos días no llega a los libros.', responsable: 'Producción', enlace: ir('confiabilidad'), plazo: tarde[0]!.limite ? `Venció el ${fechaHoraBo(tarde[0]!.limite)}` : 'Vencido', vencido: true, desde: tarde[0]!.fecha });
  if (!ciego) { const cs = conciliaciones(d).filter((x) => Math.abs(x.diferencia) >= 1); if (cs.length) r.push({ id: 'dos-cifras', clase: 'seguimiento', titulo: 'Decidir qué se hace con los lotes sin turno', corto: `${cs.length === 1 ? 'Una línea' : `${cs.length} líneas`} con dos cifras de producción`, dato: cs.map((x) => `${x.linea} ${x.diferencia > 0 ? '+' : ''}${kgExacto(x.diferencia).t}${x.residual ? `, ${kgExacto(x.residual).t} sin explicar` : ', explicado'}`).join('. '), consecuencia: 'Tablero y Cumplimiento muestran producciones distintas.', responsable: 'Planificación', enlace: ir('confiabilidad'), ...SIN_PLAZO }); }
  return r;
}
/** Los casos del panel y los avisos abiertos de planta, Calidad y almacenes, por gravedad. */
export function casos(d: DatosPanel, avisos: Decision[], ir: (a: AccesoCentro) => string): Caso[] {
  const propios = casosPanel(d, ir), dePlanta = avisos.filter((x) => x.clase !== 'economica' && x.clase !== 'comercial' && /planta|producci|calidad|almac|inventario/i.test(x.area) && !(x.id === 'silo_harina_sin_contar' || x.id === 'silos'));
  return [...propios, ...dePlanta.map((x): Caso => ({ id: x.id, clase: x.clase, titulo: x.titulo, dato: x.magnitud ?? x.contener ?? x.consecuencia, consecuencia: x.consecuencia, responsable: x.responsable, plazo: x.plazo, vencido: x.vencido, desde: x.desde, enlace: x.enlace }))]
    .sort((a, b) => ORDEN.indexOf(a.clase) - ORDEN.indexOf(b.clase) || Number(b.vencido) - Number(a.vencido) || (a.desde ?? '9').localeCompare(b.desde ?? '9'));
}

const lineaDe = (d: DatosPanel, c: CodigoLinea) => d.produccion?.lineas.find((l) => esDe(l, c));
const sinLeer = (titulo: string): Seccion[] => [{ titulo, nota: 'No se pudo leer esta información. Vuelva a cargar la página.' }];
const CIEGO = 'Tampoco se muestran consumos, envasado ni conciliaciones, porque con ellos se deduce un saldo.';

/** Meta, avance y ritmo de hoy. Sin meta positiva no se divide. */
export function tablaAvance(d: DatosPanel): Tabla {
  const h = d.planta ? horasRestantes(d.planta.dia, d.planta.ahora) : 0, ls = d.produccion?.lineas ?? [];
  return {
    id: 'avance-hoy', titulo: 'Avance de hoy', nota: d.planta ? `Día de planta ${fechaBo(d.planta.dia)}, de 03:00 a 03:00. Quedan ${enHoras(h)} de reloj; cuántas se trabajan depende de los turnos. El día está abierto: el avance es parcial.` : undefined,
    columnas: [{ t: 'Línea' }, { t: 'Meta', der: true }, { t: 'Registrado', der: true }, { t: 'Avance', der: true }, { t: 'Falta', der: true }, { t: 'Ritmo necesario', der: true }, { t: 'Ritmo del ERP', der: true }, { t: 'Ritmo nominal', der: true }, { t: 'Lectura' }], vacio: 'No se pudo leer el día.', enlace: { t: 'Abrir metas', href: '/produccion/metas' },
    filas: !d.planta ? [] : lineasHoy(ls, d.planta).map((x) => {
      const l = ls.find((y) => y.linea_id === x.id)!, { nominal, ritmo } = l.estimado ? ritmoHarina(l, nominalDe(d, l)) : { nominal: null, ritmo: null }, meta = x.plan.kg, kg = x.produccion.kg, r = meta ? ritmoRequerido(meta, kg ?? 0, h) : null, falta = meta ? Math.max(0, meta - (kg ?? 0)) : null;
      const lee: CeldaTabla = !meta ? { t: 'Sin meta no hay avance que medir' } : kg === null ? { t: 'Sin producción anotada: no se puede decir si va atrasada', tono: 'atencion' } : falta === 0 ? { t: 'Meta alcanzada', tono: 'bien' } : r === null ? { t: `Jornada concluida. Faltaron ${cifra(falta!, 'kg')}`, tono: 'alerta' } : nominal && r > nominal ? { t: 'Ni a ritmo nominal alcanza el tiempo', tono: 'alerta' } : ritmo && r > ritmo ? { t: 'No alcanza al ritmo con que el ERP estima; sí a ritmo nominal', tono: 'atencion' } : nominal ? { t: 'Posible en horas; vea espacio e insumos' } : { t: 'Falta un ritmo validado para comparar' };
      return [{ t: x.nombre }, { t: x.plan.t, v: meta }, { t: x.produccion.t, v: kg }, { t: x.avance.t, v: x.avance.pct === null ? null : Math.round(x.avance.pct * 10) / 10 }, falta === null ? { t: 'Sin base', v: null } : kgCelda(falta), r === null ? { t: meta ? 'Sin tiempo' : 'Sin base', v: null } : { t: `${cifra(r, 'kg')} por hora`, v: Math.round(r) }, ritmo ? { t: `${cifra(ritmo, 'kg')} por hora`, v: ritmo } : { t: 'Sin validar', v: null }, nominal ? { t: `${cifra(nominal, 'kg')} por hora`, v: nominal } : { t: 'Sin validar', v: null }, lee];
    }),
  };
}
/** Días cerrados con una meta positiva: suma de lo producido sobre suma de metas, no promedio de porcentajes. */
function tablaCerrados(d: DatosPanel): Tabla {
  const c = d.produccion?.cumplimiento, r = c ? resumenCumplimiento(c, d.planta?.dia ?? d.hoy) : null, dia = d.planta?.dia ?? d.hoy;
  return {
    id: 'cerrados', titulo: 'Días cerrados contra su meta', nota: 'Suma lotes, igual que Cumplimiento del plan. Un día sin meta no entra en el porcentaje y su volumen se muestra aparte.', columnas: [{ t: 'Línea' }, { t: 'Días con meta', der: true }, { t: 'Meta', der: true }, { t: 'Producido esos días', der: true }, { t: 'Cumplimiento', der: true }, { t: 'Producido sin meta', der: true }],
    vacio: c ? 'No hay días cerrados en el período.' : 'No se pudo leer el plan.', enlace: { t: 'Abrir cumplimiento', href: `/produccion/cumplimiento?desde=${d.periodo.desde}&hasta=${d.periodo.hasta}` },
    filas: (d.produccion?.lineas ?? []).flatMap((l) => { const ds = c?.dias.filter((x) => x.linea_id === l.linea_id && x.fecha < dia) ?? [], con = ds.filter((x) => (num(x.plan_kg) ?? 0) > 0), plan = suma(con.map((x) => num(x.plan_kg))), real = suma(con.map((x) => num(x.real_kg))); return !r || !ds.length ? [] : [[{ t: l.linea }, { t: `${con.length} de ${ds.length}`, v: null }, plan ? kgCelda(plan) : { t: 'Sin meta', v: null }, plan ? kgCelda(real) : { t: '—', v: null }, plan ? { t: cifra((real / plan) * 100, '%'), v: Math.round((real / plan) * 1000) / 10 } : { t: 'Sin base', v: null }, kgCelda(suma(ds.map((x) => num(x.real_kg))) - real)]]; }),
  };
}
function plan(d: DatosPanel): Seccion[] {
  const pr = d.produccion!, k = d.cobertura, xs = k?.pedidos ?? null, p = xs ? proximas(xs, d.hoy) : null;
  return [
    { titulo: 'Hoy', tablas: [tablaAvance(d)] },
    { titulo: 'Período', nota: `${textoTramo(d.periodo)}. Hoy no cuenta en el porcentaje.`, indicadores: [indicadorPlan(pr.cumplimiento, d.planta?.dia ?? d.hoy, d.periodo)], graficos: graficosPlan(pr.cumplimiento, pr.lineas), tablas: pr.oculto ? [] : [tablaCerrados(d)] },
    { titulo: 'Pedidos que dependen de la planta', nota: !k ? undefined : !xs ? 'No se pudieron leer los compromisos.' : `Situación de ahora, no del período. ${p!.vencidas.length ? `${p!.vencidas.length} ya vencieron. ` : ''}Cada kilo se asigna a un solo pedido y una clase no cubre a otra.`, tablas: xs ? [tablaProximas(xs, d.hoy, k!.oculto, k!.plazos), ...(k!.oculto ? [] : [{ ...tablaCobertura(xs, d.hoy), plegada: true }])] : [] },
  ];
}

/** Las seis clases con lo que se anotó de cada una. La que nadie anotó no vale cero. */
export function tablaClases(l: ResumenLinea, d: DatosPanel): Tabla {
  const pr = d.produccion!, ids = new Set(pr.turnos.filter((t) => t.linea_id === l.linea_id).map((t) => t.id)), es = (pr.eventos ?? []).filter((e) => e.tipo === 'envasado' && ids.has(e.turno_id)), nombre = (e: EventoBalance) => (e.producto_id && d.centro?.productos.get(e.producto_id)) || 'Sin clase anotada';
  const clases = [...new Set([...(d.centro?.clases.get(l.linea_id) ?? []), ...es.map(nombre)])].sort((a, b) => a.localeCompare(b, 'es', { numeric: true })), total = suma(es.map((e) => Number(e.kg)));
  return {
    id: `clases-${l.codigo ?? l.linea_id}`, titulo: 'Producción por clase comercial', nota: 'Sacos a peso nominal. Un saco pesado como muestra no convierte al resto en pesado.', columnas: [{ t: 'Clase' }, { t: 'Peso nominal', der: true }, { t: 'Pesado', der: true }, { t: 'Parte', der: true }], vacio: 'Sin producción anotada en el período.',
    filas: total ? clases.map((c) => { const xs = es.filter((e) => nombre(e) === c), pes = suma(xs.filter((e) => e.peso_origen === 'pesado').map((e) => Number(e.kg))), kg = suma(xs.map((e) => Number(e.kg))); return !xs.length ? [{ t: c }, { t: 'Nada anotado', v: null }, { t: '—', v: null }, { t: '—', v: null }] : [{ t: c }, kgCelda(kg - pes), pes ? kgCelda(pes) : { t: 'Ninguno', v: null }, { t: cifra((kg / total) * 100, '%'), v: Math.round((kg / total) * 1000) / 10 }]; }) : [],
  };
}
const DESTINO_MERMA: Record<string, string> = { his_ext: 'Vuelve a la extrusora como HIS-EXT', descarte: 'Descarte que se vende', partido: 'Grano partido', harina: 'Pasa a harina' };
/** Cada subproducto por separado: juntarlos por destino esconde cuál creció. */
export function tablaSubproductos(l: ResumenLinea, d: DatosPanel): Tabla {
  const pr = d.produccion!, ids = new Set(pr.turnos.filter((t) => t.linea_id === l.linea_id).map((t) => t.id)), g = new Map<string, EventoBalance[]>();
  for (const e of pr.eventos ?? []) if (e.tipo === 'merma' && ids.has(e.turno_id)) { const k = `${(e.motivo_id && d.centro?.motivos.get(e.motivo_id)) || 'Sin concepto anotado'}|${e.destino ?? 'descarte'}`; g.set(k, [...(g.get(k) ?? []), e]); }
  const filas = [...g].map(([k, xs]) => { const [t, destino] = k.split('|') as [string, string]; return { t, destino, kg: suma(xs.map((e) => Number(e.kg))), n: xs.length }; }).sort((a, b) => b.kg - a.kg);
  return { id: `subproductos-${l.codigo ?? l.linea_id}`, titulo: 'Subproductos por concepto', nota: 'El destino es el que anotó el turno, según el catálogo vigente. No son merma: tienen uso o venta.', columnas: [{ t: 'Concepto' }, { t: 'Kilos', der: true }, { t: 'Destino' }, { t: 'Registros', der: true }], vacio: 'Ningún subproducto anotado en el período.', enlace: { t: 'Abrir balance', href: '/produccion/balance' },
    filas: filas.map((x) => [{ t: x.t }, kgExacto(x.kg), { t: DESTINO_MERMA[x.destino] ?? x.destino }, { t: String(x.n), v: x.n }]) };
}
/** De qué lotes salió la producción de los turnos, con lo que decidió Calidad. */
export function tablaPorLote(l: ResumenLinea, d: DatosPanel): Tabla {
  const pr = d.produccion!, turno = new Map(pr.turnos.filter((t) => t.linea_id === l.linea_id).map((t) => [t.id, t])), g = new Map<string, EventoBalance[]>();
  for (const e of pr.eventos ?? []) if ((e.tipo === 'envasado' || e.tipo === 'llenado') && turno.has(e.turno_id)) g.set(e.lote_id ?? '', [...(g.get(e.lote_id ?? '') ?? []), e]);
  const primero = (xs: EventoBalance[]) => xs.map((e) => turno.get(e.turno_id)!.fecha).sort()[0]!;
  return { id: `lotes-${l.codigo ?? l.linea_id}`, titulo: `Producción por lote, ${l.linea.toLowerCase()}`, plegada: true, nota: 'Un turno puede dar varios lotes y un lote juntar varios turnos: los kilos son los de cada registro, sin repartir.', columnas: [{ t: 'Lote' }, { t: 'Desde' }, { t: 'Turnos', der: true }, { t: 'Kilos', der: true }, { t: 'Cómo se obtuvo' }, { t: 'Calidad' }], vacio: 'Sin registros en el período.', enlace: { t: 'Abrir lotes', href: '/lotes' },
    filas: [...g].sort(([, a], [, b]) => primero(b).localeCompare(primero(a))).map(([id, xs]) => { const n = d.centro?.nombresLote.get(id); return [{ t: n?.codigo ?? 'Sin lote anotado' }, { t: fechaBo(primero(xs)) }, { t: String(new Set(xs.map((e) => e.turno_id)).size), v: new Set(xs.map((e) => e.turno_id)).size }, kgCelda(suma(xs.map((e) => Number(e.kg)))), { t: xs.every((e) => e.estimada) ? 'Estimado' : xs.every((e) => e.peso_origen === 'pesado') ? 'Pesado' : 'Declarado, peso nominal' }, { t: n ? nombreEstadoLote(n.estado) : 'Sin dato' }]; }) };
}
/** Las tres cifras juntas: el total no se reemplaza por el resto comparable, aunque ese resto sea casi cero. */
export function indicadoresBalance(l: ResumenLinea, d: DatosPanel): Indicador[] {
  const pr = d.produccion!, base = { unidad: 'kg' as const, certeza: 'calculado' as const, fuente: 'Turnos de planta', corte: textoTramo(d.periodo), enlace: '/produccion/balance' };
  const t = { ...base, id: 'balance-total', nombre: 'Diferencia total', alcance: 'Todo lo que entró menos todo lo que salió' }, s = { ...base, id: 'balance-sin-entradas', nombre: 'Producido sin entradas anotadas', alcance: 'Días con producción y sin consumo registrado, también los que siguen en plazo', certeza: 'declarado' as const }, c = { ...base, id: 'balance-comparable', nombre: 'Diferencia de los días completos', alcance: 'Solo los días con entradas y salidas' };
  if (!pr.eventos) return [t, s, c].map((x) => sinCifra(x, 'lectura', 'No se pudieron leer los registros de los turnos.'));
  const b = balancePeriodo(pr.turnos.filter((x) => x.linea_id === l.linea_id && x.estado !== 'abierto'), pr.eventos, l.estimado, pr.proceso ?? []);
  if (!b.sale && !b.entra) return [t, s, c].map((x) => sinCifra(x, 'registro', 'Sin registros en el período.'));
  const total = b.entra + b.proceso - b.sale, ex = (v: number) => (Number.isInteger(Math.round(v * 10) / 10) ? {} : { ademas: `Exacto: ${kgExacto(v).t}` });
  return [{ ...t, valor: total, ...ex(total), falta: b.sinEntradas ? 'validacion' : undefined, nota: b.sinEntradas ? 'Incluye días sin entradas anotadas: no es una pérdida ni un consumo.' : 'No es merma comprobada.', tono: 'neutro' },
    b.sinEntradas ? { ...s, valor: b.sinEntradas, falta: 'validacion', nota: 'No se suponen iguales a la soya ni a una pérdida. Falta el cierre de esos días.', tono: 'atencion' } : { ...s, valor: 0, nota: 'Todos los días con producción tienen entradas.', tono: 'bien' },
    b.diferencia === null ? sinCifra(c, 'insuficiente', 'Ningún día tiene entradas anotadas.') : { ...c, valor: b.diferencia, ...ex(b.diferencia), nota: b.entraEstimado > 0 || pr.eventos.some((e) => e.cierre_dia_id) ? 'Parte de la entrada se calculó desde la salida: que cuadre no la comprueba.' : 'No reemplaza al total.', tono: 'neutro' }];
}
function linea(todo: DatosPanel, c: CodigoLinea): Seccion[] {
  const d = recortar(todo, c), l = lineaDe(d, c), pr = d.produccion!;
  if (!l) return [{ titulo: LINEAS.find((x) => x.id === c)!.texto, nota: 'Esta línea no está en la selección o no tiene datos.' }];
  const todas = seccionesProduccion(pr, d.periodo, d.planta?.dia ?? d.hoy), propia = todas.find((s) => s.titulo === l.linea)!, ciego = !!pr.oculto, detalle = todas.at(-1)!;
  const incompleto = !ciego && pr.eventos ? balancePeriodo(pr.turnos.filter((x) => x.linea_id === l.linea_id && x.estado !== 'abierto'), pr.eventos, l.estimado).sinEntradas > 0 : false, produccion = indicadorProduccion(l, pr.previas?.find((x) => x.linea_id === l.linea_id), d.periodo);
  return [
    { titulo: ciego ? l.linea : incompleto ? 'Balance incompleto' : `Balance de ${l.linea.toLowerCase()}`, nota: ciego ? propia.nota : incompleto ? 'Hay producción sin entradas anotadas. Las tres cifras van juntas: ninguna reemplaza a otra.' : 'La diferencia puede ser producto en proceso, humedad que se pierde o un registro que falta.', indicadores: [produccion, ...(ciego ? [] : indicadoresBalance(l, d))] },
    ...(ciego ? [] : c === 'leche' ? [{ titulo: 'Clases y subproductos', tablas: [tablaClases(l, d), tablaSubproductos(l, d)] }] : []),
    { titulo: 'Entradas, salidas y respaldo', nota: ciego ? undefined : propia.nota, indicadores: propia.indicadores?.filter((i) => !/^(diferencia|costo)/.test(i.id)), tablas: propia.tablas },
    ...(ciego ? [] : [{ titulo: 'Trazabilidad', tablas: [tablaPorLote(l, d)] }]), detalle,
  ];
}
function materiales(d: DatosPanel): Seccion[] {
  const pr = d.produccion!, h = lineaDe(d, 'harina'), le = lineaDe(d, 'leche'), cap = capacidadCentro(d), inv = d.inventario, kg = (l: ResumenLinea | undefined, f: (e: EventoBalance) => boolean) => { const ids = new Set(pr.turnos.filter((t) => t.linea_id === l?.linea_id).map((t) => t.id)); return suma((pr.eventos ?? []).filter((e) => ids.has(e.turno_id) && f(e)).map((e) => Number(e.kg))); };
  if (pr.oculto) return [{ titulo: 'Materiales', nota: `${pr.oculto.nota} ${CIEGO}` }];
  const mezcla = h && pr.eventos ? ingredientes(pr.eventos, new Set(pr.turnos.filter((t) => t.linea_id === h.linea_id).map((t) => t.id)), d.centro?.silos ?? new Map(), d.centro?.salidas) : null;
  return [
    { titulo: 'Mezcla e HIS-EXT', nota: 'Período elegido.', tablas: [...(h ? [mezcla ? tablaMezcla(mezcla, d.centro ? d.centro.formula : undefined) : { id: 'mezcla', titulo: 'Mezcla común de las dos extrusoras', columnas: [{ t: 'Ingrediente' }], filas: [], vacio: 'No se pudieron leer los registros de los turnos.' }] : []), ...(h && le ? [tablaHisExt(kg(le, (e) => e.tipo === 'merma' && e.destino === 'his_ext'), kg(h, (e) => e.tipo === 'consumo' && e.clase === 'subproducto'), !!pr.eventos)] : [])] },
    { titulo: 'Espacio y autonomía', nota: 'Situación de ahora, no del período.', indicadores: inv ? [indicadorAutonomia(inv)] : [], tablas: [...(cap ? [tablaCapacidad(cap)] : []), ...(inv?.materias ? [tablaMaterias(inv.materias)] : [])] },
  ];
}
function eficiencia(d: DatosPanel): Seccion[] {
  const pr = d.produccion!, c = d.centro, horas = (l: ResumenLinea) => num(l.horas?.horario_h) ?? 0;
  const equipos = pr.lineas.flatMap((l) => (c?.equipos ?? []).filter((e) => e.linea_id === l.linea_id).map((e) => ({ e, l }))), nominal = suma(equipos.map((x) => x.e.capacidad)), par = (id: string) => minutosNetos((c?.paradas ?? []).filter((p) => p.equipo_id === id));
  const fila = (t: string, cap: number | null, reloj: string, min: number | null): CeldaTabla[] => [{ t }, cap ? { t: `${cifra(cap, 'kg')} por hora`, v: cap } : { t: 'Sin cargar', v: null }, { t: reloj, tono: 'atencion' }, { t: 'Sin medir', v: null }, { t: 'Sin medir', v: null }, min === null ? { t: 'Vea abajo', v: null } : !d.centro?.paradas ? { t: 'No se pudo leer', v: null } : { t: min ? `${min} min` : 'Ninguna con su nombre', v: min || null }];
  return [
    ...(pr.lineas.some((l) => l.estimado) ? [{ titulo: 'Ritmo de la harina', tablas: [tablaRitmos(ritmoHarina(lineaDe(d, 'harina'), nominalDe(d, lineaDe(d, 'harina'))).ritmo, nominalDe(d, lineaDe(d, 'harina')))] }] : []),
    ...(d.planta ? [{ titulo: 'Paradas de hoy', tablas: [tablaParadasHoy(d)] }] : []),
    { titulo: 'Máquinas', nota: 'Las horas del turno, las de la línea y las de cada máquina son tres cosas distintas y no se reemplazan.', tablas: [{ id: 'maquinas', titulo: 'Las extrusoras, cada una y juntas', columnas: [{ t: 'Equipo' }, { t: 'Capacidad nominal', der: true }, { t: 'Horómetro' }, { t: 'Horas de marcha', der: true }, { t: 'Kilos por hora', der: true }, { t: 'Paradas anotadas', der: true }],
      nota: 'La señal de un horómetro en prueba no se usa en ninguna cuenta.', vacio: c ? 'La selección no tiene máquinas registradas.' : 'No se pudieron leer las máquinas.', enlace: { t: 'Abrir centro de control', href: '/produccion/centro-control/dispositivos' },
      filas: equipos.length ? [...equipos.map(({ e }) => fila(e.nombre, e.capacidad, textoHorometro(e), par(e.id))), ...(equipos.length > 1 ? [fila('Todas juntas', nominal || null, 'Sin base', null)] : [])] : [] }] },
    ...pr.lineas.map((l) => ({ titulo: `Paradas de ${l.linea.toLowerCase()}`, nota: horas(l) ? `En ${cifra(horas(l), 'h')} de horario de turnos.` : undefined, tablas: tablasParadas(l, c ? c.paradas : null, c?.equipos ?? []) })),
    { titulo: 'Qué falta para medir la eficiencia', tablas: [tablaMedir(d)] },
  ];
}
/** Lo que pide cada indicador y qué hay hoy. Ninguno se calcula con una parte supuesta. */
export function tablaMedir(d: DatosPanel): Tabla {
  const c = d.centro, reloj = c?.equipos.some((e) => e.enServicio) ?? false, energia = c?.energia ?? null, f = (t: string, pide: string, hay: string, falta: string): CeldaTabla[] => [{ t }, { t: 'Sin base suficiente', tono: 'neutro' }, { t: pide }, { t: hay }, { t: falta }];
  return { id: 'medir', titulo: 'Indicadores sin base suficiente', columnas: [{ t: 'Indicador' }, { t: 'Hoy' }, { t: 'Qué necesita' }, { t: 'Qué hay' }, { t: 'Qué lo resuelve' }], vacio: '', filas: [
    f('Disponibilidad por máquina', 'Horas de marcha medidas', reloj ? 'Un horómetro en servicio: falta que cubra las dos máquinas' : 'Horario del turno y paradas anotadas a mano', 'Poner en servicio los horómetros'),
    f('Desempeño', 'Producción pesada y ritmo ideal validado', 'La harina se estima con las horas: dividirla por ellas devuelve el supuesto', 'Pesar o cerrar un corte con conteo'),
    f('OEE', 'Disponibilidad, desempeño y calidad medidos', 'Ninguno de los tres con medición independiente', 'Los dos renglones de arriba y el producto conforme por turno'),
    f('Energía por tonelada', 'Energía medida y toneladas del mismo tramo', energia === null ? 'No se pudo leer' : energia ? `${energia} ${energia === 1 ? 'turno' : 'turnos'} con lectura` : 'Ninguna lectura en el período', 'Anotar el medidor al abrir y al cerrar'),
    f('Tiempo entre fallas y de reparación', 'Cada falla con su equipo, inicio y arreglo', c?.paradas ? `${c.paradas.filter((p) => !p.equipo_id).length} de ${c.paradas.length} paradas sin equipo anotado` : 'No se pudo leer', 'Anotar el equipo y la causa raíz'),
  ] };
}

/** El turno activo y el día no son lo mismo: el día suma también los turnos que ya cerraron. */
export function tablaParadasHoy(d: DatosPanel): Tabla {
  const p = d.planta!, filas = (d.produccion?.lineas ?? []).flatMap((l): CeldaTabla[][] => {
    const h = lineasHoy([l], p)[0]!, ts = (p.turnos ?? []).filter((t) => t.linea_id === l.linea_id && (t.fecha === p.dia || t.estado === 'abierto')).sort((a, b) => (a.abierto_en ?? '').localeCompare(b.abierto_en ?? ''));
    return [...ts.map((t): CeldaTabla[] => { const x = p.paradas?.get(t.id); return [{ t: l.linea }, { t: t.estado === 'abierto' ? `Turno activo, ${t.turno.toLowerCase()}` : `Turno cerrado, ${t.turno.toLowerCase()}` }, !p.paradas ? { t: 'No se pudo leer', v: null } : { t: x?.min ? `${x.min} min` : 'Ninguna', v: x?.min ?? 0 }, { t: x?.abierta ? 'Una parada sigue' : '—', tono: x?.abierta ? 'alerta' : undefined }]; }),
      [{ t: l.linea }, { t: 'Acumulado del día' }, { t: h.paradasDia.t, v: h.paradasDia.min }, { t: '—' }]];
  });
  return { id: 'paradas-hoy', titulo: 'Turno activo y acumulado del día', nota: `Día de planta ${fechaBo(p.dia)}, de 03:00 a 03:00. Dentro de un turno, lo simultáneo cuenta una vez.`, columnas: [{ t: 'Línea' }, { t: 'Qué abarca' }, { t: 'Tiempo parado', der: true }, { t: 'Ahora' }], filas, vacio: 'No se pudo leer el día.' };
}

const PESOS = [['Producción', 25], ['Calidad', 20], ['Confiabilidad de registros', 20], ['Disciplina', 15], ['Eficiencia', 10], ['Pérdidas', 10]] as const;
export const pesosSuman = () => suma(PESOS.map(([, p]) => p));
const FALTA_PESO: Record<string, string> = { 'Producción': 'Metas por turno y producción pesada', 'Calidad': 'Resultado por turno, no solo por lote', 'Confiabilidad de registros': 'Separar error de la persona, del sistema y de otra área', 'Disciplina': 'Causa anotada de cada atraso', 'Eficiencia': 'Horas de marcha medidas', 'Pérdidas': 'Balance con entradas pesadas' };
/** Los hechos de cada jefe y grupo, con su denominador. Orden alfabético: no es una clasificación. */
export function tablaPersonal(ts: TurnoRegistro[], grupos: Map<string, string>): Tabla {
  const g = new Map<string, TurnoRegistro[]>();
  for (const t of ts.filter((x) => x.estado !== 'abierto')) { const k = [t.linea, t.jefe ?? 'Sin jefe anotado', grupos.get(t.id) ?? 'Sin grupo anotado'].join('|'); g.set(k, [...(g.get(k) ?? []), t]); }
  const de = (n: number, d: number): CeldaTabla => ({ t: `${n} de ${d}, ${cifra((n / d) * 100, '%')}`, v: null });
  return { id: 'personal', titulo: 'Registro de turnos por línea, jefe y grupo', nota: 'Son hechos con su total, para conversar. Un mismo turno puede figurar tarde y devuelto. La causa sale del motivo escrito: si nadie la escribió, no se atribuye. Ningún rendimiento entra aquí.', vacio: 'No hay turnos cerrados en el período.', enlace: { t: 'Abrir turnos', href: '/produccion/turnos' },
    columnas: [{ t: 'Línea' }, { t: 'Jefe' }, { t: 'Grupo' }, { t: 'Turnos', der: true }, { t: 'Registrados tarde', der: true }, { t: 'Devueltos o reabiertos', der: true }, { t: 'Con demora propia escrita', der: true }],
    filas: [...g].sort(([a], [b]) => a.localeCompare(b, 'es')).map(([k, xs]) => { const [li, j, gr] = k.split('|') as [string, string, string], tarde = xs.filter((x) => x.registro_tardio || x.cierre_tardio), corr = xs.filter((x) => x.devuelto || x.reabierto), casos = [...new Set([...tarde, ...corr])], propios = casos.filter((x) => causa(x.motivo) === 'operador').length; return [{ t: li }, { t: j }, { t: gr }, { t: String(xs.length), v: xs.length }, de(tarde.length, xs.length), de(corr.length, xs.length), casos.length ? { t: `${propios} de ${casos.length} casos`, v: null } : { t: 'Sin casos', v: null }]; }) };
}
function personal(d: DatosPanel): Seccion[] {
  const pr = d.produccion, ids = pr && new Set(pr.lineas.map((l) => l.linea)), ts = d.desempeno?.turnos?.filter((t) => !ids || ids.has(t.linea)) ?? null, casosT = ts?.filter((t) => t.estado !== 'abierto' && (t.registro_tardio || t.cierre_tardio || t.devuelto || t.reabierto)) ?? [], cuenta = new Map<string, number>();
  if (!ts) return sinLeer('Personal');
  for (const t of casosT) { const c = CAUSA[causa(t.motivo)]; cuenta.set(c, (cuenta.get(c) ?? 0) + 1); }
  return [
    { titulo: 'Hechos del período', tablas: [tablaPersonal(ts, new Map((pr?.manoObra ?? []).filter((t) => t.equipo).map((t) => [t.turno_id, t.equipo!]))), { id: 'causas-personal', titulo: 'Causa escrita de atrasos y correcciones', columnas: [{ t: 'Causa' }, { t: 'Turnos', der: true }], filas: [...cuenta].sort((a, b) => b[1] - a[1]).map(([t, v]) => [{ t }, { t: String(v), v }]), vacio: 'No hubo atrasos ni correcciones en el período.' }] },
    { titulo: 'Ponderación propuesta', nota: 'Solo diseño: hoy no se calcula ninguna calificación y esto no cambia sueldos ni sanciones.', tablas: [{ id: 'ponderacion', titulo: 'Pesos de referencia por validar', columnas: [{ t: 'Dimensión' }, { t: 'Peso', der: true }, { t: 'Qué falta para usarla' }], vacio: '', nota: 'No se contarán en contra la falta de insumos, los cortes de energía, las fallas del ERP ni los cambios de programa. Un mismo hecho no baja dos dimensiones, y la persona puede aclarar cada caso.', filas: PESOS.map(([t, p]) => [{ t }, { t: `${p} %`, v: p }, { t: FALTA_PESO[t]! }]) }] },
  ];
}
function costos(d: DatosPanel): Seccion[] {
  const xs = d.centro?.costos, corte = textoTramo(d.periodo), pend = (t: string, que: string): CeldaTabla[] => [{ t }, { t: 'Pendiente', v: null, tono: 'atencion' }, { t: que }];
  return [
    { titulo: 'Costo industrial', nota: 'Solo cierres de costo aprobados. Un costo que falta no vale cero y no se reemplaza por un presupuesto.', tablas: [
      { id: 'costos-mes', titulo: 'Costo aprobado por producto y mes', columnas: [{ t: 'Mes' }, { t: 'Producto' }, { t: 'Versión', der: true }, { t: 'USD por tonelada', der: true }, { t: 'Producido en el mes', der: true }, { t: 'Aprobado' }], vacio: xs ? `Ningún costo aprobado para ${corte}.` : 'No se pudo leer o su cargo no ve costos.', enlace: { t: 'Abrir costos por mes', href: '/precios/costo-cierre' },
        filas: (xs ?? []).map((x) => [{ t: x.mes.slice(5, 7) + '/' + x.mes.slice(0, 4) }, { t: x.producto }, { t: String(x.version), v: x.version }, { t: cifra(x.usd_t, 'USD'), v: x.usd_t }, x.toneladas === null ? { t: 'Sin dato', v: null } : { t: cifra(x.toneladas * 1000, 'kg'), v: x.toneladas }, { t: x.aprobado ? fechaBo(x.aprobado) : 'Sin fecha' }]) },
      { id: 'costos-corte', titulo: 'Costo y margen por corte', columnas: [{ t: 'Corte' }, { t: 'Costo y margen', der: true }, { t: 'Qué falta' }], vacio: '', nota: 'El módulo de costos y rentabilidad de Finanzas todavía no publica un costo por lote ni por turno.', filas: [pend('Línea', 'Repartir el costo aprobado del mes entre lo producido y comprobado'), pend('Producto y tonelada', 'Toneladas pesadas o conciliadas'), pend('Lote', 'Materia prima con precio y su consumo por lote'), pend('Turno', 'Consumo medido por turno'), pend('Margen', 'Costo de lo vendido, no de lo producido')] },
    ] },
  ];
}

/** Hasta cuándo sirve el último dato de cada fuente, en horas. Se cambia aquí. */
export const VIGENCIA_H = { turno: 4, cierre: 48, conteo: 24 * 15, plan: 24 } as const;
export function tablaFuentes(d: DatosPanel): Tabla {
  const p = d.planta, ahora = p?.ahora ?? d.leido, filas: CeldaTabla[][] = [], estado = (iso: string | null, h: number, exige = true): CeldaTabla => (!iso ? { t: 'Sin dato', tono: 'atencion' } : exige && Date.parse(ahora) - Date.parse(iso) > h * 3_600_000 ? { t: 'Vencido', tono: 'alerta' } : { t: 'Vigente', tono: 'bien' });
  const add = (t: string, iso: string | null, dato: string, limite: string, e: CeldaTabla) => filas.push([{ t }, { t: dato }, { t: iso ? hace(iso, ahora) : '—' }, { t: limite }, e]);
  if (p) for (const l of d.produccion?.lineas ?? []) { const u = p.ultimos?.get(l.linea_id) ?? null, abierto = p.turnos?.some((t) => t.linea_id === l.linea_id && t.estado === 'abierto') ?? false; add(`Registros de turno, ${l.linea.toLowerCase()}`, u, u ? fechaHoraBo(u) : 'Ninguno en 7 días', `${VIGENCIA_H.turno} h con un turno abierto`, p.ultimos === null ? { t: 'No se pudo leer', tono: 'alerta' } : abierto || !u ? estado(u, VIGENCIA_H.turno) : { t: 'Sin turno abierto' });
    if (!l.estimado) { const c = d.centro?.cierres?.get(l.linea_id) ?? null, iso = c && `${c}T23:59:00-04:00`; add(`Cierre del día, ${l.linea.toLowerCase()}`, iso, c ? fechaBo(c) : 'Sin cierres en el período', '2 días', d.centro?.cierres ? estado(iso, VIGENCIA_H.cierre) : { t: 'No se pudo leer', tono: 'alerta' }); } }
  const silos = d.produccion?.oculto ? null : (d.saldoSilos?.silos?.silos as SiloExistencia[] | null | undefined);
  if (silos?.length) { const ms = silos.map((s) => ultimaMedicion(s)), nunca = ms.filter((x) => !x).length, viejo = ms.filter((x): x is string => !!x).sort()[0] ?? null; add('Conteo físico de silos', viejo, nunca ? `${nunca} de ${silos.length} sin medir` : `El más antiguo, ${fechaBo(viejo)}`, '15 días', nunca ? { t: 'Falta contar', tono: 'atencion' } : estado(viejo, VIGENCIA_H.conteo)); }
  for (const e of d.centro?.equipos.filter((x) => x.conHorometro) ?? []) filas.push([{ t: `Horómetro, ${e.nombre}` }, { t: textoHorometro(e) }, { t: '—' }, { t: '—' }, { t: e.enServicio ? 'Vea Eficiencia' : 'No se usa', tono: 'neutro' }]);
  return { id: 'fuentes', titulo: 'Qué tan reciente es cada fuente', nota: 'Todo se leyó en un mismo momento. Un dato vencido se sigue mostrando con su fecha: nunca se cambia por cero.', columnas: [{ t: 'Fuente' }, { t: 'Último dato' }, { t: 'Antigüedad' }, { t: 'Sirve hasta' }, { t: 'Estado' }], filas, vacio: 'No se pudieron leer las fuentes.' };
}
function confiabilidad(d: DatosPanel): Seccion[] {
  const pr = d.produccion!, xs = conciliaciones(d), eventos = pr.eventos;
  const falta: Tabla = { id: 'faltantes', titulo: 'Registros que faltan', columnas: [{ t: 'Línea' }, { t: 'Qué falta' }, { t: 'Cuánto' }, { t: 'Qué lo resuelve' }], vacio: eventos ? 'No falta ningún registro.' : 'No se pudieron leer los registros.', filas: eventos ? pr.lineas.flatMap((l) => faltantes(l, pr.turnos, eventos, pr.proceso ?? null).map((f) => [{ t: l.linea }, { t: f.que }, { t: f.cuanto }, { t: f.resuelve }])) : [] };
  if (pr.oculto) return [{ titulo: 'Fuentes', tablas: [tablaCierres(cierresDe(d), d.planta?.ahora ?? d.leido, d.centro?.cierresDia != null), tablaFuentes(d)] }, { titulo: 'Conciliación', nota: `${pr.oculto.nota} ${CIEGO}` }];
  return [
    { titulo: 'Tablero y Cumplimiento del plan', nota: xs.length ? 'Las dos pantallas cuentan universos distintos. Cada kilo de diferencia tiene su causa o figura sin explicar.' : 'No se pudieron leer las dos fuentes completas: no se concilia con la mitad de los datos.', tablas: [...(eventos ? [tablaOrigenes(pr.lineas.map((l) => origenes(l, { turnos: pr.turnos, eventos, lotes: d.centro?.lotes ?? null, iniciales: d.centro?.iniciales ?? null })))] : []), ...xs.map(tablaConciliacion), ...(d.centro?.lotes ? [tablaLotesSinTurno(d.centro.lotes, pr.turnos)] : [])] },
    { titulo: 'Fuentes y registros', tablas: [tablaCierres(cierresDe(d), d.planta?.ahora ?? d.leido, d.centro?.cierresDia != null), tablaFuentes(d), falta, ...(eventos ? [tablaRespaldo(pr.lineas, pr.turnos, eventos, d.periodo)] : [])] },
  ];
}
function resumen(d: DatosPanel): Seccion[] {
  const pr = d.produccion!, cs = casosPanel(d, (a) => `/inicio?vista=produccion&acceso=${a}`), ts = tarjetasLinea(d), s = supuestosHoy(d), p = s && proyectar(s.s, s.nominal);
  return [
    { titulo: 'Líneas', indicadores: pr.lineas.map((l) => indicadorProduccion(l, pr.previas?.find((x) => x.linea_id === l.linea_id), d.periodo)), tablas: [
      { id: 'lineas-centro', titulo: 'Estado de cada línea', nota: 'La producción es del período; lo demás es de ahora.', columnas: [{ t: 'Línea' }, { t: 'Turno' }, { t: 'Marcha física' }, { t: 'Jefe' }, { t: 'Horario real' }, { t: 'Última señal' }, { t: 'Contra la meta' }, { t: 'Ritmo' }, { t: 'Paradas' }, { t: 'Proyección de hoy' }, { t: 'Respaldo' }], vacio: 'No se pudo leer el estado de las líneas.', filas: ts.map((x) => [{ t: x.h.nombre }, { t: x.h.turno.t, tono: x.h.turno.tono }, { t: x.h.fisico.t, tono: x.h.fisico.tono }, { t: x.h.jefe.t }, { t: x.horario }, { t: x.senal }, { t: x.meta.t }, { t: x.h.ritmo.t }, { t: x.h.paradas.t }, { t: x.proyeccion.t, tono: x.proyeccion.tono }, { t: x.confianza.t, tono: x.confianza.tono }]) },
      { id: 'casos', titulo: 'Asuntos de producción', columnas: [{ t: 'Asunto' }, { t: 'Dato' }, { t: 'Si no se resuelve' }, { t: 'A quién le toca' }, { t: 'Plazo' }], vacio: 'Ningún asunto abierto en las cifras.', filas: cs.map((x) => [{ t: x.titulo, enlace: x.enlace }, { t: x.dato }, { t: x.consecuencia }, { t: x.responsable }, { t: x.plazo }]) }],
      nota: s && p ? `Proyección teórica de harina: ${cifra(p.cierre, 'kg')} al cerrar el día a ${cifra(s.s.ritmo, 'kg')} por hora, ${textoRitmo(s.s.ritmo, s.nominal)}. ${lectura(p, s.s)}` : undefined },
  ];
}

export function seccionesCentro(a: AccesoCentro, d: DatosPanel): Seccion[] {
  if (!d.produccion || d.produccion.error) return sinLeer('Producción');
  switch (a) {
    case 'plan': return plan(d); case 'harina': return linea(d, 'harina'); case 'leche': return linea(d, 'leche'); case 'materiales': return materiales(d); case 'eficiencia': return eficiencia(d);
    case 'personal': return personal(d); case 'costos': return costos(d); case 'confiabilidad': return confiabilidad(d); default: return resumen(d);
  }
}
/** Para el Excel y el PDF: los nueve accesos, uno detrás de otro. */
export const seccionesTodas = (d: DatosPanel): Seccion[] => (!d.produccion || d.produccion.error ? sinLeer('Producción') : ACCESOS.flatMap((a) => seccionesCentro(a.id, d).map((s) => ({ ...s, titulo: s.titulo.toLowerCase().includes(a.texto.toLowerCase()) ? s.titulo : `${a.texto}: ${s.titulo.charAt(0).toLowerCase()}${s.titulo.slice(1)}` }))));
export { NO_PRUEBA };
