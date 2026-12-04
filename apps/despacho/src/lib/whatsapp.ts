/** Bandeja de WhatsApp comercial (W2b): textos y formatos compartidos. */

export type TipoContacto = 'cliente' | 'prospecto' | 'proveedor' | 'interno' | 'otro';
export const TIPOS_CONTACTO: { id: TipoContacto; nombre: string }[] = [
  { id: 'cliente', nombre: 'Cliente' },
  { id: 'prospecto', nombre: 'Prospecto' },
  { id: 'proveedor', nombre: 'Proveedor' },
  { id: 'interno', nombre: 'Interno' },
  { id: 'otro', nombre: 'Otro' },
];
export const nombreTipo = (t: string | null) => TIPOS_CONTACTO.find((x) => x.id === t)?.nombre ?? 'Sin clasificar';
/** Sin clasificar, cliente y prospecto cuentan para la meta (igual que wa_cuenta_meta en la base). */
export const cuentaMeta = (t: string | null) => t == null || t === 'cliente' || t === 'prospecto';

export type Filtro = 'sin' | 'mias' | 'sinasignar' | 'todas' | 'archivo';
export const FILTROS: Filtro[] = ['sin', 'mias', 'sinasignar', 'todas', 'archivo'];

/** «+591 633 65043» o «+51 944 532 710»: legible, con el código de país. */
export function telefonoLegible(tel: string | null): string {
  if (!tel) return 'Número oculto';
  if (tel.startsWith('591') && tel.length === 11) return `+591 ${tel.slice(3, 6)} ${tel.slice(6)}`;
  if (tel.startsWith('51') && tel.length === 11) return `+51 ${tel.slice(2, 5)} ${tel.slice(5, 8)} ${tel.slice(8)}`;
  return `+${tel}`;
}
export function paisDe(tel: string | null): string | null {
  if (!tel) return null;
  if (tel.startsWith('591')) return 'Bolivia';
  if (tel.startsWith('51')) return 'Perú';
  if (tel.startsWith('56')) return 'Chile';
  if (tel.startsWith('55')) return 'Brasil';
  if (tel.startsWith('54')) return 'Argentina';
  if (tel.startsWith('595')) return 'Paraguay';
  return null;
}

export function iniciales(nombre: string | null, tel: string | null): string {
  const limpio = (nombre ?? '').replace(/[^\p{L}\s]/gu, ' ').trim();
  if (limpio) {
    const p = limpio.split(/\s+/);
    return ((p[0]?.[0] ?? '') + (p[1]?.[0] ?? '')).toUpperCase();
  }
  return tel ? `+${tel.startsWith('591') ? '591' : tel.slice(0, 2)}` : '?';
}

/** «34 min», «2 h 05 min». */
export function minutosLegibles(min: number): string {
  const m = Math.max(0, Math.floor(min));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')} min`;
}

const ZONA = 'America/La_Paz';
export const horaLaPaz = (iso: string) =>
  new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso));
export const fechaLaPaz = (iso: string) => new Intl.DateTimeFormat('en-CA', { timeZone: ZONA }).format(new Date(iso));
/** Hora si es de hoy; si no, «lun 7» o «7/11». */
export function momentoCorto(iso: string, hoy: string): string {
  const f = fechaLaPaz(iso);
  if (f === hoy) return horaLaPaz(iso);
  const d = new Date(iso);
  const dias = (Date.parse(hoy) - Date.parse(f)) / 86400000;
  if (dias < 7) return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, weekday: 'short', day: 'numeric' }).format(d);
  return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, day: 'numeric', month: 'numeric' }).format(d);
}
export function diaLegible(iso: string, hoy: string): string {
  const f = fechaLaPaz(iso);
  if (f === hoy) return 'Hoy';
  const dias = Math.round((Date.parse(hoy) - Date.parse(f)) / 86400000);
  if (dias === 1) return 'Ayer';
  return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, weekday: 'long', day: 'numeric', month: 'long' }).format(new Date(iso));
}

/** Texto corto de un mensaje para la lista. */
export function resumenMensaje(m: { direccion: string; tipo: string; texto: string | null; nombre_archivo: string | null; estado?: string | null }): string {
  const marca = m.direccion === 'saliente' ? `${m.estado === 'leido' ? '✓✓' : m.estado === 'entregado' ? '✓✓' : m.estado === 'fallido' ? '⚠' : '✓'} Usted: ` : '';
  if (m.texto) return marca + m.texto;
  const adj: Record<string, string> = { image: 'Foto', document: 'Documento', audio: 'Audio', video: 'Video', sticker: 'Sticker', location: 'Ubicación', contacts: 'Contacto' };
  return marca + (m.nombre_archivo ? `Adjunto: ${m.nombre_archivo}` : adj[m.tipo] ?? 'Mensaje');
}

export const ETIQUETA_ADJUNTO: Record<string, string> = {
  image: 'Foto', document: 'Documento', audio: 'Audio', video: 'Video', sticker: 'Sticker',
};
export function tamanoLegible(bytes: number | null): string {
  if (bytes == null) return '';
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1).replace('.', ',')} MB`;
}
