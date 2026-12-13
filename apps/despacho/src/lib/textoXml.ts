// Sin dependencias del servidor (lo prueba pruebas/acopioReportes.test.ts); lo usa lib/xlsx.ts.

/**
 * Texto para el XML del libro: escapa & < > " y quita lo que XML 1.0 no admite (Excel no abre el archivo si lo trae):
 * caracteres de control salvo tabulador y saltos de línea, U+FFFE, U+FFFF y mitades sueltas de pares sustitutos.
 */
export const escaparXml = (s: string) =>
  s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!)
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g, '');
