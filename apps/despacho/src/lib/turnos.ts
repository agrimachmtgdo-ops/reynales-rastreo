import type { SupabaseClient } from '@supabase/supabase-js';
/** Turnos de planta (Control de producción · Fase 2a): abierto → cerrado → aprobado. */

export type EstadoTurno = 'abierto' | 'cerrado' | 'aprobado';

export interface TurnoPlanta {
  id: string; linea_id: string; fecha: string; turno_id: string; estado: EstadoTurno;
  jefe_apertura_id: string; abierto_en: string; jefe_cierre_id: string | null; cerrado_en: string | null;
  novedades: string | null; aprobado_por: string | null; aprobado_en: string | null;
  reabierto_en: string | null; motivo_reapertura: string | null;
  /** T2a: reabierto para corregir hasta esta hora (sigue cerrado). */
  correccion_hasta?: string | null;
  /** Turno atrasado: se registró después de su hora de fin, con motivo (plazo de 24 h). */
  registro_tardio?: boolean | null;
  /** Plazo de registros en horas (configuración); lo agrega cargarTurno. */
  plazo_h?: number | null;
  /** T2a: jefe del turno siguiente que recibió la línea. */
  recibido_por?: string | null; recibido_en?: string | null;
  jefe_recibio?: { nombre: string } | null;
  /** Turnos · E2: la tolerancia del turno es la de la línea; en la línea estimada (harina) sale el llenado del silo. */
  linea?: { nombre: string; tolerancia_turno_pct?: number | null; registro_produccion?: string | null } | null;
  turno?: { nombre: string; hora_inicio: string; hora_fin: string; linea_id?: string | null } | null;
  /** Turnos por línea: horario con que se abrió el turno (no cambia si después se corrige la plantilla). */
  hora_inicio?: string | null; hora_fin?: string | null;
  /** J2b y J2c: cierre tardío y devolución del supervisor con su observación. */
  cierre_tardio?: boolean | null; devuelto_en?: string | null; observacion_devolucion?: string | null;
  jefe_apertura?: { nombre: string } | null;
  jefe_cierre?: { nombre: string } | null;
  aprobador?: { nombre: string } | null;
}

export const SELECT_TURNO = '*, linea:lineas_planta(nombre, tolerancia_turno_pct, registro_produccion), turno:turnos_plantilla(nombre, hora_inicio, hora_fin, linea_id), '
  + 'jefe_apertura:jefes_turno!turnos_planta_jefe_apertura_id_fkey(nombre), jefe_cierre:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre), '
  + 'aprobador:usuarios!turnos_planta_aprobado_por_fkey(nombre), jefe_recibio:jefes_turno!turnos_planta_recibido_por_fkey(nombre)';

export const ESTADO_TURNO: Record<EstadoTurno, { texto: string; clase: string }> = {
  abierto: { texto: 'Abierto', clase: 'verde' },
  cerrado: { texto: 'Por aprobar', clase: 'oro' },
  aprobado: { texto: 'Aprobado', clase: 'gris' },
};

const ZONA = 'America/La_Paz';
export const horaBolivia = (iso: string | null | undefined) =>
  iso ? new Date(iso).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: ZONA }) : '';
