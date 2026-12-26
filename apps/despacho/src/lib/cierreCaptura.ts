/**
 * Cierre del día (soya para leche): pesajes individuales de cada concepto, qué falta por declarar y el balance que sale de
 * eso. Un concepto sin pesajes es un dato pendiente, no un cero. Las reglas se repiten en la base, que es la que decide.
 */
import { CLASES_SALIDA, claseSalida, type ClaseSalida } from './balanceMasa.ts';
import { avisoRendimiento } from './cierreDia.ts';

export type EstadoCaptura = 'pendiente' | 'cero' | 'cantidad' | 'sin_respaldo';
export const TEXTO_ESTADO: Record<EstadoCaptura, string> = { pendiente: 'Pendiente de registrar', cero: 'Cero confirmado', cantidad: 'Peso registrado', sin_respaldo: 'Dato histórico sin respaldo' };

/** Concepto del catálogo que lleva el cierre de la línea. */
export interface ConceptoCierre { id: string; nombre: string; clase: ClaseSalida; silo: string | null; etapa_id: string | null }
export interface Pesaje {
  id: string; motivo_id: string; motivo?: string; bruto: number | null; tara: number | null; neto: number; recipiente: string | null;
  pesado_en: string; pesado_por: string; responsable: string; registrado_por?: string | null; version: number; lote?: string | null;
}
/** Lo declarado sin pesar. Estado nulo = solo guarda el punto de proceso. */
export interface Declaracion { motivo_id: string; estado: 'cero' | 'sin_respaldo' | null; nota: string | null; etapa_id: string | null; lote_aparte?: boolean; por?: string | null }
export interface CambioPesaje { motivo_id: string; accion: string; en: string; por: string | null; antes: ValorCambio | null; despues: ValorCambio | null }
interface ValorCambio { neto?: number; recipiente?: string; estado?: string; nota?: string; lote_aparte?: boolean }
/** cierre_dia_pesajes: todo lo guardado del día. */
export interface PesajesDia { pesajes: Pesaje[]; conceptos: Declaracion[]; historial: CambioPesaje[]; en_proceso?: EnProceso | null }
/** Kg dentro de la línea al abrir el primer turno y al cerrar el último, como los anotaron los turnos. Nulo = sin anotar. */
export interface EnProceso { inicial: number | null; final: number | null }
export interface FilaCierre extends ConceptoCierre { pesajes: Pesaje[]; estado: EstadoCaptura; kg: number | null; nota: string | null; etapa: string | null; aparte: boolean; historial: CambioPesaje[] }

const r1 = (n: number) => Math.round(n * 10) / 10;
export const kgTexto = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;

const orden = (c: ClaseSalida) => CLASES_SALIDA.findIndex((x) => x.id === c);
/** Une el catálogo con lo guardado, en el orden de la tabla. Un pesaje cuyo concepto salió del catálogo sigue a la vista, para eliminarlo. */
export function filasCierre(conceptos: ConceptoCierre[], d: PesajesDia): FilaCierre[] {
  const fuera = [...new Map(d.pesajes.filter((p) => !conceptos.some((c) => c.id === p.motivo_id)).map((p) => [p.motivo_id, p.motivo])).entries()]
    .map(([id, nombre]): ConceptoCierre => ({ id, nombre: `${nombre ?? 'Concepto'} (fuera del catálogo)`, clase: 'por_clasificar', silo: null, etapa_id: null }));
  return [...conceptos, ...fuera].sort((a, b) => orden(a.clase) - orden(b.clase)).map((c) => {
    const pesajes = d.pesajes.filter((p) => p.motivo_id === c.id).map((p) => ({ ...p, neto: Number(p.neto), bruto: p.bruto == null ? null : Number(p.bruto), tara: p.tara == null ? null : Number(p.tara) }));
    const x = d.conceptos.find((y) => y.motivo_id === c.id);
    const estado: EstadoCaptura = x?.estado === 'sin_respaldo' ? 'sin_respaldo' : pesajes.length ? 'cantidad' : x?.estado === 'cero' ? 'cero' : 'pendiente';
    return { ...c, pesajes, estado, nota: x?.nota ?? null, etapa: x?.etapa_id ?? c.etapa_id, aparte: !!x?.lote_aparte, historial: d.historial.filter((h) => h.motivo_id === c.id),
      kg: pesajes.length ? r1(pesajes.reduce((s, p) => s + p.neto, 0)) : estado === 'cero' ? 0 : null };
  });
}

