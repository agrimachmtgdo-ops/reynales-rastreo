/**
 * Cierre del día (soya para leche): qué se sabe de cada concepto y qué balance sale de eso. Un campo vacío es un dato
 * pendiente, no un cero. Las reglas se repiten en la base (cierre_dia_captura_revisar), que es la que decide.
 */
import { claseSalida, type ClaseSalida } from './balanceMasa.ts';

export type EstadoCaptura = 'pendiente' | 'cero' | 'cantidad' | 'sin_respaldo';
export const TEXTO_ESTADO: Record<EstadoCaptura, string> = { pendiente: 'Pendiente', cero: 'Cero confirmado', cantidad: 'Registrado', sin_respaldo: 'Sin respaldo' };

/** Concepto del catálogo que lleva el cierre de la línea. */
export interface ConceptoCierre { id: string; nombre: string; clase: ClaseSalida; silo: string | null; etapa_id: string | null }
/** Una fila guardada en la base (avance o cierre). */
export interface FilaCaptura { motivo_id: string; motivo?: string; estado: EstadoCaptura; kg: number | null; etapa_id: string | null; nota?: string | null; silo?: string | null; etapa?: string | null }
/** Lo que hay escrito en pantalla para un concepto. */
export interface Escrito { texto: string; sinRespaldo: boolean; nota: string; etapa_id: string }

/**
 * Kg escritos a mano, sin adivinar: «28.150» y «28 150» son miles, «3.281,1» y «12.5» llevan un decimal.
 * null = vacío; NaN = negativo, ambiguo («1,000») o con más de un decimal.
 */
export function pesoCierre(texto: string): number | null {
  const v = texto.trim().replace(/\s*kg$/i, '');
  if (!v) return null;
  if (/^\d+\.\d$/.test(v)) return Number(v);
  if (!/^(?:\d+|\d{1,3}(?:\.\d{3})+|\d{1,3}(?:[ \u00a0]\d{3})+)(?:,\d)?$/.test(v)) return NaN;
  return Number(v.replace(/[.\s\u00a0]/g, '').replace(',', '.'));
}

/** Estado de un concepto según lo escrito. Un número que no se entiende sigue pendiente. */
export function estadoEscrito(e: Escrito): { estado: EstadoCaptura; kg: number | null; error: string | null } {
  if (e.sinRespaldo) return { estado: 'sin_respaldo', kg: null, error: e.nota.trim().length < 5 ? 'Escriba qué falta para respaldarlo.' : null };
  const kg = pesoCierre(e.texto);
  if (kg === null) return { estado: 'pendiente', kg: null, error: null };
  if (Number.isNaN(kg)) return { estado: 'pendiente', kg: null, error: e.texto.trim().startsWith('-') ? 'No puede ser negativo.' : 'Escriba kg con un decimal como máximo, por ejemplo 120,5.' };
  if (kg > 200_000) return { estado: 'pendiente', kg: null, error: 'Revise los kg: es más de 200.000.' };
  return kg === 0 ? { estado: 'cero', kg: 0, error: null } : { estado: 'cantidad', kg, error: null };
}

/** Lo escrito en el formulario (merma_, sin_, nota_ y etapa_ de cada concepto), contra el catálogo vigente. */
export function leerEscrito(f: { get(k: string): unknown }, id: string): Escrito {
  const t = (k: string) => { const v = f.get(k); return typeof v === 'string' ? v : ''; };
  return { texto: t(`merma_${id}`), sinRespaldo: t(`sin_${id}`) === 'on', nota: t(`nota_${id}`), etapa_id: t(`etapa_${id}`) };
}
export const aFila = (id: string, e: Escrito): FilaCaptura => {
  const { estado, kg } = estadoEscrito(e);
  return { motivo_id: id, estado, kg, etapa_id: e.etapa_id || null, nota: estado === 'sin_respaldo' ? e.nota.trim().slice(0, 200) : null };
};