/** «martes 5 de enero» a partir de «2027-01-05». */
export const fechaLarga = (dia: string) =>
  new Date(`${dia}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' });

/** «Harina integral · Mañana». */
export const tituloTurno = (t: TurnoPlanta) => [t.linea?.nombre, t.turno?.nombre].filter(Boolean).join(' · ');

/** Respuesta de abrir_turno, cerrar_turno y envasar_turno cuando el PIN no pasa. «firma_vencida» (T2a): pedir el PIN. */
export interface RespuestaPin {
  estado: 'ok' | 'pin_incorrecto' | 'bloqueado' | 'jefe_inactivo' | 'firma_vencida'; turno_id?: string; restantes?: number; hasta?: string;
  /** Envasar (T2a): firma vigente de 30 minutos y hasta cuándo vale. */
  firma?: string | null; vence?: string | null;
}

/** Mensaje para el jefe de turno según lo que devolvió la base. Null si el PIN pasó. */
export function mensajePin(r: RespuestaPin): string | null {
  switch (r.estado) {
    case 'ok': return null;
    case 'pin_incorrecto':
      return `PIN incorrecto. ${r.restantes === 1 ? 'Le queda 1 intento' : `Le quedan ${r.restantes ?? 0} intentos`} antes de que se bloquee.`;
    case 'bloqueado':
      return `El PIN está bloqueado por intentos fallidos hasta las ${horaBolivia(r.hasta)}. Producción o el administrador pueden desbloquearlo en Catálogos → Planta → Jefes de turno.`;
    case 'firma_vencida':
      return 'La firma del jefe venció (dura 30 minutos): escriba su PIN.';
    case 'jefe_inactivo':
      return 'Ese jefe de turno no está activo. Elija otro o pida a producción que lo active.';
  }
}

/**
 * Lecturas de energía escritas en el formulario (campos lectura_<equipo>), como en Bolivia:
 * «48.210» y «48,210» son 48 210 kWh (separador de miles) y «48210,5» lleva coma decimal.
 */
export function leerLecturas(f: FormData): { lecturas: { equipo_id: string; lectura: number }[]; error?: { campo: string } } {
  const lecturas: { equipo_id: string; lectura: number }[] = [];
  for (const [clave, valor] of f.entries()) {
    if (!clave.startsWith('lectura_') || typeof valor !== 'string') continue;
    const v = valor.trim().replace(/\s*kwh$/i, '');
    // Plan harina: la energía se calcula con la potencia; la lectura del medidor es opcional.
    if (!v) continue;
    // «48.210» y «48,210» (coma seguida de 3 cifras) son miles, igual que los kg; «48210,5» lleva decimal.
    const n = /^\d{1,3}(?:(?:\.\d{3})+|(?:,\d{3})+|(?:\s\d{3})+)$/.test(v) ? Number(v.replace(/[.,\s]/g, ''))
      : /^\d{1,3}(\.\d{3})+,\d+$/.test(v) ? Number(v.replace(/\./g, '').replace(',', '.'))
      : Number(v.replace(',', '.'));
    if (!Number.isFinite(n) || n < 0) return { lecturas, error: { campo: clave } };
    lecturas.push({ equipo_id: clave.slice('lectura_'.length), lectura: n });
  }
  return { lecturas };
}

/** Lectura de horómetro (horas): «4.523,6» y «4523,6» son 4 523,6 h; «4523.6» también. */
export function numeroHorometro(texto: string): number | null {
  const v = texto.trim().replace(/\s*h(oras)?$/i, '');
  if (!v) return null;
  const n = v.includes(',') ? Number(v.replace(/\./g, '').replace(',', '.'))
    : /^\d{1,3}(\.\d{3})+$/.test(v) ? Number(v.replace(/\./g, '')) : Number(v);
  return Number.isFinite(n) && n >= 0 ? Math.round(n * 100) / 100 : NaN;
}

export type LecturaHorometro = { equipo_id: string; horometro: number; horometro_apertura?: number };

/**
 * Plan harina: horómetro de cada extrusora al cerrar (campos horometro_<equipo>) y, solo en su primer turno o si se
 * cambió, la lectura al abrir (horometro_ab_<equipo>). Vacío al cerrar = error en ese campo.
 */
export function leerHorometros(f: FormData): { lecturas: LecturaHorometro[]; error?: { campo: string } } {
  const lecturas: LecturaHorometro[] = [];
  for (const [clave, valor] of f.entries()) {
    if (!clave.startsWith('horometro_') || clave.startsWith('horometro_ab_') || typeof valor !== 'string') continue;
    const id = clave.slice('horometro_'.length);
    const c = numeroHorometro(valor);
    if (c === null || Number.isNaN(c)) return { lecturas, error: { campo: clave } };
    const ab = f.get(`horometro_ab_${id}`);
    const a = typeof ab === 'string' ? numeroHorometro(ab) : null;
    if (Number.isNaN(a)) return { lecturas, error: { campo: `horometro_ab_${id}` } };
    lecturas.push({ equipo_id: id, horometro: c, ...(a !== null ? { horometro_apertura: a } : {}) });
  }
  return { lecturas };
}

/**
 * Producto en proceso por etapa (T1b): campos «proceso_<etapa>» en kg; vacío = no se anotó esa etapa.
 * «1.200» son miles; «12,5» lleva decimal.
 */
export function leerEnProceso(f: FormData): { items: { etapa_id: string; kg: number }[]; anotado: boolean; error?: { campo: string } } {
  const items: { etapa_id: string; kg: number }[] = [];
  for (const [clave, valor] of f.entries()) {
    if (!clave.startsWith('proceso_') || typeof valor !== 'string') continue;
    const v = valor.trim().replace(/\s*kg$/i, '');
    if (!v) continue;
    const n = /^\d{1,3}(?:\.\d{3})+$/.test(v) ? Number(v.replace(/\./g, ''))
      : /^\d{1,3}(\.\d{3})+,\d+$/.test(v) ? Number(v.replace(/\./g, '').replace(',', '.'))
      : Number(v.replace(',', '.'));
    if (!Number.isFinite(n) || n < 0 || n > 100000) return { items, anotado: true, error: { campo: clave } };
    items.push({ etapa_id: clave.slice('proceso_'.length), kg: n });
  }
  return { items, anotado: items.length > 0 };
}

export const kwh = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kWh`);

// ---------------------------------------------------------------------------
// Eventos del turno (Fase 2b)
// ---------------------------------------------------------------------------
export type TipoEvento = 'consumo' | 'merma' | 'parada' | 'humedad' | 'energia' | 'nota' | 'envasado' | 'transferencia' | 'muestra' | 'llenado';
export type Presentacion = 'saco_50' | 'saco_40' | 'big_bag_1200' | 'granel';
export type ClaseConsumo = 'materia_prima' | 'aditivo' | 'subproducto';