/**
 * Kg escritos a mano, sin adivinar: «35.200» y «35 200» son miles, «3.281,1» y «12.5» llevan un decimal.
 * null = vacío; NaN = negativo, ambiguo («1,000») o con más de un decimal.
 */
export function pesoCierre(texto: string): number | null {
  const v = texto.trim().replace(/\s*kg$/i, '');
  if (!v) return null;
  if (/^\d+\.\d$/.test(v)) return Number(v);
  if (!/^(?:\d+|\d{1,3}(?:\.\d{3})+|\d{1,3}(?:[ \u00a0]\d{3})+)(?:,\d)?$/.test(v)) return NaN;
  return Number(v.replace(/[.\s\u00a0]/g, '').replace(',', '.'));
}

export interface EscritoPesaje { bruto: string; tara: string; neto: string }
export interface ProblemaPesaje { campo: keyof EscritoPesaje; mensaje: string }
const MAL = (v: string) => (/^\s*[-−]/.test(v) ? 'No puede ser negativo.' : 'Escriba kg con un decimal como máximo, por ejemplo 812,5.');
/** Neto de un pesaje: bruto menos tara, o el neto escrito si no se anotó el bruto. `incompleto` = todavía no hay qué decir. */
export function netoPesaje(e: EscritoPesaje): { bruto: number | null; tara: number | null; neto: number | null; problema: ProblemaPesaje | null; incompleto: boolean } {
  const bruto = pesoCierre(e.bruto), tara = pesoCierre(e.tara), directo = pesoCierre(e.neto);
  const sale = (problema: ProblemaPesaje | null, neto: number | null = null, incompleto = false) => ({ bruto: Number.isNaN(bruto) ? null : bruto, tara: Number.isNaN(tara) ? null : tara, neto, problema, incompleto });
  if (Number.isNaN(bruto)) return sale({ campo: 'bruto', mensaje: MAL(e.bruto) });
  if (Number.isNaN(tara)) return sale({ campo: 'tara', mensaje: MAL(e.tara) });
  if (bruto == null) {
    if (tara != null) return sale({ campo: 'bruto', mensaje: 'Escriba el peso bruto o deje la tara vacía.' }, null, true);
    if (Number.isNaN(directo)) return sale({ campo: 'neto', mensaje: MAL(e.neto) });
    if (directo == null) return sale({ campo: 'neto', mensaje: 'Escriba el bruto y la tara, o el peso neto.' }, null, true);
    if (directo === 0) return sale({ campo: 'neto', mensaje: 'Si no hubo cantidad, confírmelo con «En cero».' });
    return directo > 200_000 ? sale({ campo: 'neto', mensaje: 'Revise los kg: es más de 200.000.' }) : sale(null, directo);
  }
  if (tara == null) return sale({ campo: 'tara', mensaje: 'Escriba la tara (0 si no hay recipiente).' }, null, true);
  if (tara >= bruto) return sale({ campo: 'tara', mensaje: 'La tara no puede ser igual o mayor que el bruto.' });
  return bruto - tara > 200_000 ? sale({ campo: 'bruto', mensaje: 'Revise los kg: es más de 200.000.' }) : sale(null, r1(bruto - tara));
}

/** Lo que impide cerrar el día, con el concepto donde empezar. */
export function faltaCierre(filas: FilaCierre[]): { id: string; mensaje: string } | null {
  const nombres = (l: FilaCierre[]) => l.map((x) => x.nombre).join(', ');
  const faltan = filas.filter((x) => x.estado === 'pendiente');
  if (faltan.length) return { id: faltan[0]!.id, mensaje: `Falta registrar: ${nombres(faltan)}. Agregue los pesajes, o confirme el cero si comprobó que no hubo.` };
  const sin = filas.filter((x) => x.estado === 'sin_respaldo');
  if (sin.length) return { id: sin[0]!.id, mensaje: `Sin respaldo: ${nombres(sin)}. El día no se cierra hasta confirmar esas cantidades.` };
  return null;
}

