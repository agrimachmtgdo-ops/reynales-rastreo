/**
 * Corregir un renglón mal emitido para uso operativo, sin tocar la factura. Lo que dice el documento, lo que leyó el programa y lo corregido se guardan
 * por separado. Solo una corrección autorizada cambia los informes, y nunca equivale a regularizar la factura ante el SIN. Los mismos pasos están en la base.
 */
export type EstadoCorreccion = 'detectada' | 'por_revisar' | 'por_autorizar' | 'aprobada' | 'rechazada' | 'regularizacion_pendiente' | 'regularizada';
export const CORRECCION: Record<EstadoCorreccion, string> = { detectada: 'Detectada', por_revisar: 'Pendiente de revisión', por_autorizar: 'Pendiente de autorización', aprobada: 'Corrección operativa aprobada', rechazada: 'Rechazada', regularizacion_pendiente: 'Regularización fiscal pendiente', regularizada: 'Regularización fiscal completada' };
export interface Paso { estado: EstadoCorreccion; quien: string; cuando: string; nota: string }
export interface DatoRenglon { descripcion: string; cantidad: number | null; unidad: string; precio: number | null; importe: number | null; kilos: number | null }
/** cuf y renglon dicen de qué es. fiscal: lo que se ve en el documento. leido: lo que sacó el programa. kilos: los correctos, de todo el renglón. */
export interface Correccion { cuf: string; renglon: number; fiscal: DatoRenglon; leido: DatoRenglon; kilos: number; motivo: string; respaldo: string; pasos: Paso[] }

const SIGUE: Record<EstadoCorreccion, EstadoCorreccion[]> = { detectada: ['por_revisar', 'por_autorizar', 'rechazada'], por_revisar: ['por_autorizar', 'rechazada'], por_autorizar: ['aprobada', 'rechazada'], aprobada: ['regularizacion_pendiente', 'regularizada'], regularizacion_pendiente: ['regularizada'], regularizada: [], rechazada: [] };
export const pasosDe = (e: EstadoCorreccion): EstadoCorreccion[] => SIGUE[e];
export const estadoDeCorreccion = (c: Correccion): EstadoCorreccion => c.pasos.at(-1)!.estado;
/** Autorizada: desde ahí vale para los informes internos, esté o no regularizada la factura. */
export const enUso = (c: Correccion): boolean => ['aprobada', 'regularizacion_pendiente', 'regularizada'].includes(estadoDeCorreccion(c));
export function pedir(x: Omit<Correccion, 'pasos'>, quien: string, cuando: string): Correccion {
  if (!(x.kilos > 0)) throw new Error('Escriba los kilos correctos de todo el renglón.'); if (x.motivo.trim().length < 10) throw new Error('Explique qué se escribió mal en la factura.'); if (x.respaldo.trim().length < 5) throw new Error('Escriba qué documento respalda los kilos correctos.'); if (!quien.trim()) throw new Error('Escriba quién la solicita.');
  return { ...x, pasos: [{ estado: 'por_revisar', quien: quien.trim(), cuando, nota: '' }] };
}
/** Devuelve otra corrección con un paso más: el historial no se reescribe. */
export function pasar(c: Correccion, estado: EstadoCorreccion, quien: string, cuando: string, nota = ''): Correccion {
  if (!SIGUE[estadoDeCorreccion(c)].includes(estado)) throw new Error('La corrección no puede pasar de ese estado al que pidió.'); if (!quien.trim()) throw new Error('Escriba quién da este paso.'); if ((estado === 'rechazada' || estado === 'regularizada') && nota.trim().length < 5) throw new Error(estado === 'rechazada' ? 'Escriba por qué se rechaza.' : 'Escriba con qué documento se regularizó.');
  return { ...c, pasos: [...c.pasos, { estado, quien: quien.trim(), cuando, nota: nota.trim() }] };
}
/** La que rige un renglón: la última que no se rechazó. */
export const correccionDe = (cs: Correccion[], cuf: string, renglon: number): Correccion | null => cs.filter((c) => c.cuf === cuf && c.renglon === renglon && estadoDeCorreccion(c) !== 'rechazada').at(-1) ?? null;