export interface EventoTurno {
  id: string; turno_id: string; tipo: TipoEvento; kg: number | null; clase: ClaseConsumo | null;
  minutos: number | null; valor: number | null; estimada: boolean; nota: string | null;
  /** E3b: lo calcula el sistema al cerrar el turno (llenado del silo y materia prima por receta). */
  asiento_estimado?: boolean;
  /** Merma (M1): grupo del motivo: descarte, his_ext, partido, reproceso (o harina). */
  destino?: string | null;
  /** Parada (T2c): hora de inicio y de fin (vacía = la línea sigue parada) y tipo. */
  parada_inicio?: string | null; parada_fin?: string | null; parada_tipo?: TipoParada | null;
  /** Envasado (T1b): «pesado» (balanza o granel) o «nominal». */
  peso_origen?: 'pesado' | 'nominal' | null;
  /** Consumo: lotes que salieron. Envasado y transferencia: el lote que recibió, con su producto. */
  detalle: { lote_id: string; codigo: string; kg: number; saldo?: number; producto?: string }[];
  // Muestra de 5 sacos (T1b): detalle trae los 5 pesos ({ kg }) y valor el promedio.
  registrado_en: string; anulado_en: string | null; motivo_anulacion: string | null;
  unidades: number | null; presentacion: Presentacion | null;
  silo?: { codigo: string } | null; etapa?: { nombre: string } | null; equipo?: { nombre: string } | null; motivo?: { nombre: string } | null;
}

/** T2c: tipo de parada. La planificada no resta disponibilidad; la externa sí, pero se muestra aparte. */
export type TipoParada = 'planificada' | 'no_planificada' | 'externa';
export const TIPOS_PARADA: { id: TipoParada; texto: string; corto: string }[] = [
  { id: 'planificada', texto: 'Planificada', corto: 'Planificada' },
  { id: 'no_planificada', texto: 'No planificada', corto: 'No planificada' },
  { id: 'externa', texto: 'Externa (luz, agua, materia prima)', corto: 'Externa' },
];
export const tipoParadaTexto = (t: string | null | undefined) => TIPOS_PARADA.find((x) => x.id === (t ?? 'no_planificada'))?.corto ?? 'No planificada';

const DESTINO_TEXTO: Record<string, string> = { his_ext: 'HIS-EXT: a silo HIS', partido: 'grano partido: a silo', alimento_animal: 'HIS-EXT: a silo HIS', harina: 'pasa a harina', reproceso: 'reproceso: vuelve a la línea' };

export const SELECT_EVENTO = '*, silo:silos(codigo), etapa:etapas_planta(nombre), equipo:equipos_planta(nombre), motivo:motivos_planta(nombre)';

/** Presentaciones del envasado (kg por saco o big bag; granel se anota en kg). */
export const PRESENTACIONES: { id: Presentacion; texto: string; kg: number | null; unidad: string }[] = [
  { id: 'saco_50', texto: 'Saco 50 kg', kg: 50, unidad: 'sacos' },
  { id: 'saco_40', texto: 'Saco 40 kg', kg: 40, unidad: 'sacos' },
  { id: 'big_bag_1200', texto: 'Big bag 1.200 kg', kg: 1200, unidad: 'big bags' },
  { id: 'granel', texto: 'Granel', kg: null, unidad: 'kg' },
];
export const presentacionTexto = (p: Presentacion | null | undefined) => PRESENTACIONES.find((x) => x.id === p)?.texto ?? '';
const unidadTexto = (p: Presentacion | null | undefined, n: number) =>
  p === 'big_bag_1200' ? (n === 1 ? 'big bag' : 'big bags') : n === 1 ? 'saco' : 'sacos';

/** Qué se registra: el botón de la tableta y su texto. «aditivo» es un consumo de clase aditivo. */
export const BOTONES_EVENTO = [
  { id: 'soya', titulo: 'Consumo de soya', ayuda: 'Desde un silo, en kg', grande: true },
  { id: 'aditivo', titulo: 'Carga de aditivo', ayuda: 'Solo lotes liberados', grande: true },
  { id: 'merma', titulo: 'Merma', ayuda: 'Pesada, con motivo' },
  { id: 'parada', titulo: 'Parada', ayuda: 'Con hora de inicio y fin' },
  { id: 'humedad', titulo: 'Humedad', ayuda: 'Por etapa' },
  { id: 'energia', titulo: 'Energía', ayuda: 'Lectura del medidor' },
  { id: 'nota', titulo: 'Nota', ayuda: 'Cambio de silo u otro' },
] as const;
export type BotonEvento = (typeof BOTONES_EVENTO)[number]['id'];
export const esBotonEvento = (v: unknown): v is BotonEvento => BOTONES_EVENTO.some((b) => b.id === v);

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
/** M2: merma aprovechada con su lote en el silo («HIS-01 lote HE-261209-01»). */
const loteDeEvento = (e: EventoTurno) => ((e as { lote_id?: string | null }).lote_id && e.detalle?.[0]?.codigo ? [e.silo?.codigo, `lote ${e.detalle[0].codigo}`].filter(Boolean).join(' ') : null);

