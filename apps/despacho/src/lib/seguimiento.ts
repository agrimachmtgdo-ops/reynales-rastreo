/**
 * Seguimiento de camiones (Plan Maestro · F0-B): por qué no se sabe de un camión y quién lo atiende.
 * Funciones puras, sin React ni base de datos (pruebas en pruebas/seguimiento.test.ts). La situación la calcula la base
 * (seguimiento_base), la misma para la ficha, el tablero y las alarmas.
 */
export type SituacionSeguimiento = 'en_linea' | 'sin_senal' | 'sin_app' | 'sin_gps' | 'sin_cobertura' | 'manual';

export interface SeguimientoCamion {
  asignacion_id: string;
  mision_id: string;
  situacion: SituacionSeguimiento;
  inicio_viaje: string | null;
  ultima_posicion: string | null;
  ultima_comunicacion: string | null;
  ultimo_contacto: string | null;
  ultimo_contacto_resultado: string | null;
  ultima_etapa: string | null;
  ultima_noticia: string | null;
  en_bloqueo: boolean;
  excepcion_id: string | null;
  excepcion_motivo: string | null;
  excepcion_vence: string | null;
  responsable_id: string | null;
  responsable: string | null;
  proxima_verificacion: string | null;
  verificacion_vencida: boolean;
  escalado: boolean;
}

/** Excepción al seguimiento por aplicación: la pide logística y la autoriza gerencia. */
export interface ExcepcionCamion {
  id: string;
  asignacion_id: string;
  tipo: 'sin_cobertura' | 'manual';
  motivo: string;
  vence_en: string;
  estado: 'pedida' | 'autorizada' | 'rechazada' | 'retirada';
  vigente: boolean;
  pidio: string | null;
  pedida_en: string;
  resolvio: string | null;
  resuelta_en: string | null;
  respuesta: string | null;
  puede_autorizar: boolean;
}

export const TIPO_EXCEPCION = { manual: 'Seguimiento manual', sin_cobertura: 'Viaje sin cobertura' } as const;
/** Horas que puede durar cada excepción (la base acepta hasta 72 y 24). */
export const HORAS_EXCEPCION = { manual: [12, 24, 48, 72], sin_cobertura: [2, 4, 6, 12, 24] } as const;

/** Qué se lee de una excepción: una autorizada que venció ya no vale. */
export function estadoExcepcion(e: Pick<ExcepcionCamion, 'estado' | 'vence_en'>, ahora = Date.now()): string {
  const vencida = Date.parse(e.vence_en) <= ahora;
  if (e.estado === 'autorizada') return vencida ? 'Venció' : 'Autorizada';
  if (e.estado === 'pedida') return vencida ? 'Venció sin respuesta' : 'Espera autorización';
  return e.estado === 'rechazada' ? 'Rechazada' : 'Retirada';
}

/** ¿El teléfono se comunicó en las últimas 24 h? Es la verificación de la aplicación antes de la salida. */
export function aplicacionVerificada(ultimaSenal: string | null, telEstado: string | null, ahora = Date.now()): boolean {
  return [ultimaSenal, telEstado].some((t) => !!t && ahora - Date.parse(t) < 24 * 3_600_000);
}

export interface ContactoCamion {
  id: string;
  asignacion_id: string;
  contactado_en: string;
  fuente: string;
  con_quien: string | null;
  resultado: string;
  lugar: string | null;
  nota: string | null;
  proxima_verificacion: string | null;
  registrado_en: string;
  registro: string | null;
  es_mio: boolean;
  anulado_en: string | null;
  anulo: string | null;
  anulado_motivo: string | null;
}

export const SITUACION: Record<SituacionSeguimiento, { texto: string; ayuda: string }> = {
  en_linea: { texto: 'En línea', ayuda: 'El teléfono del chofer está enviando su posición.' },
  sin_senal: { texto: 'Señal perdida', ayuda: 'La aplicación funcionaba y dejó de comunicarse. Llame al chofer y registre el contacto.' },
  sin_app: { texto: 'Aplicación sin vincular', ayuda: 'El chofer nunca activó la aplicación. Envíele el código o pida seguimiento manual a gerencia.' },
  sin_gps: { texto: 'Sin primera posición', ayuda: 'La aplicación está vinculada, pero todavía no envió una posición. Pida al chofer que active la ubicación.' },
  sin_cobertura: { texto: 'Sin cobertura autorizada', ayuda: 'Gerencia autorizó este tramo sin señal. Al vencer el plazo vuelven los avisos.' },
  manual: { texto: 'Seguimiento manual', ayuda: 'No se espera señal de este camión: se sigue por llamadas y contactos registrados.' },
};

export const FUENTES_CONTACTO: Record<string, string> = {
  llamada_chofer: 'Llamada al chofer',
  whatsapp_chofer: 'WhatsApp del chofer',
  transportista: 'Transportista',
  cliente: 'Cliente',
  en_persona: 'En persona',
  otro: 'Otro (explique en la nota)',
};

export const RESULTADOS_CONTACTO: Record<string, string> = {
  en_camino: 'En camino, sin novedad',
  detenido: 'Detenido',
  con_problema: 'Con un problema (explique en la nota)',
  llego: 'Dice que llegó',
  sin_respuesta: 'No respondió',
};

/** Texto corto, sin la aclaración entre paréntesis del formulario. */
export const nombreOpcion = (opciones: Record<string, string>, clave: string) => (opciones[clave] ?? clave).replace(/ \(.*\)$/, '');

/** Horas que se ofrecen para la próxima verificación (la base acepta hasta 72). */
export const HORAS_VERIFICACION = [1, 2, 3, 4, 6, 8, 12, 24, 48] as const;

/** «4» → la hora de dentro de 4 horas en formato ISO; null si no es una opción válida. */
export function dentroDeHoras(valor: string | null, ahora = Date.now()): string | null {
  const h = Number(valor);
  return Number.isFinite(h) && h > 0 && h <= 72 ? new Date(ahora + h * 3_600_000).toISOString() : null;
}

/** ¿Hay que atender este camión? Un camión en un bloqueo registrado tiene las alarmas en pausa. */
export function pideAtencion(s: Pick<SeguimientoCamion, 'situacion' | 'en_bloqueo' | 'verificacion_vencida' | 'escalado'>): boolean {
  if (s.en_bloqueo || s.situacion === 'en_linea') return false;
  if (s.situacion === 'sin_cobertura') return false;
  return s.situacion !== 'manual' || s.verificacion_vencida || s.escalado;
}
