/**
 * Tablero en vivo sin ruido (revisión 12-dic-2026): qué necesita cada camión y la única franja de alertas.
 * Funciones puras, sin React ni base de datos (pruebas en pruebas/franjaTablero.test.ts).
 * No cambian cómo se calcula el estado: usan grupoDe, nivelSinContacto y prioridad de lib/tipos.
 */
import {
  duracion, grupoDe, haceCuanto, minutosDetenido, MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO, nivelSinContacto, textoEmergencia,
  type AsignacionEnVivo, type MinutosSinContacto,
} from './tipos.ts';
import type { SeguimientoCamion } from './seguimiento.ts';

/** Lo que el tablero necesita del seguimiento de un camión (F0-B). */
export type SeguimientoTablero = Pick<SeguimientoCamion, 'situacion' | 'verificacion_vencida' | 'proxima_verificacion'>;

/**
 * Lo que pide un camión, de lo más urgente a lo menos:
 * emergencia · llamar (sin contacto más allá de la alerta roja) · sin_contacto (aviso amarillo) · detenido · desvio (fuera de ruta)
 * · bloqueo_pendiente (bloqueo sin gestionar: lo avisó el chofer y nadie lo registró, o lleva más horas que el aviso a gerencia)
 * · sin_senal (menos que el aviso: esperar) · bloqueo (informado: registrado por despacho, alarmas en pausa) · null (sin incidencias).
 */
export type AccionCamion = 'emergencia' | 'llamar' | 'sin_contacto' | 'detenido' | 'desvio' | 'bloqueo_pendiente' | 'sin_senal' | 'bloqueo' | null;

/** Acciones que ponen al camión en «Requieren acción» (filtro y sección de la lista). */
export const REQUIEREN_ACCION: readonly AccionCamion[] = ['emergencia', 'llamar', 'sin_contacto', 'detenido', 'desvio', 'bloqueo_pendiente'];

/** Horas de un bloqueo registrado tras las que vuelve a pedir gestión (configuracion.bloqueo_aviso_gerencia_h). */
export const HORAS_BLOQUEO_GESTION = 24;

/** Bloqueos registrados que ya pasaron el plazo: sus camiones vuelven a «Requieren acción». */
export function bloqueosVencidos(bloqueos: { id: string; inicio?: string | null }[], horas = HORAS_BLOQUEO_GESTION, ahora = Date.now()): Set<string> {
  return new Set(bloqueos.filter((b) => b.inicio && ahora - Date.parse(b.inicio) >= horas * 3_600_000).map((b) => b.id));
}

type Camion = Pick<AsignacionEnVivo, 'etapa' | 'ultima_senal' | 'detenido_desde' | 'emergencia_en' | 'desvio_desde' | 'bloqueo_id'>
  & Partial<Pick<AsignacionEnVivo, 'tel_estado_en' | 'demora_motivo' | 'demora_desde' | 'demora_hasta'>>;

/** ¿El chofer avisó un bloqueo que sigue vigente y despacho todavía no lo registró? */
export const bloqueoAvisado = (a: Camion, ahora = Date.now()) =>
  a.demora_motivo === 'bloqueo' && !a.bloqueo_id && !!a.demora_hasta && Date.parse(a.demora_hasta) > ahora;