/** Título y detalle de un evento para la lista «Lo registrado». */
export function textoEvento(e: EventoTurno): { titulo: string; detalle: string } {
  switch (e.tipo) {
    case 'consumo': return {
      titulo: `${e.clase === 'aditivo' ? 'Carga de aditivo' : e.clase === 'subproducto' ? 'Consumo de subproducto' : 'Consumo de soya'} · ${n0(Number(e.kg))} kg${e.asiento_estimado ? ' (estimado por receta)' : ''}`,
      detalle: [e.silo?.codigo, e.detalle.length ? `lote${e.detalle.length > 1 ? 's' : ''} ${e.detalle.map((d) => d.codigo).join(' y ')}` : null].filter(Boolean).join(' · '),
    };
    case 'merma': return { titulo: `Merma · ${n0(Number(e.kg))} kg${e.estimada ? ' (estimada)' : ''}`, detalle: [e.motivo?.nombre, e.etapa?.nombre, e.destino && e.destino !== 'descarte' ? DESTINO_TEXTO[e.destino] : null, loteDeEvento(e)].filter(Boolean).join(' · ') };
    case 'parada': return {
      titulo: e.parada_inicio && !e.parada_fin ? `Parada abierta desde ${horaBolivia(e.parada_inicio)}` : `Parada · ${e.minutos} min`,
      detalle: [e.motivo?.nombre, e.equipo?.nombre, tipoParadaTexto(e.parada_tipo),
        e.parada_inicio && e.parada_fin ? `${horaBolivia(e.parada_inicio)} – ${horaBolivia(e.parada_fin)}` : null].filter(Boolean).join(' · '),
    };
    case 'humedad': return { titulo: `Humedad · ${Number(e.valor).toLocaleString('es-BO')} %`, detalle: e.etapa?.nombre ?? '' };
    case 'energia': return { titulo: `Energía · ${kwh(e.valor)}`, detalle: e.equipo?.nombre ?? '' };
    case 'nota': return { titulo: 'Nota', detalle: e.nota ?? '' };
    case 'envasado': return {
      titulo: e.presentacion === 'granel' || e.unidades == null
        ? `Envasado · ${n0(Number(e.kg))} kg a granel`
        : `Envasado · ${n0(e.unidades)} ${unidadTexto(e.presentacion, e.unidades)}${e.presentacion === 'big_bag_1200' ? '' : ` de ${PRESENTACIONES.find((x) => x.id === e.presentacion)?.kg} kg`}`,
      detalle: [e.detalle[0]?.producto, e.detalle[0] ? `lote ${e.detalle[0].codigo}` : null,
                e.presentacion === 'big_bag_1200' ? (e.peso_origen === 'pesado' ? `pesado ${n0(Number(e.kg))} kg` : 'peso nominal') : null].filter(Boolean).join(' · '),
    };
    case 'muestra': return {
      titulo: `Muestra de 5 sacos · ${Number(e.valor).toLocaleString('es-BO')} kg promedio`,
      detalle: [presentacionTexto(e.presentacion), (e.detalle as unknown as { kg: number }[]).map((d) => Number(d.kg).toLocaleString('es-BO')).join(' · ')].filter(Boolean).join(' · '),
    };
    case 'llenado': return {
      titulo: `Llenado de silo · ${n0(Number(e.kg))} kg (estimado)`,
      detalle: [e.silo?.codigo, e.detalle[0] ? `lote ${e.detalle[0].codigo}` : null, 'por horas de extrusora'].filter(Boolean).join(' · '),
    };
    case 'transferencia': return {
      titulo: `Transferencia · ${n0(Number(e.kg))} kg`,
      detalle: [e.detalle[0]?.producto, e.silo?.codigo, e.detalle[0] ? `lote ${e.detalle[0].codigo}` : null].filter(Boolean).join(' · '),
    };
  }
}

export interface ResumenTurno {
  soyaKg: number; aditivosKg: number; subproductoKg: number;
  envasadoKg: number; envasadoUnidades: number; sacos: number; bigBags: number; transferidoKg: number;
  mermaKg: number; mermaEstimadaKg: number; paradaMin: number; paradas: number; eventos: number; anulados: number;
  /** M3: merma por grupo. Descarte = pérdida; HIS-EXT = aprovechado (silo HIS); reproceso vuelve a la línea. */
  descarteKg: number; hisExtKg: number; reprocesoKg: number;
  /** Turnos · E2: llenado estimado del silo de producto (harina). */
  llenadoKg: number;
}

