/**
 * Centro de alarmas (E1–E2): tipos y textos compartidos por «Pendientes» y la campana.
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
  escalada_en: string | null;
  nivel_origen: NivelAlarma | null;
}

export const CAMPOS_ALARMA =
  'id, tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, estado, desde, creada_en, tomada_por, tomada_en, tomada_nombre, pospuesta_hasta, resuelta_en, resuelta_como, escalada_en, nivel_origen';

export const NIVELES: { id: NivelAlarma; titulo: string; ayuda: string }[] = [
  { id: 'urgente', titulo: 'Urgente', ayuda: 'Suena a cualquier hora' },
  { id: 'decidir', titulo: 'Por decidir', ayuda: 'Solo gerencia o administración' },
  { id: 'escalada', titulo: 'Escaladas', ayuda: 'Su equipo no las atendió a tiempo' },
];

/**
 * Definición única de «espera a gerencia»: abierta (nadie la tomó ni la pospuso) y de un nivel que pide a gerencia.
 * La usan el contador de la cabecera, las tarjetas, las pestañas y la lista de «Pendientes», para que digan lo mismo.
 */
export const NIVELES_GERENCIA: NivelAlarma[] = ['urgente', 'decidir', 'escalada'];
export const esperaGerencia = (a: Pick<Alarma, 'estado' | 'nivel'>) => a.estado === 'abierta' && NIVELES_GERENCIA.includes(a.nivel);

/** Grupos de «Pendientes» (vistas y tarjetas), siempre sobre la misma lista. */
export function agruparAlarmas(vivas: Alarma[]): {
  abiertas: Alarma[]; enAtencion: Alarma[]; pospuestas: Alarma[]; deResumen: Alarma[]; porNivel: Record<string, number>; atencionPorNivel: Record<string, number>;
} {
  const abiertas = vivas.filter(esperaGerencia);
  const enAtencion = vivas.filter((a) => a.estado === 'en_atencion' && a.nivel !== 'resumen');
  const contar = (lista: Alarma[]) => Object.fromEntries(NIVELES_GERENCIA.map((n) => [n, lista.filter((a) => a.nivel === n).length]));
  return {
    abiertas, enAtencion,
    pospuestas: vivas.filter((a) => a.estado === 'pospuesta' && a.nivel !== 'resumen'),
    deResumen: vivas.filter((a) => a.nivel === 'resumen'),
    porNivel: contar(abiertas), atencionPorNivel: contar(enAtencion),
  };
}

export const AREAS: Record<string, string> = {
  misiones: 'Logística', comercial: 'Comercial', precios: 'Comercial', almacen: 'Almacén',
  produccion: 'Producción', administracion: 'Administración',
};

/** Nombre de cada nivel para las reglas (Catálogos → Alarmas). */
export const NOMBRE_NIVEL: Record<NivelAlarma, string> = {
  urgente: 'Urgente', decidir: 'Por decidir', escalada: 'Escalada', resumen: 'Resumen',
};

/** «2 h», «30 min», «1 h 30 min» (plazos en minutos laborales). */
export function plazoTexto(min: number | null): string {
  if (min == null) return 'Sin escalada';
  const h = Math.floor(min / 60);
  const m = min % 60;
  return h === 0 ? `${m} min` : m === 0 ? `${h} h` : `${h} h ${m} min`;
}

/** Resumen diario guardado (alarma_resumenes.datos). */
export interface ResumenDiario {
  abiertas: { urgente: number; decidir: number; escalada: number; resumen: number };
  ayer: { creadas: number; resueltas: number; escaladas: number; urgentes: number };
  tipos: { tipo: string; nombre: string; area: string; cantidad: number; escaladas: number; desde: string; ejemplos: { titulo: string; enlace: string | null }[] }[];
}

/** Tipos que se resuelven aquí mismo con un botón (el resto, en su pantalla). */
export const ACCION_DIRECTA: Record<string, string> = {
  cotizacion_bajo_piso: 'Autorizar',
  precio_propuesta: 'Aprobar',
};

/** Tipos de cierre manual: se marcan vistos desde «Pendientes». */
export const CIERRE_MANUAL = new Set(['recepcion_rechazada', 'liberado_sin_inspeccion']);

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
