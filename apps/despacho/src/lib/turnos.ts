/** Turnos de planta (Control de producción · Fase 2a): abierto → cerrado → aprobado. */

export type EstadoTurno = 'abierto' | 'cerrado' | 'aprobado';

export interface TurnoPlanta {
  id: string; linea_id: string; fecha: string; turno_id: string; estado: EstadoTurno;
  jefe_apertura_id: string; abierto_en: string; jefe_cierre_id: string | null; cerrado_en: string | null;
  novedades: string | null; aprobado_por: string | null; aprobado_en: string | null;
  reabierto_en: string | null; motivo_reapertura: string | null;
  linea?: { nombre: string } | null;
  turno?: { nombre: string; hora_inicio: string; hora_fin: string } | null;
  jefe_apertura?: { nombre: string } | null;
  jefe_cierre?: { nombre: string } | null;
  aprobador?: { nombre: string } | null;
}

export const SELECT_TURNO = '*, linea:lineas_planta(nombre), turno:turnos_plantilla(nombre, hora_inicio, hora_fin), '
  + 'jefe_apertura:jefes_turno!turnos_planta_jefe_apertura_id_fkey(nombre), jefe_cierre:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre), '
  + 'aprobador:usuarios!turnos_planta_aprobado_por_fkey(nombre)';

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

/** Respuesta de abrir_turno y cerrar_turno cuando el PIN no pasa. */
export interface RespuestaPin { estado: 'ok' | 'pin_incorrecto' | 'bloqueado' | 'jefe_inactivo'; turno_id?: string; restantes?: number; hasta?: string }

/** Mensaje para el jefe de turno según lo que devolvió la base. Null si el PIN pasó. */
export function mensajePin(r: RespuestaPin): string | null {
  switch (r.estado) {
    case 'ok': return null;
    case 'pin_incorrecto':
      return `PIN incorrecto. ${r.restantes === 1 ? 'Le queda 1 intento' : `Le quedan ${r.restantes ?? 0} intentos`} antes de que se bloquee por 15 minutos.`;
    case 'bloqueado':
      return `El PIN está bloqueado por intentos fallidos hasta las ${horaBolivia(r.hasta)}. Producción puede asignarle un PIN nuevo en Catálogos → Planta → Jefes de turno.`;
    case 'jefe_inactivo':
      return 'Ese jefe de turno no está activo. Elija otro o pida a producción que lo active.';
  }
}

/**
 * Lecturas de energía escritas en el formulario (campos lectura_<equipo>), como en Bolivia:
 * «48.210» son 48 210 kWh (punto de miles) y «48210,5» lleva coma decimal.
 */
export function leerLecturas(f: FormData): { lecturas: { equipo_id: string; lectura: number }[]; error?: { campo: string } } {
  const lecturas: { equipo_id: string; lectura: number }[] = [];
  for (const [clave, valor] of f.entries()) {
    if (!clave.startsWith('lectura_') || typeof valor !== 'string') continue;
    const v = valor.trim().replace(/\s*kwh$/i, '');
    if (!v) return { lecturas, error: { campo: clave } };
    const n = /^\d{1,3}([.\s]\d{3})+$/.test(v) ? Number(v.replace(/[.\s]/g, ''))
      : /^\d{1,3}(\.\d{3})+,\d+$/.test(v) ? Number(v.replace(/\./g, '').replace(',', '.'))
      : Number(v.replace(',', '.'));
    if (!Number.isFinite(n) || n < 0) return { lecturas, error: { campo: clave } };
    lecturas.push({ equipo_id: clave.slice('lectura_'.length), lectura: n });
  }
  return { lecturas };
}