/** Totales del turno sin los eventos anulados. */
export function resumenEventos(eventos: (Pick<EventoTurno, 'tipo' | 'kg' | 'clase' | 'minutos' | 'estimada' | 'anulado_en'> & { parada_inicio?: string | null; unidades?: number | null; presentacion?: Presentacion | null; destino?: string | null })[]): ResumenTurno {
  const r: ResumenTurno = { soyaKg: 0, aditivosKg: 0, subproductoKg: 0, envasadoKg: 0, envasadoUnidades: 0, sacos: 0, bigBags: 0, transferidoKg: 0, mermaKg: 0, mermaEstimadaKg: 0, paradaMin: 0, paradas: 0, eventos: 0, anulados: 0, descarteKg: 0, hisExtKg: 0, reprocesoKg: 0, llenadoKg: 0 };
  for (const e of eventos) {
    if (e.anulado_en) { r.anulados += 1; continue; }
    r.eventos += 1;
    const kg = Number(e.kg ?? 0);
    if (e.tipo === 'consumo') {
      if (e.clase === 'aditivo') r.aditivosKg += kg;
      else if (e.clase === 'subproducto') r.subproductoKg += kg;
      else r.soyaKg += kg;
    } else if (e.tipo === 'merma') {
      // El reproceso vuelve a la línea: no es merma (T1a).
      if (e.destino === 'reproceso') { r.reprocesoKg += kg; continue; }
      if (e.estimada) r.mermaEstimadaKg += kg; else r.mermaKg += kg;
      // M3: HIS-EXT (y grupos aprovechados anteriores) aparte del descarte.
      if (e.destino === 'his_ext' || e.destino === 'partido' || e.destino === 'harina' || e.destino === 'alimento_animal') r.hisExtKg += kg;
      else r.descarteKg += kg;
    } else if (e.tipo === 'envasado') {
      r.envasadoKg += kg;
      r.envasadoUnidades += Number(e.unidades ?? 0);
      if ((e as { presentacion?: Presentacion | null }).presentacion === 'big_bag_1200') r.bigBags += Number(e.unidades ?? 0);
      else r.sacos += Number(e.unidades ?? 0);
    } else if (e.tipo === 'transferencia') {
      r.transferidoKg += kg;
    } else if (e.tipo === 'llenado') {
      r.llenadoKg += kg;
    } else if (e.tipo === 'parada') {
      // T2c: una parada abierta cuenta hasta ahora.
      r.paradaMin += e.minutos != null ? Number(e.minutos)
        : e.parada_inicio ? Math.max(0, Math.round((Date.now() - Date.parse(e.parada_inicio)) / 60_000)) : 0;
      r.paradas += 1;
    }
  }
  return r;
}

export const kgTexto = (n: number) => `${n0(n)} kg`;

/** «10 sacos · 2 big bags» (sin sumar sacos con big bags); vacío si no hay unidades. */
export function unidadesTexto(r: Pick<ResumenTurno, 'sacos' | 'bigBags'>): string {
  return [r.sacos ? `${r.sacos.toLocaleString('es-BO')} saco${r.sacos === 1 ? '' : 's'}` : '',
          r.bigBags ? `${r.bigBags.toLocaleString('es-BO')} big bag${r.bigBags === 1 ? '' : 's'}` : ''].filter(Boolean).join(' · ');
}

const HORA = 3_600_000;
const minutosDe = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));

type ConHorario = Pick<TurnoPlanta, 'turno'> & { hora_inicio?: string | null; hora_fin?: string | null };
/**
 * Horario del turno registrado: el guardado al abrirlo; la plantilla solo si viniera vacío (igual que
 * public.fin_turno_planta). Null si no hay ninguno.
 */
export function horarioTurno(t: ConHorario): { hora_inicio: string; hora_fin: string } | null {
  const ini = t.hora_inicio ?? t.turno?.hora_inicio, fin = t.hora_fin ?? t.turno?.hora_fin;
  return ini && fin ? { hora_inicio: ini, hora_fin: fin } : null;
}
/** «19:00 a 07:00» del turno registrado (vacío si no hay horario). */
export const horarioTurnoTexto = (t: ConHorario) => {
  const h = horarioTurno(t);
  return h ? `${h.hora_inicio.slice(0, 5)} a ${h.hora_fin.slice(0, 5)}` : '';
};

/** Instante (ms) en que termina el turno según su horario guardado, en hora de La Paz (UTC−4). La noche termina al día siguiente. */
export function finTurno(t: Pick<TurnoPlanta, 'fecha'> & ConHorario): number | null {
  const h = horarioTurno(t);
  if (!h) return null;
  const ini = minutosDe(h.hora_inicio), fin = minutosDe(h.hora_fin);
  return Date.parse(`${t.fecha}T00:00:00Z`) + (fin <= ini ? 86_400_000 : 0) + fin * 60_000 + 4 * HORA;
}

export type Vencimiento = 'en_hora' | 'por_cerrar' | 'vencido';