/** Qué necesita el camión ahora. Un camión en un bloqueo registrado no queda «para llamar» (sus alarmas están en pausa). */
export function accionCamion(
  a: Camion,
  ahora = Date.now(),
  minDetenido = MINUTOS_DETENIDO,
  minSinContacto: MinutosSinContacto = MINUTOS_SIN_CONTACTO,
  vencidos: ReadonlySet<string> = new Set(),
  seguimiento: SeguimientoTablero | null = null,
): AccionCamion {
  if (a.emergencia_en) return 'emergencia';
  if (a.etapa === 'programado') return null;
  if (a.bloqueo_id) return vencidos.has(a.bloqueo_id) ? 'bloqueo_pendiente' : 'bloqueo';
  const g = grupoDe(a, ahora, minDetenido);
  if (g === 'sin_senal') {
    // Seguimiento manual autorizado: no se espera señal; pide llamar solo cuando venció la próxima verificación.
    if (seguimiento?.situacion === 'sin_cobertura') return 'sin_senal';
    if (seguimiento?.situacion === 'manual') return verificacionVencida(seguimiento, ahora) ? 'llamar' : 'sin_senal';
    const n = nivelSinContacto({ ultima_senal: a.ultima_senal, tel_estado_en: a.tel_estado_en ?? null }, ahora, minSinContacto).nivel;
    if (n === 'llamar' || n === 'sin_contacto') return n;
    return bloqueoAvisado(a, ahora) ? 'bloqueo_pendiente' : 'sin_senal';
  }
  if (bloqueoAvisado(a, ahora)) return 'bloqueo_pendiente';
  if (g === 'detenido') return 'detenido';
  if (a.desvio_desde) return 'desvio';
  return null;
}

const verificacionVencida = (s: SeguimientoTablero, ahora: number) =>
  s.verificacion_vencida || (!!s.proxima_verificacion && Date.parse(s.proxima_verificacion) < ahora);

export const requiereAccion = (accion: AccionCamion) => REQUIEREN_ACCION.includes(accion);

/** Secciones de la lista: cada camión va en una sola. «Sin incidencias» no admite bloqueos ni teléfonos sin señal. */
export type SeccionTablero = 'accion' | 'bloqueo' | 'espera' | 'sin_incidencias';
export function seccionDe(accion: AccionCamion): SeccionTablero {
  if (requiereAccion(accion)) return 'accion';
  if (accion === 'bloqueo') return 'bloqueo';
  return accion === 'sin_senal' ? 'espera' : 'sin_incidencias';
}

/** Tono de la barra izquierda y del texto de estado de la fila. */
export type Tono = 'rojo' | 'oro' | 'gris' | 'verde' | 'cafe';

export function tonoAccion(accion: AccionCamion, etapa: string): Tono {
  if (accion === 'emergencia' || accion === 'llamar') return 'rojo';
  if (accion === 'sin_contacto' || accion === 'detenido' || accion === 'desvio' || accion === 'bloqueo_pendiente' || accion === 'bloqueo') return 'oro';
  if (accion === 'sin_senal') return 'gris';
  if (etapa === 'programado') return 'cafe';
  return etapa === 'en_frontera' ? 'oro' : 'verde';
}

/** Estado corto de la fila («Llamar · 3 días», «Detenido · 42 min»); null si el camión está en orden (se muestra la llegada). */
export function estadoCorto(
  a: Camion & Pick<AsignacionEnVivo, 'emergencia_motivo'>,
  accion: AccionCamion,
  ahora = Date.now(),
  minSinContacto: MinutosSinContacto = MINUTOS_SIN_CONTACTO,
  seguimiento: SeguimientoTablero | null = null,
): string | null {
  const sinContacto = () => duracion(nivelSinContacto({ ultima_senal: a.ultima_senal, tel_estado_en: a.tel_estado_en ?? null }, ahora, minSinContacto).minutos);
  if (seguimiento?.situacion === 'sin_cobertura' && accion === 'sin_senal') return 'Sin cobertura autorizada';
  if (seguimiento?.situacion === 'manual' && (accion === 'llamar' || accion === 'sin_senal')) {
    return accion === 'llamar' ? 'Manual · verificar ahora' : 'Seguimiento manual';
  }
  // Nunca hubo teléfono: se dice por qué (la situación viene de la base; si el teléfono ya se conectó, manda lo que llegó).
  if (accion === 'llamar' && !a.ultima_senal && !a.tel_estado_en) {
    if (seguimiento?.situacion === 'sin_app') return 'Llamar · app sin vincular';
    if (seguimiento?.situacion === 'sin_gps') return 'Llamar · sin primera posición';
  }
  switch (accion) {
    case 'emergencia': return `Emergencia · ${textoEmergencia(a.emergencia_motivo)}`;
    case 'llamar': return a.ultima_senal || a.tel_estado_en ? `Llamar · ${sinContacto()}` : 'Llamar · nunca envió';
    case 'sin_contacto': return `Sin contacto · ${sinContacto()}`;
    case 'sin_senal': return `Sin señal · ${sinContacto()}`;
    case 'detenido': return `Detenido · ${duracion(minutosDetenido(a, ahora))}`;
    case 'desvio': return `Fuera de ruta · ${haceCuanto(a.desvio_desde ?? null, ahora).replace('hace ', '')}`;
    case 'bloqueo_pendiente': return a.bloqueo_id ? 'Bloqueo · revisar gestión' : 'Bloqueo sin registrar';
    case 'bloqueo': return 'Bloqueo informado';
    default: return null;
  }
}

