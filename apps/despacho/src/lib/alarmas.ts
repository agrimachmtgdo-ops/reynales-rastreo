/**
 * Centro de alarmas (E1): tipos y textos compartidos por «Pendientes» y la campana.
 * Las alarmas nacen y se cierran solas en la base (alarmas_sincronizar, cada minuto).
 */
export type NivelAlarma = 'urgente' | 'decidir' | 'escalada' | 'resumen';
export type EstadoAlarma = 'abierta' | 'en_atencion' | 'pospuesta' | 'resuelta';

export interface Alarma {
  id: string;
  tipo: string;
  ref_id: string;
  nivel: NivelAlarma;
  area: string;
  titulo: string;
  detalle: string | null;
  quien: string | null;
  enlace: string | null;
  estado: EstadoAlarma;
  desde: string;
  creada_en: string;
  tomada_por: string | null;
  tomada_en: string | null;
  tomada_nombre: string | null;
  pospuesta_hasta: string | null;
  resuelta_en: string | null;
  resuelta_como: string | null;
}

export const CAMPOS_ALARMA =
  'id, tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, estado, desde, creada_en, tomada_por, tomada_en, tomada_nombre, pospuesta_hasta, resuelta_en, resuelta_como';

export const NIVELES: { id: NivelAlarma; titulo: string; ayuda: string }[] = [
  { id: 'urgente', titulo: 'Urgente', ayuda: 'Suena a cualquier hora' },
  { id: 'decidir', titulo: 'Por decidir', ayuda: 'Solo gerencia o administración' },
  { id: 'escalada', titulo: 'Escaladas', ayuda: 'Su equipo no las atendió a tiempo' },
];

export const AREAS: Record<string, string> = {
  misiones: 'Logística', comercial: 'Comercial', precios: 'Comercial', almacen: 'Almacén',
  produccion: 'Producción', administracion: 'Administración',
};

/** Tipos que se resuelven aquí mismo con un botón (el resto, en su pantalla). */
export const ACCION_DIRECTA: Record<string, string> = {
  cotizacion_bajo_piso: 'Autorizar',
  precio_propuesta: 'Aprobar',
};

/** Tipos de cierre manual: se marcan vistos desde «Pendientes». */
export const CIERRE_MANUAL = new Set(['recepcion_rechazada']);

/** «hace 6 min», «hace 2 h 35 min», «hace 3 días». */
export function hace(fecha: string, ahora = Date.now()): string {
  const min = Math.max(0, Math.floor((ahora - new Date(fecha).getTime()) / 60_000));
  if (min < 1) return 'ahora';
  if (min < 60) return `hace ${min} min`;
  const h = Math.floor(min / 60);
  if (h < 48) return `hace ${h} h${min % 60 ? ` ${String(min % 60).padStart(2, '0')} min` : ''}`;
  return `hace ${Math.floor(h / 24)} días`;
}

/** Hora de La Paz (HH:MM). */
export function horaLaPaz(fecha: string): string {
  return new Date(fecha).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' });
}

/** Orden dentro de cada nivel: lo que más espera, primero. */
export function ordenar(lista: Alarma[]): Alarma[] {
  return [...lista].sort((a, b) => new Date(a.desde).getTime() - new Date(b.desde).getTime());
}