/** Plazo de registros (horas después del fin del turno): configuración turnos_plazo_registro_h; este es el respaldo. */
export const PLAZO_REGISTRO_H = 24;
export const CLAVE_PLAZO_REGISTRO = 'turnos_plazo_registro_h';
type ConPlazo = { plazo_h?: number | null };
/** Plazo del turno en horas (cargarTurno lo deja en t.plazo_h; sin él, el respaldo). Igual que public.turnos_plazo_registro. */
export function plazoTurnoH(t: ConPlazo): number {
  const v = t.plazo_h;
  return typeof v === 'number' && Number.isFinite(v) ? Math.min(72, Math.max(2, Math.round(v))) : PLAZO_REGISTRO_H;
}
/** Lee el plazo de registros de configuración. */
export async function leerPlazoRegistroH(supabase: SupabaseClient): Promise<number> {
  const { data } = await supabase.from('configuracion').select('valor').eq('clave', CLAVE_PLAZO_REGISTRO).maybeSingle();
  return plazoTurnoH({ plazo_h: typeof data?.valor === 'number' ? data.valor : null });
}

/**
 * Turno abierto después de su hora de fin (T0): «por_cerrar» desde 15 minutos (aviso amarillo, todavía
 * se registra) y «vencido» pasado el plazo de registros (24 h por defecto, configuración
 * turnos_plazo_registro_h; la base ya no acepta registros: solo se cierra). Tras una reapertura hay
 * 2 horas para corregir. Misma regla que turno_rechaza_eventos.
 */
export function vencimientoTurno(t: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno' | 'hora_inicio' | 'hora_fin'> & { reabierto_en?: string | null } & ConPlazo,
                                 ahora = Date.now()): { estado: Vencimiento; fin: number | null; pasadoMin: number } {
  const fin = finTurno(t);
  if (t.estado !== 'abierto' || fin == null) return { estado: 'en_hora', fin, pasadoMin: 0 };
  const pasadoMin = Math.max(0, Math.floor((ahora - fin) / 60_000));
  if (t.reabierto_en && ahora <= Date.parse(t.reabierto_en) + 2 * HORA) return { estado: 'en_hora', fin, pasadoMin };
  if (ahora > fin + plazoTurnoH(t) * HORA) return { estado: 'vencido', fin, pasadoMin };
  if (ahora >= fin + 15 * 60_000) return { estado: 'por_cerrar', fin, pasadoMin };
  return { estado: 'en_hora', fin, pasadoMin };
}

/** Hasta cuándo (ms) el turno acepta registros: el plazo después del fin, o 2 horas después de la reapertura. */
export function limiteRegistros(t: Pick<TurnoPlanta, 'fecha' | 'turno' | 'hora_inicio' | 'hora_fin'> & { reabierto_en?: string | null } & ConPlazo): number | null {
  const fin = finTurno(t);
  if (fin == null) return null;
  return Math.max(fin + plazoTurnoH(t) * HORA, t.reabierto_en ? Date.parse(t.reabierto_en) + 2 * HORA : 0);
}

/**
 * ¿El turno acepta registros y anulaciones? Abierto y dentro del plazo, o cerrado hace menos de 2 horas y
 * todavía dentro del plazo desde su fin. Igual que la base.
 */
export function turnoAdmiteEventos(t: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno' | 'hora_inicio' | 'hora_fin' | 'cerrado_en'> & { reabierto_en?: string | null; correccion_hasta?: string | null } & ConPlazo, ahora = Date.now()): boolean {
  if (enCorreccion(t, ahora)) return true;
  if (t.estado === 'abierto') return vencimientoTurno(t, ahora).estado !== 'vencido';
  if (t.estado !== 'cerrado' || !t.cerrado_en || Date.parse(t.cerrado_en) <= ahora - 2 * HORA) return false;
  const limite = limiteRegistros(t);
  return limite == null || ahora <= limite;
}

/** T2a: turno cerrado reabierto para corregir (acepta registros hasta correccion_hasta, sin bloquear la línea). */
export function enCorreccion(t: { estado: EstadoTurno; correccion_hasta?: string | null }, ahora = Date.now()): boolean {
  return t.estado === 'cerrado' && !!t.correccion_hasta && Date.parse(t.correccion_hasta) > ahora;
}

/** «hace 2 h 15 min» o «hace 40 min». */
export function haceTexto(minutos: number): string {
  const h = Math.floor(minutos / 60), m = minutos % 60;
  return `hace ${h ? `${h} h${m ? ` ${m} min` : ''}` : `${m} min`}`;
}

const diaBolivia = (ms: number) => new Date(ms - 4 * HORA).toISOString().slice(0, 10);
const diaCorto = (ms: number) =>
  new Date(ms).toLocaleDateString('es-BO', { weekday: 'short', day: 'numeric', timeZone: ZONA }).replace(/\./g, '').replace(',', '');

/** Hora de una firma o evento; con el día («vie 4 · 04:07») cuando no es el día del turno. */
export function horaConDia(iso: string | null | undefined, fechaTurno: string): string {
  if (!iso) return '';
  const ms = Date.parse(iso);
  return diaBolivia(ms) === fechaTurno ? horaBolivia(iso) : `${diaCorto(ms)} · ${horaBolivia(iso)}`;
}

