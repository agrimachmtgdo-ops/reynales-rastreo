/**
 * Revisión y aprobación del turno (encargo B, observaciones 28 a 43): cuentas puras que usan la lista de turnos y la
 * pantalla «Revisar turno». Una sola duración (de la apertura —o «la línea corrió desde»— al cierre), la salida que
 * cuenta en cada línea (al silo en harina, envasado en soya), el balance «entró = salida + merma + diferencia» con
 * semáforo, paradas recortadas al turno y los datos imposibles (horómetro mayor que el turno, OEE sobre 100 %).
 * La base aplica las mismas reglas en alertas_turno / aprobar_turno (migración 20280217000100).
 */

const ZONA = 'America/La_Paz';
const hora = (ms: number) => new Date(ms).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: ZONA });
const r1 = (n: number) => Math.round(n * 10) / 10;

export interface TurnoConHoras {
  abierto_en: string; cerrado_en?: string | null; marcha_desde?: string | null;
  /** false: turno anterior a la duración única (cuenta con el horario de la plantilla, como en la base). */
  duracion_unica?: boolean | null; registro_tardio?: boolean | null;
}

/** Duración que calcula la base (duracion_turno): manda sobre el cálculo local cuando se tiene. */
export interface DuracionBase { desde: string; hasta: string; en_curso?: boolean }

/** El turno cuenta desde la apertura real (no es anterior a la duración única ni registrado tarde). */
export function usaDuracionUnica(t: TurnoConHoras): boolean {
  return t.duracion_unica !== false && !t.registro_tardio;
}

export interface PeriodoTurno {
  /** Inicio: «la línea corrió desde» si se anotó; si no, la apertura. */
  inicioMs: number;
  /** Fin: el cierre; si sigue abierto, ahora. */
  finMs: number;
  minutos: number;
  horas: number;
  enCurso: boolean;
}

/** La única duración del turno en toda la pantalla (la misma que periodo_turno_real en la base). */
export function periodoTurno(t: TurnoConHoras, ahora = Date.now(), base?: DuracionBase | null): PeriodoTurno {
  if (base?.desde && base?.hasta) {
    const ini = Date.parse(base.desde), fin = Math.max(ini, Date.parse(base.hasta));
    const min = r1((fin - ini) / 60_000);
    return { inicioMs: ini, finMs: fin, minutos: min, horas: Math.round((min / 60) * 100) / 100, enCurso: base.en_curso ?? !t.cerrado_en };
  }
  const inicioMs = Date.parse(t.marcha_desde ?? t.abierto_en);
  const enCurso = !t.cerrado_en;
  const finMs = Math.max(inicioMs, enCurso ? ahora : Date.parse(t.cerrado_en!));
  const minutos = r1((finMs - inicioMs) / 60_000);
  return { inicioMs, finMs, minutos, horas: Math.round((minutos / 60) * 100) / 100, enCurso };
}

/** «21:42 a 22:03» (o «21:42 a ahora» si sigue abierto). */
export function horarioReal(t: TurnoConHoras, base?: DuracionBase | null): string {
  const p = periodoTurno(t, Date.now(), base);
  return `${hora(p.inicioMs)} a ${p.enCurso ? 'ahora' : hora(p.finMs)}`;
}

/** «21 min», «5 h 20 min». */
export function duracionCorta(minutos: number): string {
  const m = Math.round(minutos);
  return m >= 60 ? `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}` : `${m} min`;
}

/** «21:42 a 22:03 (21 min)». */
export function horarioConDuracion(t: TurnoConHoras): string {
  return `${horarioReal(t)} (${duracionCorta(periodoTurno(t).minutos)})`;
}

export interface ParadaHoras { parada_inicio?: string | null; parada_fin?: string | null; minutos?: number | null }

