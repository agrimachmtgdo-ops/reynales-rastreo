/** Abre en el navegador el archivo de ventas del SIN y lo deja en filas y celdas. No lo guarda ni lo envía. */
import { separarTexto, type Celda } from './reporte.ts';

export interface Abierto { filas: Celda[][]; archivo: Record<string, string | number> }
export async function abrirReporte(f: File, excel: (f: File) => Promise<{ hojas: number; filas: Celda[][] }>): Promise<Abierto> {
  const b = new Uint8Array(await f.arrayBuffer()); if (!b.length) throw new Error('El archivo está vacío.');
  if (b[0] === 0x50 && b[1] === 0x4b) {
    const x = await excel(f).catch(() => null); if (!x) throw new Error('No se pudo abrir como Excel. Si es un archivo comprimido (.zip), extraiga primero lo que lleva dentro.');
    return { filas: x.filas, archivo: { formato: 'Excel (.xlsx)', hojas: x.hojas } };
  }
  if (b[0] === 0xd0 || b[0] === 0x3c || b[0] === 0x25) throw new Error('Ese formato no se puede leer aquí. Ábralo en Excel y use «Guardar como», Libro de Excel (.xlsx).');
  let t: string; let codificacion = 'UTF-8'; try { t = new TextDecoder('utf-8', { fatal: true }).decode(b); } catch { t = new TextDecoder('windows-1252').decode(b); codificacion = 'Windows-1252'; }
  const { separador, filas } = separarTexto(t); return { filas, archivo: { formato: 'texto', separador, letras: codificacion } };
}