/** Un camión para la franja: solo lo que la franja necesita. */
export interface CamionFranja {
  id: string;
  placa: string;
  accion: AccionCamion;
  /** Motivo de la emergencia (para el texto cuando hay una sola). */
  motivo?: string | null;
  chofer?: string | null;
}
export interface BloqueoFranja { id: string; lugar: string; causa: string; inicio?: string | null }

export type NivelFranja = 'emergencia' | 'llamar' | 'atencion' | 'bloqueo';

export interface Franja {
  nivel: NivelFranja;
  /** Texto de una línea con la acción. Sin horas que cambian cada minuto: así la región en vivo no se repite. */
  texto: string;
  /** «También: 2 por revisar · 1 bloqueo» (vacío si no hay nada más). */
  tambien: string;
  /** Camiones del nivel mostrado, en el orden recibido (prioridad del tablero). */
  ids: string[];
  /** Bloqueos activos (para el enlace «Ver bloqueos»). */
  bloqueos: number;
}

const placas = (lista: CamionFranja[]) => {
  const p = lista.map((c) => c.placa);
  if (p.length <= 3) return p.length === 1 ? p[0]! : `${p.slice(0, -1).join(', ')} y ${p.at(-1)}`;
  return `${p.slice(0, 3).join(', ')} y ${p.length - 3} más`;
};
const camiones = (n: number) => (n === 1 ? '1 camión' : `${n} camiones`);

/**
 * La única franja del tablero: solo el nivel más alto (emergencia > llamar > atención > bloqueo) y, en una segunda
 * línea corta, lo que queda en los niveles de abajo. `veLlamar` = ve la alerta roja «Llamar al chofer»
 * (administración, logística y gerencia); sin ella, esos camiones cuentan como «por revisar».
 * `camionesEnBloqueo` = camiones detenidos en bloqueos activos.
 */