/** Minutos de una parada dentro del turno: lo anterior a la apertura o posterior al cierre no cuenta (obs. 33 y 37). */
export function minutosParadaEnTurno(p: ParadaHoras, periodo: Pick<PeriodoTurno, 'inicioMs' | 'finMs'>): number {
  if (!p.parada_inicio) return Math.max(0, Number(p.minutos ?? 0));
  const ini = Date.parse(p.parada_inicio);
  const fin = p.parada_fin ? Date.parse(p.parada_fin) : p.minutos != null ? ini + Number(p.minutos) * 60_000 : periodo.finMs;
  const dentro = Math.min(fin, periodo.finMs) - Math.max(ini, periodo.inicioMs);
  return Math.max(0, Math.round(dentro / 60_000));
}

/** Paradas del turno recortadas: minutos que cuentan, minutos registrados y si alguna quedó recortada. */
export function paradasEnTurno(eventos: (ParadaHoras & { tipo: string; anulado_en?: string | null })[], periodo: Pick<PeriodoTurno, 'inicioMs' | 'finMs'>) {
  const paradas = eventos.filter((e) => e.tipo === 'parada' && !e.anulado_en);
  let minutos = 0, registrados = 0;
  for (const p of paradas) {
    minutos += minutosParadaEnTurno(p, periodo);
    registrados += Math.max(0, Number(p.minutos ?? 0));
  }
  return { minutos, registrados, cantidad: paradas.length, recortadas: minutos < registrados };
}

export interface Producido { kg: number; alSilo: boolean; texto: string }

/** Lo que produjo el turno: en harina (línea estimada) lo que entró al silo; en soya, lo envasado (obs. 28 y 39). */
export function producidoTurno(r: { llenadoKg: number; envasadoKg: number }, estimado: boolean): Producido {
  return estimado ? { kg: r.llenadoKg, alSilo: true, texto: 'al silo' } : { kg: r.envasadoKg, alSilo: false, texto: 'envasado' };
}

/** Rendimiento sobre lo producido (un decimal) o null sin materia prima. */
export function rendimientoPct(producidoKg: number, entraKg: number): number | null {
  return entraKg > 0 ? r1((producidoKg / entraKg) * 100) : null;
}

/** Rendimiento por línea en la lista (obs. 30): cada línea sobre lo que ella produce, sin mezclar harina y soya. */
export function rendimientoPorLinea(filas: { lineaId: string; nombre: string; estimado: boolean; entraKg: number; producidoKg: number }[]) {
  const m = new Map<string, { lineaId: string; nombre: string; estimado: boolean; entraKg: number; producidoKg: number }>();
  for (const f of filas) {
    if (f.entraKg <= 0) continue;
    const a = m.get(f.lineaId) ?? { lineaId: f.lineaId, nombre: f.nombre, estimado: f.estimado, entraKg: 0, producidoKg: 0 };
    a.entraKg += f.entraKg; a.producidoKg += f.producidoKg; m.set(f.lineaId, a);
  }
  return [...m.values()].map((x) => ({ ...x, pct: rendimientoPct(x.producidoKg, x.entraKg) }));
}

export type Semaforo = 'verde' | 'ambar' | 'rojo' | 'gris';

/**
 * Balance del turno (obs. 32): entró = salida + merma + diferencia. Verde hasta la tolerancia de la línea, ámbar hasta
 * la tolerancia más el margen (2 puntos, como el interruptor «Balance del turno en rojo»), rojo por encima.
 */
export function balanceSimple({ entraKg, salidaKg, mermaKg, toleranciaPct, margenPct = 2 }: { entraKg: number; salidaKg: number; mermaKg: number; toleranciaPct: number; margenPct?: number }) {
  const diferenciaKg = Math.round((entraKg - salidaKg - mermaKg) * 10) / 10;
  const diferenciaPct = entraKg > 0 ? r1((diferenciaKg / entraKg) * 100) : null;
  const a = diferenciaPct == null ? null : Math.abs(diferenciaPct);
  const semaforo: Semaforo = a == null ? 'gris' : a <= toleranciaPct ? 'verde' : a <= toleranciaPct + margenPct ? 'ambar' : 'rojo';
  return { entraKg, salidaKg, mermaKg, diferenciaKg, diferenciaPct, semaforo, toleranciaPct, rojoDesdePct: toleranciaPct + margenPct };
}