const pct = (p: number, t: number) => (t > 0 ? Math.round((p * 1000) / t) / 10 : null);
export interface GrupoBalance { kg: number; faltan: number; total: number }
/** provisional = faltan datos; estimado = todo confirmado, pero el consumo es calculado; medido = con soya medida. */
export type Certeza = 'provisional' | 'estimado' | 'medido';
export interface Indicador { id: string; nombre: string; kg: number | null; pct: number | null }
export interface BalanceCaptura {
  grupos: Record<ClaseSalida, GrupoBalance>;
  confirmados: number; total: number; faltan: number; sinRespaldo: number; completo: boolean; certeza: Certeza;
  /** Envasado + todo lo pesado que sale de la línea, sin el reproceso. Parcial mientras falte algo. */
  salidas: number;
  /** Lo que quedó en la línea menos lo que había al empezar. Nula si falta alguno de los dos datos. */
  enProceso: EnProceso | null; variacion: number | null;
  /** Soya que salió del silo si no se midió: salidas + variación en proceso. */
  calculado: number;
  medido: number | null;
  /** Medido − calculado, con signo. Nunca se convierte en merma. */
  diferencia: number | null;
  /** Soya procesada: la que se convirtió en algo ese día. Lo que quedó en la línea no baja el rendimiento. */
  base: number;
  indicadores: Indicador[];
}

/**
 * Porcentaje sobre la soya procesada. Va aparte del balance, que es solo datos: la página lo arma en el servidor y se lo
 * pasa a la tabla, y React no deja pasar funciones a un componente de cliente.
 * Con datos pendientes el consumo es parcial: un 100 % ahí solo dice que falta pesar, no que se aprovechó todo.
 * Y completo, el redondeo no convierte en 100 % un día que tuvo merma.
 */
export function porcentajeDe({ base, completo }: Pick<BalanceCaptura, 'base' | 'completo'>, n: number | null): number | null {
  const p = n == null ? null : pct(n, base);
  return p == null || p < 100 ? p : !completo ? null : n! < base ? 99.9 : p;
}

/** Balance del día con lo pesado hasta ahora. Misma cuenta que registrar_cierre_dia y balance_masa. */
export function balanceCaptura(filas: FilaCierre[], envasadoKg: number, medidoKg: number | null, exigeMedido = false, enProceso: EnProceso | null = null): BalanceCaptura {
  const vacio = (): GrupoBalance => ({ kg: 0, faltan: 0, total: 0 });
  const grupos: Record<ClaseSalida, GrupoBalance> = { subproducto_extrusion: vacio(), descarte_comercializable: vacio(), merma_real: vacio(), por_clasificar: vacio(), reproceso: vacio() };
  let faltan = 0, sinRespaldo = 0;
  for (const x of filas) {
    const g = grupos[x.clase];
    g.total++;
    g.kg = r1(g.kg + (x.kg ?? 0));
    if (x.estado === 'pendiente') { g.faltan++; faltan++; } else if (x.estado === 'sin_respaldo') { g.faltan++; sinRespaldo++; }
  }
  const { subproducto_extrusion: sub, descarte_comercializable: des, merma_real: mer, por_clasificar: cla } = grupos;
  const salidas = r1(envasadoKg + sub.kg + des.kg + mer.kg + cla.kg);
  const variacion = enProceso?.inicial != null && enProceso.final != null ? r1(Number(enProceso.final) - Number(enProceso.inicial)) : null;
  const calculado = r1(salidas + (variacion ?? 0));
  const completo = filas.length > 0 && faltan + sinRespaldo === 0 && (!exigeMedido || medidoKg != null);
  const base = medidoKg == null ? salidas : r1(medidoKg - (variacion ?? 0));
  const ind = (id: string, nombre: string, n: number | null): Indicador => ({ id, nombre, kg: n, pct: porcentajeDe({ base, completo }, n) });
  const grupo = (g: GrupoBalance) => (g.total && g.faltan === g.total && g.kg === 0 ? null : g.kg);
  return {
    grupos, total: filas.length, confirmados: filas.length - faltan - sinRespaldo, faltan, sinRespaldo, completo, salidas, enProceso, variacion, calculado, base,
    certeza: !completo ? 'provisional' : medidoKg == null ? 'estimado' : 'medido',
    medido: medidoKg, diferencia: medidoKg == null ? null : r1(medidoKg - calculado),
    indicadores: [
      ind('seleccionada', 'Rendimiento comercial (soya seleccionada)', envasadoKg),
      ...filas.filter((x) => x.clase === 'subproducto_extrusion' || x.clase === 'descarte_comercializable').map((x) => ind(x.id, x.nombre, x.kg)),
      ind('extrusion', 'Recuperación industrial (a extrusión)', grupo(sub)),
      ind('comercial', 'Descartes para la venta', grupo(des)),
      ind('aprovechamiento', 'Aprovechamiento total (los tres anteriores)', r1(envasadoKg + sub.kg + des.kg)),
      ind('merma', 'Merma real', grupo(mer)),
    ],
  };
}

