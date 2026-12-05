// Lector de la página «Tipo de cambio oficial del dólar estadounidense» del BCB.
// Sin dependencias de Deno: se prueba con Node (lector.test.ts).
//
// La página (comprobada el 2026-12-04) trae, en HTML normal:
//   «Última cotización» · «Bs 12,07/$us»
//   «FECHA DE CORTE: JUEVES 3 DE DICIEMBRE DE 2026» · «VIGENCIA: VIERNES 4 DE DICIEMBRE DE 2026»
//   y la serie diaria «sábado 27 de junio de 2026  9,73» … un valor por día del calendario.

export const URL_TCO = 'https://www.bcb.gob.bo/bcb_tco_publico_ultima_cotizacion.php';

export interface Dia { fecha: string; valor: number }
export interface Lectura { valor: number; vigencia: string; corte: string | null; dias: Dia[] }

const MESES: Record<string, number> = {
  enero: 1, febrero: 2, marzo: 3, abril: 4, mayo: 5, junio: 6, julio: 7, agosto: 8,
  septiembre: 9, setiembre: 9, octubre: 10, noviembre: 11, diciembre: 12,
};
const LETRAS = 'A-Za-zÁÉÍÓÚáéíóúÑñ';

export function textoPlano(html: string): string {
  return html
    .replace(/<(script|style)[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/gi, ' ').replace(/&amp;/gi, '&').replace(/&#36;|&dollar;/gi, '$')
    .replace(/&aacute;/gi, 'á').replace(/&eacute;/gi, 'é').replace(/&iacute;/gi, 'í').replace(/&oacute;/gi, 'ó').replace(/&uacute;/gi, 'ú')
    .replace(/\s+/g, ' ')
    .trim();
}

/** «12,07» o «12.07» → 12.07. */
export function numero(t: string): number {
  return Number(t.replace(',', '.'));
}

function fecha(dia: string, mes: string, anio: string): string | null {
  const m = MESES[mes.toLowerCase()];
  const d = Number(dia);
  const a = Number(anio);
  if (!m || !d || d > 31 || a < 2020 || a > 2100) return null;
  const f = new Date(Date.UTC(a, m - 1, d));
  if (f.getUTCMonth() !== m - 1) return null; // 31 de junio, etc.
  return f.toISOString().slice(0, 10);
}

function fechaRotulada(t: string, rotulo: string): string | null {
  const r = new RegExp(`${rotulo}:?\\s*[${LETRAS}]+,?\\s+(\\d{1,2})\\s+DE\\s+([${LETRAS}]+)\\s+DE\\s+(\\d{4})`, 'i');
  const m = t.match(r);
  return m ? fecha(m[1], m[2], m[3]) : null;
}

/** Lee la página. Lanza un error con un mensaje claro si no la entiende. */
export function leerPagina(html: string): Lectura {
  const t = textoPlano(html);
  const mValor = t.match(/[ÚU]ltima cotizaci[óo]n\s*Bs\.?\s*([0-9]+[.,][0-9]+)\s*\/\s*\$\s*us/i)
    ?? t.match(/Bs\.?\s*([0-9]+[.,][0-9]+)\s*\/\s*\$\s*us/i);
  if (!mValor) throw new Error('No se encontró «Bs …/$us» en la página del BCB (¿cambió el formato?).');
  const valor = numero(mValor[1]);
  const vigencia = fechaRotulada(t, 'VIGENCIA');
  if (!vigencia) throw new Error('No se encontró la fecha de VIGENCIA en la página del BCB.');
  const corte = fechaRotulada(t, 'FECHA DE CORTE');

  const dias = new Map<string, number>();
  const filas = new RegExp(
    `(?:lunes|martes|mi[ée]rcoles|jueves|viernes|s[áa]bado|domingo),?\\s+(\\d{1,2})\\s+de\\s+([${LETRAS}]+)\\s+de\\s+(\\d{4})\\s+([0-9]+,[0-9]+)`,
    'gi',
  );
  for (const m of t.matchAll(filas)) {
    const f = fecha(m[1], m[2], m[3]);
    if (f) dias.set(f, numero(m[4]));
  }
  // El valor principal siempre entra (aunque la serie no se haya leído).
  const enSerie = dias.get(vigencia);
  if (enSerie != null && Math.abs(enSerie - valor) > 0.00001) {
    throw new Error(`La página se contradice: «Última cotización» ${valor} y la serie ${enSerie} para ${vigencia}.`);
  }
  dias.set(vigencia, valor);

  if (!(valor >= 1 && valor <= 50)) throw new Error(`Valor fuera de rango: ${valor}.`);
  return {
    valor,
    vigencia,
    corte,
    dias: [...dias.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([f, v]) => ({ fecha: f, valor: v })),
  };
}

/** Decodifica en UTF-8 y, si sale mal, en Windows-1252. */
export function decodificar(bytes: Uint8Array): string {
  const utf = new TextDecoder('utf-8').decode(bytes);
  return utf.includes('�') ? new TextDecoder('windows-1252').decode(bytes) : utf;
}