export interface LecturaHorometro { nombre: string; apertura: number | null; cierre: number | null }

/** Equipos con más horas de horómetro que el turno (más la tolerancia en minutos): dato imposible (obs. 27, 31). */
export function horometroImposible(lecturas: LecturaHorometro[], minutosTurno: number, toleranciaMin = 30) {
  return lecturas
    .filter((l) => l.apertura != null && l.cierre != null)
    .map((l) => ({ nombre: l.nombre, horas: Math.round((Number(l.cierre) - Number(l.apertura)) * 100) / 100 }))
    .filter((l) => l.horas * 60 > minutosTurno + toleranciaMin);
}

/** Un OEE con algún factor sobre 100 % es imposible: no se muestra (obs. 37). */
export function oeeImposible(o: { disponibilidad_pct?: number | null; desempeno_pct?: number | null; calidad_pct?: number | null; imposible?: boolean } | null | undefined): boolean {
  if (!o) return false;
  if (o.imposible) return true;
  return [o.disponibilidad_pct, o.desempeno_pct, o.calidad_pct].some((v) => v != null && Number(v) > 100.05);
}

export interface AlertaTurno { clave: string; texto: string; nivel?: 'rojo' | 'aviso'; bloquea?: boolean }

/** Separa las alertas rojas (que bloquean o piden motivo) de los avisos. */
export function separarAlertas(alertas: AlertaTurno[] | null | undefined) {
  const lista = alertas ?? [];
  const rojas = lista.filter((a) => a.nivel === 'rojo');
  return { rojas, avisos: lista.filter((a) => a.nivel !== 'rojo'), bloquean: rojas.filter((a) => a.bloquea) };
}

/**
 * Qué puede hacer quien revisa (obs. 34 y 43): con alertas rojas que bloquean nadie aprueba, tampoco el administrador;
 * quien registró el turno lo aprueba con motivo solo si es administrador y, con «aprobación propia sin alertas rojas»
 * encendido, solo sin alertas rojas.
 */