/** «06:00 del viernes 4» (o solo «06:00» si termina el mismo día del turno). */
export function finTexto(fin: number, fechaTurno: string): string {
  const hora = horaBolivia(new Date(fin).toISOString());
  if (diaBolivia(fin) === fechaTurno) return hora;
  return `${hora} del ${new Date(fin).toLocaleDateString('es-BO', { weekday: 'long', day: 'numeric', timeZone: ZONA }).replace(',', '')}`;
}

/** Turno abierto que pasó el plazo de registros desde su hora de fin (se olvidó cerrar). */
export function turnoOlvidado(t: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno' | 'hora_inicio' | 'hora_fin'> & { reabierto_en?: string | null } & ConPlazo, ahora = new Date()): boolean {
  return vencimientoTurno(t, ahora.getTime()).estado === 'vencido';
}

/**
 * Lo que se escribe en el campo numérico del registro (teclado del celular o de la computadora):
 * solo números y, si admite decimales, una coma (el punto cuenta como coma); hasta 7 enteros y 1 decimal.
 * Sin decimales, los puntos se descartan: «6.000» queda «6000».
 */
export function limpiarNumero(texto: string, decimales: boolean): string {
  const t = texto.replace(/\s/g, '');
  if (!decimales) return t.replace(/\D/g, '').slice(0, 7);
  const [ent = '', ...resto] = t.replace(/\./g, ',').replace(/[^\d,]/g, '').split(',');
  const e = ent.slice(0, 7);
  if (!resto.length) return e;
  return `${e || '0'},${resto.join('').slice(0, 1)}`;
}

// ---------------------------------------------------------------------------
// Turnos v3 (diseño «Turnos - v3 lista con filtros» y documento de reglas, sección Producción – Turnos).
// ---------------------------------------------------------------------------

/** Límites de la lista de turnos: salen de configuración, nunca fijos en el código (estos son solo el respaldo). */
export interface LimitesTurno { toleranciaPct: number; paradaAmbarMin: number; mermaAlertaPct: number }
export const LIMITES_TURNO_RESPALDO: LimitesTurno = { toleranciaPct: 3, paradaAmbarMin: 20, mermaAlertaPct: 10 };
export const CLAVES_LIMITES_TURNO = ['turnos_tolerancia_pct', 'turnos_parada_ambar_min', 'turnos_merma_alerta_pct'] as const;

/** Lee los límites de las filas de configuración (clave, valor). */
export function limitesTurno(filas: { clave: string; valor: unknown }[] | null | undefined): LimitesTurno {
  const num = (clave: string, defecto: number) => {
    const v = (filas ?? []).find((f) => f.clave === clave)?.valor;
    return typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : defecto;
  };
  return {
    toleranciaPct: num('turnos_tolerancia_pct', LIMITES_TURNO_RESPALDO.toleranciaPct),
    paradaAmbarMin: num('turnos_parada_ambar_min', LIMITES_TURNO_RESPALDO.paradaAmbarMin),
    mermaAlertaPct: num('turnos_merma_alerta_pct', LIMITES_TURNO_RESPALDO.mermaAlertaPct),
  };
}

/**
 * Diferencia del turno = materia prima que entró − (envasado + pasado a silo + mermas), en % de lo que entró.
 * Es la misma cuenta que public.diferencia_turno en la base. Sin materia prima registrada no hay porcentaje
 * y se trata como fuera de tolerancia (hay que revisarlo).
 * Turnos · E2: en una línea estimada (harina) sale de la línea el llenado del silo, no lo envasado, y el turno no se
 * juzga (la diferencia real se revisa en el corte quincenal).
 */
export function diferenciaTurno(r: ResumenTurno, toleranciaPct: number, estimado = false): { entraKg: number; diferenciaKg: number; diferenciaPct: number | null; fuera: boolean } {
  const entraKg = r.soyaKg + r.subproductoKg + r.aditivosKg;
  const diferenciaKg = entraKg - ((estimado ? r.llenadoKg : r.envasadoKg) + r.transferidoKg + r.mermaKg + r.mermaEstimadaKg);
  const diferenciaPct = entraKg > 0 ? Math.round((diferenciaKg / entraKg) * 10_000) / 100 : null;
  return { entraKg, diferenciaKg, diferenciaPct, fuera: !estimado && (diferenciaPct == null || Math.abs(diferenciaPct) > toleranciaPct) };
}

/** Turnos · E2 (M4): una sola tolerancia por turno, la de su línea; la de Configuración queda de respaldo. */
export function toleranciaTurno(t: Pick<TurnoPlanta, 'linea'>, limites: LimitesTurno): number {
  const v = Number(t.linea?.tolerancia_turno_pct);
  return t.linea?.tolerancia_turno_pct != null && Number.isFinite(v) ? v : limites.toleranciaPct;
}
export const turnoEstimado = (t: Pick<TurnoPlanta, 'linea'>) => t.linea?.registro_produccion === 'estimado';

