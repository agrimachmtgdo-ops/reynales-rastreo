import Storage from 'expo-sqlite/kv-store';
import type { Etapa } from '@reynales/shared';
import type { Viaje } from './tipos';

/**
 * Estado pequeño que comparten la pantalla y la tarea en segundo plano
 * (se guarda en el teléfono para sobrevivir si Android cierra la app).
 */
export interface EstadoRastreo {
  asignacionId: string | null;
  etapa: Etapa | null;
  modoPeru: boolean;
  ultimoEnvio: number;          // ms
  ultimoEnvioOk: boolean;
  bytesUsados: number;          // datos aproximados gastados en este viaje
  ultimoGuardado: { t: number; lat: number; lon: number } | null;
  ultimaVelocidadKmh: number;
  fallosSeguidos: number;       // envíos fallidos seguidos (para espaciar reintentos)
  /** El servidor rechazó el acceso de este teléfono (sesión perdida): no se reintenta. */
  sinAcceso: boolean;
  /** Copia del viaje para mostrarlo y seguir rastreando aunque la app abra sin señal. */
  viaje: Viaje | null;
  /** El servidor pide bajar la actualización aunque sea con datos móviles (solo entre viajes). */
  actualizacionCritica: boolean;
  /** Aviso de emergencia que no se pudo enviar: lo reintenta también la tarea en segundo plano. a = su viaje. */
  emergenciaPendiente: { motivo: string; lat: number | null; lon: number | null; t: number; a?: string } | null;
  /** Entrega confirmada sin señal: se envía después con la hora en que el chofer la confirmó (M2). */
  entregaPendiente: EntregaPendiente | null;
  /** Última respuesta del servidor para el viaje vigente (con o sin puntos): marca la señal de vida (M2). */
  ultimoContacto: number;
  /** Despacho canceló el viaje: motivo para mostrarlo al chofer (M2). */
  cierre: { etapa: 'cancelado' | 'reemplazado'; nota: string | null; a: string } | null;
  /** Mensaje para el chofer en la pantalla de inicio (por ejemplo, una entrega que el servidor rechazó). */
  avisoChofer: string | null;
  /** Avisos de despacho recibidos en este viaje (entrega A4). */
  avisos: AvisoDespacho[];
  /** Confirmaciones por enviar al servidor (sirven sin señal: se envían después). */
  avisosPorConfirmar: { recibidos: string[]; entendidos: string[] };
  /** Viaje para el que ya se mostró la notificación «Está llegando» (una sola vez por viaje). */
  avisoLlegada: string | null;
  /** Avisos de demora guardados sin señal (se envían con su hora original). */
  demorasPendientes: DemoraPendiente[];
  /** Último aviso de batería baja mostrado en este viaje (30 o 15 %); se reinicia al cargar. */
  avisoBateria: number | null;
  /** Ya se avisó en este viaje que el ahorro de batería volvió a activarse. */
  avisoAhorro: boolean;
  /** M3a: viaje entregado en el transbordo cuyo conteo el chofer aún no revisó (Conforme / No conforme). */
  recepcionPorRevisar: string | null;
}

export interface AvisoDespacho {
  id: string;
  texto: string;
  creado_en: string;
  entendido: boolean;
}

export interface EntregaPendiente {
  /** Viaje (asignación) entregado. */
  a: string;
  datos: Record<string, unknown>;
  /** Fotos de la entrega (ruta en el almacenamiento y copia local): se encolan al registrarse la entrega. */
  fotos: { ruta: string; archivo: string }[];
  /** Fotos tomadas fuera de Bolivia: se suben solo con Wi-Fi o de vuelta en Bolivia. */
  soloWifi: boolean;
  t: number;
}

export type MotivoDemora = 'bloqueo' | 'control' | 'falla' | 'clima' | 'otro';

export interface DemoraPendiente {
  motivo: MotivoDemora;
  nota: string | null;
  lat: number | null;
  lon: number | null;
  /** Foto tomada con la cámara (nombre en el almacenamiento y copia local): se sube solo después de que el aviso llegue. */
  foto: { nombre: string; archivo: string } | null;
  t: number;
  /** Viaje al que pertenece el aviso (desde M2; antes se enviaba al viaje vigente). */
  a?: string;
}

const CLAVE = 'estado_rastreo_v1';
const INICIAL: EstadoRastreo = {
  asignacionId: null,
  etapa: null,
  modoPeru: false,
  ultimoEnvio: 0,
  ultimoEnvioOk: true,
  bytesUsados: 0,
  ultimoGuardado: null,
  ultimaVelocidadKmh: 0,
  fallosSeguidos: 0,
  sinAcceso: false,
  viaje: null,
  actualizacionCritica: false,
  emergenciaPendiente: null,
  entregaPendiente: null,
  ultimoContacto: 0,
  cierre: null,
  avisoChofer: null,
  demorasPendientes: [],
  avisoBateria: null,
  avisoAhorro: false,
  recepcionPorRevisar: null,
  avisoLlegada: null,
  avisos: [],
  avisosPorConfirmar: { recibidos: [], entendidos: [] },
};

export async function leerEstado(): Promise<EstadoRastreo> {
  try {
    const crudo = await Storage.getItem(CLAVE);
    return crudo ? { ...INICIAL, ...(JSON.parse(crudo) as Partial<EstadoRastreo>) } : { ...INICIAL };
  } catch {
    return { ...INICIAL };
  }
}

// La pantalla y la tarea en segundo plano guardan a la vez: se hace de a uno para no
// perder cambios (cada guardado lee, mezcla y escribe).
let cola: Promise<unknown> = Promise.resolve();
function enOrden<T>(trabajo: () => Promise<T>): Promise<T> {
  const r = cola.then(trabajo, trabajo);
  cola = r.catch(() => undefined);
  return r;
}

export function guardarEstado(cambios: Partial<EstadoRastreo>): Promise<EstadoRastreo> {
  return enOrden(async () => {
    const nuevo = { ...(await leerEstado()), ...cambios };
    await Storage.setItem(CLAVE, JSON.stringify(nuevo));
    return nuevo;
  });
}

/**
 * Empieza un viaje nuevo en este teléfono. Los puntos sin enviar del viaje anterior
 * se conservan en la cola, marcados con su propio viaje, y se envían a ese viaje.
 * También se conservan la entrega, la emergencia y las demoras que quedaron sin enviar:
 * cada una lleva su viaje (M2, APP-7).
 */
export function reiniciarEstado(asignacionId: string | null, etapa: Etapa | null, viaje: Viaje | null = null) {
  return enOrden(async () => {
    const actual = await leerEstado();
    const anterior = actual.asignacionId;
    const conViaje = <T extends { a?: string }>(x: T): T => ({ ...x, a: x.a ?? anterior ?? undefined });
    await Storage.setItem(CLAVE, JSON.stringify({
      ...INICIAL,
      asignacionId,
      etapa,
      viaje,
      // La actualización crítica pendiente se conserva entre viajes.
      actualizacionCritica: actual.actualizacionCritica,
      entregaPendiente: actual.entregaPendiente,
      avisoChofer: actual.avisoChofer,
      recepcionPorRevisar: actual.recepcionPorRevisar,
      emergenciaPendiente: actual.emergenciaPendiente ? conViaje(actual.emergenciaPendiente) : null,
      demorasPendientes: actual.demorasPendientes.map(conViaje),
    }));
  });
}