export function decisionAprobar(x: {
  cerrado: boolean; correccion: boolean; porDia: boolean; apruebaTurnos: boolean; esAdmin: boolean; propio: boolean;
  rojas: AlertaTurno[]; propiaSinRojas?: boolean; otrosMotivos?: boolean;
  /** J2c: lo registró el supervisor en reemplazo del jefe; lo aprueba gerencia (o el administrador). */
  porSupervisor?: boolean; esGerencia?: boolean;
  /** Auditoría de turnos · Fase A: lo que falta anotar (horas, aditivos). Con algo pendiente nadie aprueba. */
  faltanDatos?: string | null;
}): { muestra: boolean; puede: boolean; pideMotivo: boolean; razon: string | null } {
  const muestra = x.cerrado && !x.correccion && !x.porDia && (x.apruebaTurnos || (!!x.porSupervisor && !!x.esGerencia));
  if (muestra && x.porSupervisor && !x.esAdmin && !x.esGerencia) {
    return { muestra, puede: false, pideMotivo: false, razon: 'Este turno lo registró el supervisor en reemplazo del jefe: lo aprueba gerencia.' };
  }
  if (!muestra) return { muestra, puede: false, pideMotivo: false, razon: null };
  if (x.faltanDatos) {
    return { muestra, puede: false, pideMotivo: false, razon: `Faltan datos para aprobar: ${x.faltanDatos}. Devuélvalo al jefe para que los anote.` };
  }
  const bloquean = x.rojas.filter((a) => a.bloquea);
  if (bloquean.length) {
    return { muestra, puede: false, pideMotivo: false,
      razon: `${bloquean.length === 1 ? '1 punto en rojo' : `${bloquean.length} puntos en rojo`}: corrija el turno o devuélvalo al jefe. Nadie lo aprueba así, tampoco el administrador.` };
  }
  if (x.propio && !x.esAdmin) return { muestra, puede: false, pideMotivo: false, razon: 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' };
  if (x.propio && x.propiaSinRojas && x.rojas.length) {
    return { muestra, puede: false, pideMotivo: false, razon: 'Usted registró este turno y tiene alertas rojas: corríjalo o pida que lo apruebe otra persona.' };
  }
  return { muestra, puede: true, pideMotivo: x.propio || x.rojas.length > 0 || !!x.otrosMotivos, razon: null };
}

/** Respuesta de faltantes_cierre_turno: horas de extrusoras y aditivos pesados que faltan anotar. */
export interface Faltantes { aplica?: boolean; horas?: { nombre: string }[]; aditivos?: { producto?: string; codigo?: string }[] }

/** Auditoría de turnos · Fase A: «horas de Extrusora - 1 y peso de Aditivo (GL-01)», o null si no falta nada. */
export function textoFaltantes(f: Faltantes | null | undefined): string | null {
  if (!f?.aplica) return null;
  const partes: string[] = [];
  const horas = (f.horas ?? []).map((h) => h.nombre);
  const adit = (f.aditivos ?? []).map((a) => (a.codigo ? `${a.producto ?? a.codigo} (${a.codigo})` : a.producto ?? ''));
  if (horas.length) partes.push(`horas de ${horas.join(', ')}`);
  if (adit.length) partes.push(`peso de ${adit.join(', ')}`);
  return partes.length ? partes.join(' y ') : null;
}

/**
 * Auditoría de turnos · Fase B: controles del cierre que faltan (controles_pendientes_turno: equipo y horas, paradas
 * del sensor sin motivo, borrador de mermas). Sin ellos no se termina la corrección ni se aprueba.
 */
export function textoControles(c: unknown): string | null {
  const lista = Array.isArray(c) ? c.filter((x): x is string => typeof x === 'string' && x.length > 0) : [];
  return lista.length ? lista.map((x) => x.charAt(0).toLowerCase() + x.slice(1)).join('; ') : null;
}

/** Une lo que falta anotar (horas y aditivos) con los controles pendientes en una sola frase. */
export const unirFaltantes = (...partes: (string | null | undefined)[]) => partes.filter(Boolean).join('; ') || null;

/** Horas de marcha que midió el sensor (ESP32) en el horario del turno (marcha_sensor_turno). */
export interface SensorTurno { equipo_id: string; marcha_h: number; con_senal_h: number; turno_h: number }

export const horasTexto = (h: number) => `${Number(h).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 })} h`;

/** Diferencia aceptada entre horas anotadas y sensor (15 min, el margen de horas que fijó Ronald). */
export const MARGEN_SENSOR_H = 0.25;

/**
 * Auditoría de turnos · Fase A: compara las horas anotadas con las del sensor. Avisa si difieren más de 15 min o si el
 * sensor no tuvo señal parte del turno (entonces su cifra es un piso, no el total).
 */
export function compararSensor(anotadas: number | null, s: SensorTurno | null): { aviso: boolean; texto: string | null } {
  if (!s) return { aviso: false, texto: null };
  const sinSenal = Number(s.turno_h) - Number(s.con_senal_h);
  const corte = sinSenal > MARGEN_SENSOR_H ? `sin señal ${horasTexto(sinSenal)}` : null;
  if (anotadas == null) return { aviso: !!corte, texto: corte };
  const dif = Number(anotadas) - Number(s.marcha_h);
  if (Math.abs(dif) <= MARGEN_SENSOR_H) return { aviso: !!corte, texto: corte ?? 'coincide' };
  const t = `${dif > 0 ? 'anotó' : 'sensor'} ${horasTexto(Math.abs(dif))} más`;
  return { aviso: true, texto: corte ? `${t} · ${corte}` : t };
}
