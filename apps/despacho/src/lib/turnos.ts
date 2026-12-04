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
