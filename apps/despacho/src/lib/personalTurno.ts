/**
 * J2a · Equipo y horas del turno: cálculo de horas por persona (igual que fijar_personal_turno en la base) y
 * resumen de horas-hombre. Funciones puras, para la pantalla de abrir turno y su prueba.
 */
export type Rol = 'jefe' | 'operador' | 'reemplazo' | 'apoyo';
export type Asistencia = 'presente' | 'tarde' | 'salio_antes' | 'falto' | 'extra';

export interface PersonaOpcion { id: string; nombre: string; puesto: string | null; equipo?: string | null }
export interface EquipoOpcion { id: string; nombre: string; jefe: PersonaOpcion; integrantes: PersonaOpcion[] }
export interface OpcionesPersonal {
  mi_equipo: string | null; mi_trabajador: string | null; mi_jefe_pin: string | null;
  equipos: EquipoOpcion[]; personal: PersonaOpcion[];
}

export interface FilaPersonal {
  trabajador: string; nombre: string; puesto: string | null; rol: Rol; asistencia: Asistencia;
  hora?: string | null; horas?: number | null; reemplaza_a?: string | null;
}

export const ASISTENCIA: Record<Asistencia, string> = {
  presente: 'Presente', tarde: 'Llegó tarde', salio_antes: 'Salió antes', falto: 'Faltó', extra: 'Horas extra',
};
export const ROL: Record<Rol, string> = { jefe: 'Jefe de turno', operador: 'Operador', reemplazo: 'Reemplazo', apoyo: 'Apoyo' };

const minutos = (h: string) => { const [a, b] = h.split(':').map(Number); return (a ?? 0) * 60 + (b ?? 0); };
const redondear = (n: number) => Math.round(n * 100) / 100;

/** Horas del turno (cruza la medianoche si el fin es antes del inicio o igual). */
export function duracionTurnoH(ini: string, fin: string): number {
  const d = minutos(fin) - minutos(ini);
  return redondear((d <= 0 ? d + 1440 : d) / 60);
}

/** Horas entre dos horas del reloj (cruza la medianoche). */
export function horasEntre(desde: string, hasta: string): number {
  const d = minutos(hasta) - minutos(desde);
  return redondear((d < 0 ? d + 1440 : d) / 60);
}

export const HORA_VALIDA = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Horas de una persona en el turno, o un mensaje si falta un dato o está fuera del turno. */
export function horasDe(f: Pick<FilaPersonal, 'asistencia' | 'hora' | 'horas' | 'nombre'>, ini: string, fin: string): number | string {
  const dur = duracionTurnoH(ini, fin);
  switch (f.asistencia) {
    case 'presente': return dur;
    case 'falto': return 0;
    case 'extra': {
      const h = Number(f.horas);
      if (!Number.isFinite(h) || h <= dur || h > 16) return `${f.nombre}: escriba el total de horas trabajadas (más de ${dur} y hasta 16).`;
      return redondear(h);
    }
    case 'tarde':
    case 'salio_antes': {
      if (!f.hora || !HORA_VALIDA.test(f.hora)) return `${f.nombre}: escriba la hora en que ${f.asistencia === 'tarde' ? 'llegó' : 'salió'} (HH:MM).`;
      const h = f.asistencia === 'tarde' ? horasEntre(f.hora, fin) : horasEntre(ini, f.hora);
      if (h <= 0 || h >= dur) return `${f.nombre}: la hora debe estar dentro del turno (${ini} a ${fin}).`;
      return h;
    }
  }
}

/** Filas iniciales al elegir un equipo: el jefe y sus operadores, todos presentes. */
export function filasDeEquipo(e: EquipoOpcion): FilaPersonal[] {
  return [
    { trabajador: e.jefe.id, nombre: e.jefe.nombre, puesto: e.jefe.puesto, rol: 'jefe', asistencia: 'presente' },
    ...e.integrantes.map((i): FilaPersonal => ({ trabajador: i.id, nombre: i.nombre, puesto: i.puesto, rol: 'operador', asistencia: 'presente' })),
  ];
}

export interface ResumenPersonal { hh: number; personas: number; faltas: number; reemplazos: number; atrasos: number; errores: string[] }

/** Horas-hombre previstas y lo que hay que corregir antes de abrir. */
export function resumenPersonal(filas: FilaPersonal[], ini: string, fin: string): ResumenPersonal {
  const r: ResumenPersonal = { hh: 0, personas: 0, faltas: 0, reemplazos: 0, atrasos: 0, errores: [] };
  for (const f of filas) {
    const h = horasDe(f, ini, fin);
    if (typeof h === 'string') { r.errores.push(h); continue; }
    r.hh += h;
    if (h > 0) r.personas += 1;
    if (f.asistencia === 'falto') r.faltas += 1;
    if (f.asistencia === 'tarde' || f.asistencia === 'salio_antes') r.atrasos += 1;
    if (f.rol === 'reemplazo') {
      r.reemplazos += 1;
      if (!f.reemplaza_a || !filas.some((x) => x.trabajador === f.reemplaza_a && x.asistencia === 'falto')) {
        r.errores.push(`${f.nombre}: elija a quién reemplaza (alguien marcado «Faltó»).`);
      }
    }
  }
  if (filas.length && r.personas === 0) r.errores.push('Nadie trabajó en el turno: marque al menos una persona presente.');
  r.hh = redondear(r.hh);
  return r;
}

/** Lo que se envía a fijar_personal_turno (el nombre solo sirve para los mensajes; la base lo ignora). */
export function paraEnviar(filas: FilaPersonal[]) {
  return filas.map((f) => ({
    trabajador: f.trabajador, nombre: f.nombre, rol: f.rol, asistencia: f.asistencia,
    ...(f.asistencia === 'tarde' || f.asistencia === 'salio_antes' ? { hora: f.hora } : {}),
    ...(f.asistencia === 'extra' ? { horas: f.horas } : {}),
    ...(f.rol === 'reemplazo' ? { reemplaza_a: f.reemplaza_a } : {}),
  }));
}

/** «14,5 HH» con coma decimal. */
export const hhTexto = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} HH`;