export interface ProblemaCaptura { campo: string; mensaje: string; errorCampo: string }
/** Primer problema que impide seguir. Para el avance (completa = false) solo cuentan los datos mal escritos. */
export function problemaCaptura(conceptos: Pick<ConceptoCierre, 'id' | 'nombre'>[], escrito: (id: string) => Escrito, completa: boolean): ProblemaCaptura | null {
  const lista = conceptos.map((c) => { const e = escrito(c.id); return { c, e, ...estadoEscrito(e) }; });
  const mal = lista.find((x) => x.error);
  if (mal) return { campo: mal.e.sinRespaldo ? `nota_${mal.c.id}` : `merma_${mal.c.id}`, mensaje: `Revise «${mal.c.nombre}».`, errorCampo: mal.error! };
  if (!completa) return null;
  const faltan = lista.filter((x) => x.estado === 'pendiente');
  if (faltan.length) {
    return { campo: `merma_${faltan[0]!.c.id}`, errorCampo: 'Escriba los kg, o 0 si comprobó que no hubo.',
      mensaje: `${faltan.length === 1 ? 'Falta 1 cantidad' : `Faltan ${faltan.length} cantidades`} por confirmar: ${faltan.map((x) => x.c.nombre).join(', ')}.` };
  }
  const sin = lista.filter((x) => x.estado === 'sin_respaldo');
  if (sin.length) {
    return { campo: `nota_${sin[0]!.c.id}`, errorCampo: 'El día no se cierra mientras falte este dato.',
      mensaje: `Sin respaldo: ${sin.map((x) => x.c.nombre).join(', ')}. Guarde el avance y cierre el día cuando la cantidad esté confirmada.` };
  }
  return null;
}

const r1 = (n: number) => Math.round(n * 10) / 10;
const pct = (p: number, t: number) => (t > 0 ? Math.round((p * 1000) / t) / 10 : null);
export interface GrupoBalance { kg: number; faltan: number; total: number }
export interface BalanceCaptura {
  grupos: Record<ClaseSalida, GrupoBalance>;
  confirmados: number; total: number; faltan: number; sinRespaldo: number; completo: boolean;
  /** Envasado + todo lo confirmado que sale de la línea, sin el reproceso. Parcial mientras falte algo. */
  calculado: number;
  medido: number | null;
  /** Medido − calculado, con signo. Nunca se convierte en merma. */
  diferencia: number | null;
  /** Sobre el consumo medido si existe; si no, sobre el calculado. Nulos hasta que todo esté confirmado. */
  comercial: number | null; aprovechamiento: number | null; descarte: number | null; merma: number | null; porClasificar: number | null;
}

/** Balance del día con lo confirmado hasta ahora. Misma cuenta que registrar_cierre_dia y balance_masa. */
export function balanceCaptura(conceptos: ConceptoCierre[], filas: Map<string, { estado: EstadoCaptura; kg: number | null }>, envasadoKg: number, medidoKg: number | null, exigeMedido = false): BalanceCaptura {
  const vacio = (): GrupoBalance => ({ kg: 0, faltan: 0, total: 0 });
  const grupos: Record<ClaseSalida, GrupoBalance> = { subproducto_extrusion: vacio(), descarte_comercializable: vacio(), merma_real: vacio(), por_clasificar: vacio(), reproceso: vacio() };
  let faltan = 0, sinRespaldo = 0;
  for (const c of conceptos) {
    const x = filas.get(c.id) ?? { estado: 'pendiente' as const, kg: null };
    const g = grupos[c.clase];
    g.total++;
    if (x.estado === 'cantidad' || x.estado === 'cero') g.kg = r1(g.kg + r1(x.kg ?? 0));
    else { g.faltan++; if (x.estado === 'sin_respaldo') sinRespaldo++; else faltan++; }
  }
  const { subproducto_extrusion: sub, descarte_comercializable: des, merma_real: mer, por_clasificar: cla } = grupos;
  const calculado = r1(envasadoKg + sub.kg + des.kg + mer.kg + cla.kg);
  const completo = conceptos.length > 0 && faltan + sinRespaldo === 0 && (!exigeMedido || medidoKg != null);
  const base = medidoKg ?? calculado;
  const p = (n: number) => (completo ? pct(n, base) : null);
  return {
    grupos, total: conceptos.length, confirmados: conceptos.length - faltan - sinRespaldo, faltan, sinRespaldo, completo, calculado,
    medido: medidoKg, diferencia: medidoKg == null ? null : r1(medidoKg - calculado),
    comercial: p(envasadoKg), aprovechamiento: p(envasadoKg + sub.kg), descarte: p(des.kg), merma: p(mer.kg), porClasificar: p(cla.kg),
  };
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
export interface MovimientoCierre { tipo: string; lote: string; silo: string | null; motivo: string | null; kg: number; queda: number }
export interface ResumenCierre {
  estado: string; huella: string; salida_kg: number; consumo_kg: number; merma_no_explicada_kg: number | null; reparto_por: 'borrador' | 'envasado' | null;
  misma_persona_pesaje: boolean; aviso_silo: string | null; captura: FilaCaptura[]; movimientos: MovimientoCierre[];
}
export const conceptosCierre = (motivos: { id: string; nombre: string; destino: string | null; clasificacion: string | null; etapa_id: string | null; silo: { codigo: string } | null }[]): ConceptoCierre[] =>
  motivos.map((m) => ({ id: m.id, nombre: m.nombre, clase: claseSalida(m), silo: m.silo?.codigo ?? null, etapa_id: m.etapa_id }));