export const kwh = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kWh`);

// ---------------------------------------------------------------------------
// Eventos del turno (Fase 2b)
// ---------------------------------------------------------------------------
export type TipoEvento = 'consumo' | 'merma' | 'parada' | 'humedad' | 'energia' | 'nota' | 'envasado' | 'transferencia';
export type Presentacion = 'saco_50' | 'saco_40' | 'big_bag_1200' | 'granel';
export type ClaseConsumo = 'materia_prima' | 'aditivo' | 'subproducto';

export interface EventoTurno {
  id: string; turno_id: string; tipo: TipoEvento; kg: number | null; clase: ClaseConsumo | null;
  minutos: number | null; valor: number | null; estimada: boolean; nota: string | null;
  /** Consumo: lotes que salieron. Envasado y transferencia: el lote que recibió, con su producto. */
  detalle: { lote_id: string; codigo: string; kg: number; saldo?: number; producto?: string }[];
  registrado_en: string; anulado_en: string | null; motivo_anulacion: string | null;
  unidades: number | null; presentacion: Presentacion | null;
  silo?: { codigo: string } | null; etapa?: { nombre: string } | null; equipo?: { nombre: string } | null; motivo?: { nombre: string } | null;
}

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
  { id: 'parada', titulo: 'Parada', ayuda: '10 min o más' },
  { id: 'humedad', titulo: 'Humedad', ayuda: 'Por etapa' },
  { id: 'energia', titulo: 'Energía', ayuda: 'Lectura del medidor' },
  { id: 'nota', titulo: 'Nota', ayuda: 'Cambio de silo u otro' },
] as const;
export type BotonEvento = (typeof BOTONES_EVENTO)[number]['id'];
export const esBotonEvento = (v: unknown): v is BotonEvento => BOTONES_EVENTO.some((b) => b.id === v);

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Título y detalle de un evento para la lista «Lo registrado». */
export function textoEvento(e: EventoTurno): { titulo: string; detalle: string } {
  switch (e.tipo) {
    case 'consumo': return {
      titulo: `${e.clase === 'aditivo' ? 'Carga de aditivo' : e.clase === 'subproducto' ? 'Consumo de subproducto' : 'Consumo de soya'} · ${n0(Number(e.kg))} kg`,
      detalle: [e.silo?.codigo, e.detalle.length ? `lote${e.detalle.length > 1 ? 's' : ''} ${e.detalle.map((d) => d.codigo).join(' y ')}` : null].filter(Boolean).join(' · '),
    };
    case 'merma': return { titulo: `Merma · ${n0(Number(e.kg))} kg${e.estimada ? ' (estimada)' : ''}`, detalle: [e.motivo?.nombre, e.etapa?.nombre].filter(Boolean).join(' · ') };
    case 'parada': return { titulo: `Parada · ${e.minutos} min`, detalle: [e.motivo?.nombre, e.equipo?.nombre].filter(Boolean).join(' · ') };
    case 'humedad': return { titulo: `Humedad · ${Number(e.valor).toLocaleString('es-BO')} %`, detalle: e.etapa?.nombre ?? '' };
    case 'energia': return { titulo: `Energía · ${kwh(e.valor)}`, detalle: e.equipo?.nombre ?? '' };
    case 'nota': return { titulo: 'Nota', detalle: e.nota ?? '' };
    case 'envasado': return {
      titulo: e.presentacion === 'granel' || e.unidades == null
        ? `Envasado · ${n0(Number(e.kg))} kg a granel`
        : `Envasado · ${n0(e.unidades)} ${unidadTexto(e.presentacion, e.unidades)}${e.presentacion === 'big_bag_1200' ? '' : ` de ${PRESENTACIONES.find((x) => x.id === e.presentacion)?.kg} kg`}`,
      detalle: [e.detalle[0]?.producto, e.detalle[0] ? `lote ${e.detalle[0].codigo}` : null].filter(Boolean).join(' · '),
    };
    case 'transferencia': return {
      titulo: `Transferencia · ${n0(Number(e.kg))} kg`,
      detalle: [e.detalle[0]?.producto, e.silo?.codigo, e.detalle[0] ? `lote ${e.detalle[0].codigo}` : null].filter(Boolean).join(' · '),
    };
  }
}

export interface ResumenTurno {
  soyaKg: number; aditivosKg: number; subproductoKg: number;
  envasadoKg: number; envasadoUnidades: number; transferidoKg: number;
  mermaKg: number; mermaEstimadaKg: number; paradaMin: number; paradas: number; eventos: number; anulados: number;
}

/** Totales del turno sin los eventos anulados (el balance con materia seca llega en la Fase 3). */
export function resumenEventos(eventos: (Pick<EventoTurno, 'tipo' | 'kg' | 'clase' | 'minutos' | 'estimada' | 'anulado_en'> & { unidades?: number | null })[]): ResumenTurno {
  const r: ResumenTurno = { soyaKg: 0, aditivosKg: 0, subproductoKg: 0, envasadoKg: 0, envasadoUnidades: 0, transferidoKg: 0, mermaKg: 0, mermaEstimadaKg: 0, paradaMin: 0, paradas: 0, eventos: 0, anulados: 0 };
  for (const e of eventos) {
    if (e.anulado_en) { r.anulados += 1; continue; }
    r.eventos += 1;
    const kg = Number(e.kg ?? 0);
    if (e.tipo === 'consumo') {
      if (e.clase === 'aditivo') r.aditivosKg += kg;
      else if (e.clase === 'subproducto') r.subproductoKg += kg;
      else r.soyaKg += kg;
    } else if (e.tipo === 'merma') {
      if (e.estimada) r.mermaEstimadaKg += kg; else r.mermaKg += kg;
    } else if (e.tipo === 'envasado') {
      r.envasadoKg += kg;
      r.envasadoUnidades += Number(e.unidades ?? 0);
    } else if (e.tipo === 'transferencia') {
      r.transferidoKg += kg;
    } else if (e.tipo === 'parada') {
      r.paradaMin += Number(e.minutos ?? 0);
      r.paradas += 1;
    }
  }
  return r;
}

export const kgTexto = (n: number) => `${n0(n)} kg`;

/** Turno abierto que pasó 2 horas de su hora de fin (se olvidó cerrar). */
export function turnoOlvidado(t: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno'>, ahora = new Date()): boolean {
  if (t.estado !== 'abierto' || !t.turno) return false;
  const [hi, mi] = t.turno.hora_inicio.split(':').map(Number);
  const [hf, mf] = t.turno.hora_fin.split(':').map(Number);
  const cruza = hf! * 60 + mf! <= hi! * 60 + mi!;
  // Hora de fin en La Paz (UTC−4) → instante UTC.
  const fin = Date.parse(`${t.fecha}T00:00:00Z`) + (cruza ? 86_400_000 : 0) + (hf! * 60 + mf!) * 60_000 + 4 * 3_600_000;
  return ahora.getTime() > fin + 2 * 3_600_000;
}
