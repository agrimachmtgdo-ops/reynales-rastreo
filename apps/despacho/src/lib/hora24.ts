/** Hora de 24 horas escrita a mano. El control del navegador muestra «p. m.» según el idioma del equipo, también en español de Bolivia. */
export const HORA_24 = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Mientras se escribe: solo cifras y los dos puntos puestos solos. «0840» queda «08:40». */
export function alEscribirHora(texto: string): string {
  const t = texto.replace(/[^\d:]/g, '');
  if (t.includes(':')) { const [h = '', m = ''] = t.split(':'); return `${h.slice(0, 2)}:${m.slice(0, 2)}`; }
  return t.length > 2 ? `${t.slice(0, 2)}:${t.slice(2, 4)}` : t;
}

/** Al salir del campo: «7:05» y «705» quedan «07:05». Lo que no es una hora queda como se escribió, para corregirlo. */
export function alSalirHora(texto: string): string {
  if (HORA_24.test(texto)) return texto;
  const partes = /^(\d{1,2}):(\d{2})$/.exec(texto);
  const cifras = texto.replace(/\D/g, '');
  const h = partes && Number(partes[1]) < 24 ? `${partes[1]!.padStart(2, '0')}:${partes[2]}` : cifras.length === 3 ? `0${cifras[0]}:${cifras.slice(1)}` : texto;
  return HORA_24.test(h) ? h : texto;
}

/** «2026-12-30T19:05» en sus dos partes, y al revés: sin las dos completas no hay momento. */
export const partirMomento = (v: string): [string, string] => { const [f = '', h = ''] = v.split('T'); return [f, h.slice(0, 5)]; };
export const unirMomento = (fecha: string, hora: string): string => (/^\d{4}-\d{2}-\d{2}$/.test(fecha) && HORA_24.test(hora) ? `${fecha}T${hora}` : '');
