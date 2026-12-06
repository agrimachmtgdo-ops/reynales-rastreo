/** Tareas de seguimiento comercial (W3c). */

export const ZONA_TAREAS = 'America/La_Paz';
/** La Paz no cambia de hora en el año: siempre UTC−4. */
export const DESFASE_LA_PAZ = '-04:00';
/** El aviso del panel solo trae tareas vencidas en las últimas 12 horas (las más viejas quedan en «Vencidas»). */
export const HORAS_AVISO = 12;

export type Tarea = {
  id: string;
  titulo: string;
  detalle: string | null;
  vence_en: string;
  responsable_id: string;
  prospecto_id: string | null;
  cliente_id: string | null;
  cotizacion_id: string | null;
  conversacion_id: string | null;
  origen: 'manual' | 'cotizacion' | 'sistema';
  estado: 'pendiente' | 'hecha' | 'cancelada';
  resultado: string | null;
  hecha_en: string | null;
  avisada_en: string | null;
  /** Corrección 2: la cerró el sistema (pedido generado, cotización aprobada/perdida). */
  cerrada_sola?: boolean;
};

export const COLUMNAS_TAREA =
  'id, titulo, detalle, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id, conversacion_id, origen, estado, resultado, hecha_en, avisada_en, cerrada_sola';

/** Día en La Paz (AAAA-MM-DD). */
export const diaLaPaz = (fecha: Date | string) => new Date(fecha).toLocaleDateString('en-CA', { timeZone: ZONA_TAREAS });
export const horaLaPaz = (iso: string) =>
  new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: ZONA_TAREAS }).format(new Date(iso));
export const fechaCortaTarea = (iso: string) =>
  new Intl.DateTimeFormat('es-BO', { weekday: 'short', day: 'numeric', month: 'short', timeZone: ZONA_TAREAS }).format(new Date(iso)).replace(/\./g, '');

/** «15:00», «mañana 09:00», «vie 12 dic 10:00» según el día. */
export function cuandoTarea(iso: string, ahora = new Date()): string {
  const d = diaLaPaz(iso);
  const hoy = diaLaPaz(ahora);
  const manana = diaLaPaz(new Date(ahora.getTime() + 86_400_000));
  const ayer = diaLaPaz(new Date(ahora.getTime() - 86_400_000));
  if (d === hoy) return horaLaPaz(iso);
  if (d === manana) return `mañana ${horaLaPaz(iso)}`;
  if (d === ayer) return `ayer ${horaLaPaz(iso)}`;
  return `${fechaCortaTarea(iso)} ${horaLaPaz(iso)}`;
}

/** «2026-12-05T15:00» (valor de un campo datetime-local) en hora de La Paz → ISO con zona. */
export function deCampoLocal(valor: string | null): string | null {
  if (!valor || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(valor)) return null;
  return `${valor}:00${DESFASE_LA_PAZ}`;
}

/** ISO → valor para un campo datetime-local en hora de La Paz. */
export function aCampoLocal(fecha: Date): string {
  const p = new Intl.DateTimeFormat('en-CA', {
    year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: ZONA_TAREAS,
  }).formatToParts(fecha);
  const v = (t: string) => p.find((x) => x.type === t)?.value ?? '00';
  return `${v('year')}-${v('month')}-${v('day')}T${v('hour') === '24' ? '00' : v('hour')}:${v('minute')}`;
}

/** Atajos de fecha («Mañana», «En 3 días», «Próxima semana») a las 9:00 de La Paz. */
export function atajoFecha(atajo: 'hora' | 'manana' | 'tres' | 'semana', ahora = new Date()): string {
  if (atajo === 'hora') return aCampoLocal(new Date(ahora.getTime() + 3_600_000));
  const dias = atajo === 'manana' ? 1 : atajo === 'tres' ? 3 : 7;
  const dia = diaLaPaz(new Date(ahora.getTime() + dias * 86_400_000));
  return `${dia}T09:00`;
}