/** Cosas que conviene revisar antes de firmar. No bloquean: lo que no se puede, lo rechaza la base. */
export function alertasCierre(filas: FilaCierre[], b: BalanceCaptura, envasadoKg: number, planPct: number | null): string[] {
  const r: string[] = [];
  const vistos = new Map<string, string>();
  for (const x of filas) for (const p of x.pesajes) {
    if (!p.recipiente) continue;
    const clave = `${p.recipiente.toLowerCase()}|${p.neto}`;
    const antes = vistos.get(clave);
    if (antes) r.push(`${p.recipiente} aparece dos veces con ${kgTexto(p.neto)} (${antes === x.nombre ? x.nombre : `${antes} y ${x.nombre}`}). Revise que no sea el mismo pesaje.`);
    vistos.set(clave, x.nombre);
  }
  if (b.diferencia != null && b.diferencia < 0) r.push(`La soya medida es ${kgTexto(-b.diferencia)} menor que lo que salió. Así no se puede registrar: revise la medición o los pesajes.`);
  const p = b.enProceso;
  if (p && (p.inicial == null) !== (p.final == null)) {
    r.push(`Falta anotar el producto en proceso ${p.inicial == null ? 'al inicio' : 'al final'} de la jornada. Con un solo dato no entra en el consumo; se anota en el turno.`);
  }
  if (b.completo && b.salidas === envasadoKg) r.push('Todo quedó en cero. Confirme que ese día no salió nada más que lo envasado.');
  const aviso = b.completo ? avisoRendimiento(envasadoKg + b.grupos.subproducto_extrusion.kg, b.base, planPct) : null;
  if (aviso) r.push(`Envasado más subproductos para extrusión: ${aviso.pct.toLocaleString('es-BO')} %, por debajo de la referencia de ${aviso.plan.toLocaleString('es-BO')} % (${kgTexto(aviso.faltaKg)} menos).`);
  return r;
}