type BaseEntrada = Pick<ResumenTurno, 'soyaKg' | 'subproductoKg' | 'aditivosKg'>;
/** M3: kg en % de la materia prima que entró (un decimal). Null si no entró nada. */
export function pctDeEntrada(kg: number, r: BaseEntrada): number | null {
  const entra = r.soyaKg + r.subproductoKg + r.aditivosKg;
  return entra > 0 ? Math.round((kg / entra) * 1000) / 10 : null;
}
/** M3: merma (pérdida) = solo Descarte, en % de lo que entró. El aviso de merma alta mira solo esto. */
export function mermaPct(r: BaseEntrada & Pick<ResumenTurno, 'descarteKg'>): number | null {
  return pctDeEntrada(r.descarteKg, r);
}
/** M3: HIS-EXT (aprovechado) en % de lo que entró. */
export function hisExtPct(r: BaseEntrada & Pick<ResumenTurno, 'hisExtKg'>): number | null {
  return pctDeEntrada(r.hisExtKg, r);
}

/** «+0,8 %», «−3,2 %», «0 %» (un decimal, coma decimal y signo menos tipográfico). */
export function pctSigno(n: number | null): string {
  if (n == null) return '—';
  const v = Math.round(n * 10) / 10;
  const abs = Math.abs(v).toLocaleString('es-BO', { minimumFractionDigits: v % 1 === 0 ? 0 : 1, maximumFractionDigits: 1 });
  return v > 0 ? `+${abs} %` : v < 0 ? `−${abs} %` : `${abs} %`;
}

/** Estados de la lista (pestañas): suman el total. «Vencido sin cerrar» = pasó la hora de fin y sigue abierto. */
export type EstadoLista = 'abierto' | 'por_aprobar' | 'en_correccion' | 'aprobado' | 'vencido';
export const ESTADOS_LISTA: { id: EstadoLista; texto: string }[] = [
  { id: 'abierto', texto: 'Abiertos' },
  { id: 'por_aprobar', texto: 'Por aprobar' },
  { id: 'en_correccion', texto: 'En corrección' },
  { id: 'aprobado', texto: 'Aprobados' },
  { id: 'vencido', texto: 'Vencidos sin cerrar' },
];
export const esEstadoLista = (v: unknown): v is EstadoLista => ESTADOS_LISTA.some((e) => e.id === v);

export function estadoLista(t: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno' | 'hora_inicio' | 'hora_fin'> & { correccion_hasta?: string | null }, ahora = Date.now()): EstadoLista {
  if (t.estado === 'aprobado') return 'aprobado';
  if (t.estado === 'cerrado') return enCorreccion(t, ahora) ? 'en_correccion' : 'por_aprobar';
  const fin = finTurno(t);
  return fin != null && ahora > fin ? 'vencido' : 'abierto';
}

/**
 * Columna «Presentación · lote»: el mismo formato para todos los productos.
 * Una línea por presentación («Saco 50 kg · 120», «Granel · 4.150 kg») y los lotes debajo.
 */
export function presentacionesTurno(envasados: { presentacion: Presentacion | null; unidades: number | null; kg: number | null; anulado_en: string | null; detalle?: { codigo?: string; producto?: string }[] | null }[]): { lineas: string[]; lotes: string[]; productos: string[] } {
  const porPres = new Map<string, { unidades: number; kg: number }>();
  const lotes: string[] = []; const productos: string[] = [];
  for (const e of envasados) {
    if (e.anulado_en) continue;
    const p = e.presentacion ?? 'granel';
    const a = porPres.get(p) ?? { unidades: 0, kg: 0 };
    a.unidades += Number(e.unidades ?? 0); a.kg += Number(e.kg ?? 0);
    porPres.set(p, a);
    for (const d of e.detalle ?? []) {
      if (d.codigo && !lotes.includes(d.codigo)) lotes.push(d.codigo);
      if (d.producto && !productos.includes(d.producto)) productos.push(d.producto);
    }
  }
  const orden = PRESENTACIONES.map((x) => x.id as string);
  const lineas = [...porPres.entries()].sort(([a], [b]) => orden.indexOf(a) - orden.indexOf(b)).map(([p, a]) => {
    const texto = presentacionTexto(p as Presentacion) || p;
    return p === 'granel' ? `${texto} · ${kgTexto(a.kg)}` : `${texto} · ${a.unidades.toLocaleString('es-BO')}`;
  });
  return { lineas, lotes, productos };
}

/** «Tarde 7/12» a partir del nombre de la plantilla («Tarde - SG») y la fecha del turno. */
export function turnoCorto(nombre: string | null | undefined, fecha: string): string {
  const base = (nombre ?? 'Turno').split(' - ')[0];
  return `${base} ${Number(fecha.slice(8, 10))}/${Number(fecha.slice(5, 7))}`;
}