export function franjaTablero(
  lista: CamionFranja[],
  bloqueos: BloqueoFranja[],
  { veLlamar = true, alertaMin = MINUTOS_SIN_CONTACTO.alerta, camionesEnBloqueo = 0, textoCausa = (c: string) => c }:
  { veLlamar?: boolean; alertaMin?: number; camionesEnBloqueo?: number; textoCausa?: (c: string) => string } = {},
): Franja | null {
  const emergencias = lista.filter((c) => c.accion === 'emergencia');
  const llamar = veLlamar ? lista.filter((c) => c.accion === 'llamar') : [];
  const revisar = lista.filter((c) => c.accion === 'sin_contacto' || c.accion === 'detenido' || c.accion === 'desvio' || c.accion === 'bloqueo_pendiente' || (!veLlamar && c.accion === 'llamar'));
  const nBloqueos = bloqueos.length;

  const partes = (incluir: { llamar?: boolean; revisar?: boolean }) => {
    const p: string[] = [];
    if (incluir.llamar && llamar.length) p.push(`${llamar.length} para llamar`);
    if (incluir.revisar && revisar.length) p.push(`${revisar.length} por revisar`);
    if (nBloqueos) p.push(nBloqueos === 1 ? '1 bloqueo' : `${nBloqueos} bloqueos`);
    return p.length ? `También: ${p.join(' · ')}` : '';
  };

  if (emergencias.length) {
    const u = emergencias[0]!;
    const texto = emergencias.length === 1
      ? `Emergencia en ${u.placa}: ${textoEmergencia(u.motivo)}${u.chofer ? ` · ${u.chofer}` : ''}. Atiéndala ya.`
      : `${emergencias.length} emergencias: ${placas(emergencias)}. Atiéndalas ya.`;
    return { nivel: 'emergencia', texto, tambien: partes({ llamar: true, revisar: true }), ids: emergencias.map((c) => c.id), bloqueos: nBloqueos };
  }
  if (llamar.length) {
    return {
      nivel: 'llamar',
      texto: `${camiones(llamar.length)} sin contacto más de ${duracion(alertaMin)}: ${placas(llamar)}. Llame al chofer.`,
      tambien: partes({ revisar: true }), ids: llamar.map((c) => c.id), bloqueos: nBloqueos,
    };
  }
  if (revisar.length) {
    return {
      nivel: 'atencion',
      texto: `${camiones(revisar.length)} por revisar: ${placas(revisar)}.`,
      tambien: partes({}), ids: revisar.map((c) => c.id), bloqueos: nBloqueos,
    };
  }
  if (nBloqueos) {
    const b = bloqueos[0]!;
    const texto = nBloqueos === 1
      ? `Bloqueo en ${b.lugar} · ${textoCausa(b.causa)} · ${camionesEnBloqueo === 1 ? '1 camión detenido' : `${camionesEnBloqueo} camiones detenidos`}. Sus alarmas están en pausa.`
      : `${nBloqueos} bloqueos de ruta activos · ${camionesEnBloqueo === 1 ? '1 camión detenido' : `${camionesEnBloqueo} camiones detenidos`}. Sus alarmas están en pausa.`;
    return { nivel: 'bloqueo', texto, tambien: '', ids: [], bloqueos: nBloqueos };
  }
  return null;
}

/** Fecha (AAAA-MM-DD) en La Paz. */
const diaLaPaz = (t: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date(t));
const horaLaPaz = (iso: string) => new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'America/La_Paz' }).format(new Date(iso));

/**
 * Llegada estimada C6 en pocas palabras para la fila: «Llega hoy 19:40–21:10», «Llega hoy 22:40 – mañana 01:10» o «Llega 14/12/2026».
 * El detalle completo (textoLlegada y detalleLlegada) va en la tarjeta abierta.
 */
export function llegadaCorta(desde: string, hasta: string, ahora = Date.now()): string {
  const hoy = diaLaPaz(ahora);
  const manana = diaLaPaz(ahora + 86_400_000);
  const d1 = diaLaPaz(Date.parse(desde));
  const d2 = diaLaPaz(Date.parse(hasta));
  const dia = (d: string) => {
    if (d === hoy) return 'hoy';
    if (d === manana) return 'mañana';
    const [a, m, dd] = d.split('-');
    return `${dd}/${m}/${a}`;
  };
  if (d1 === d2) {
    const rango = horaLaPaz(desde) === horaLaPaz(hasta) ? horaLaPaz(desde) : `${horaLaPaz(desde)}–${horaLaPaz(hasta)}`;
    return d1 === hoy || d1 === manana ? `Llega ${dia(d1)} ${rango}` : `Llega ${dia(d1)}`;
  }
  return d1 === hoy || d1 === manana ? `Llega ${dia(d1)} ${horaLaPaz(desde)} – ${dia(d2)} ${horaLaPaz(hasta)}` : `Llega ${dia(d1)}–${dia(d2)}`;
}