// ── Turnos que podrían faltar ─────────────────────────────────────────────────────────────────────────────────────
export interface Horario { nombre: string; hora_inicio: string | null; hora_fin: string | null }
export interface TramoSinTurno { nombre: string | null; desde: string; hasta: string }
const min = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));
const hora = (m: number) => `${String(Math.floor((m % 1440) / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
const tramo = (h: Horario): [number, number] | null => {
  if (!h.hora_inicio || !h.hora_fin) return null;
  const a = min(h.hora_inicio), b = min(h.hora_fin);
  return [a, b > a ? b : b + 1440];
};

/**
 * Horas programadas (turnos activos de la línea en Catálogos) que ningún turno registrado cubre. Compara horas y no
 * nombres: un día trabajado en 2 turnos de 12 h no avisa aunque hoy estén activos los 3 de 8 h, y al revés.
 * Solo avisa; no crea turnos ni afirma que se trabajó. Si el tramo coincide con un turno del catálogo, lo nombra.
 */
export function turnosPorVerificar(programa: Horario[], registrados: Horario[], catalogo: Horario[] = programa): TramoSinTurno[] {
  const cubre = registrados.map(tramo).filter((x): x is [number, number] => !!x);
  if (cubre.length < registrados.length) return []; // un turno sin horario: no hay con qué comparar
  // Minutos del día operativo sin cubrir; un turno puede pasar la medianoche.
  const libre = new Set<number>();
  const poner = (t: [number, number], f: (m: number) => void) => { for (let m = t[0]; m < t[1]; m++) f(m % 1440); };
  const prog = programa.map(tramo).filter((x): x is [number, number] => !!x);
  for (const t of prog) poner(t, (m) => libre.add(m));
  for (const t of cubre) poner(t, (m) => libre.delete(m));
  if (!libre.size) return [];
  const inicioDia = Math.min(...prog.map((t) => t[0]));
  const r: TramoSinTurno[] = [];
  let desde: number | null = null;
  for (let i = 0; i <= 1440; i++) {
    const m = inicioDia + i;
    const esta = i < 1440 && libre.has(m % 1440);
    if (esta && desde == null) desde = m;
    if (!esta && desde != null) {
      const [a, b] = [hora(desde), hora(m)];
      const igual = catalogo.find((h) => h.hora_inicio?.slice(0, 5) === a && h.hora_fin?.slice(0, 5) === b);
      r.push({ nombre: igual?.nombre.split(' - ')[0] ?? null, desde: a, hasta: b });
      desde = null;
    }
  }
  return r;
}

// ── Resumen de movimientos (cierre_dia_previsualizar) ─────────────────────────────────────────────────────────────
export interface MovimientoCierre { tipo: string; lote: string; silo: string | null; kg: number; queda: number; detalle: { motivo: string; kg: number }[] | null }
/** Una fila de cierres_dia_planta.captura: lo declarado al registrar. */
export interface FilaCaptura { motivo_id: string; motivo: string; clasificacion: string; estado: EstadoCaptura; kg: number | null; silo: string | null; etapa: string | null; lote_aparte?: boolean; pesajes: Omit<Pesaje, 'motivo_id' | 'version'>[] }
export interface ResumenCierre {
  estado: string; huella: string; salida_kg: number; consumo_kg: number; merma_no_explicada_kg: number | null; reparto_por: 'borrador' | 'envasado' | null;
  en_proceso_inicial_kg?: number | null; en_proceso_final_kg?: number | null;
  misma_persona_pesaje: boolean; aviso_silo: string | null; captura: FilaCaptura[]; movimientos: MovimientoCierre[];
}
export const conceptosCierre = (motivos: { id: string; nombre: string; destino: string | null; clasificacion: string | null; etapa_id: string | null; silo: { codigo: string } | null }[]): ConceptoCierre[] =>
  motivos.map((m) => ({ id: m.id, nombre: m.nombre, clase: claseSalida(m), silo: m.silo?.codigo ?? null, etapa_id: m.etapa_id }));
/** Lo registrado, para mostrarlo con la misma tabla: sale de la foto del cierre, no del catálogo de hoy. */
export const filasRegistradas = (captura: FilaCaptura[], d: PesajesDia): FilaCierre[] => captura.map((c) => ({
  id: c.motivo_id, nombre: c.motivo, clase: claseSalida(c), silo: c.silo, etapa_id: null, etapa: c.etapa, estado: c.estado, kg: c.kg, nota: null, aparte: !!c.lote_aparte, historial: d.historial.filter((h) => h.motivo_id === c.motivo_id),
  pesajes: c.pesajes.map((p) => ({ ...p, motivo_id: c.motivo_id, version: 1, lote: d.pesajes.find((x) => x.id === p.id)?.lote ?? null })),
}));
