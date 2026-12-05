/** W5a · nombre del archivo del contrato y huella abreviada (sin dependencias, para las pruebas). */

/** «Contrato 140-2026.pdf». */
export const nombreArchivoContrato = (numero: string) => `Contrato ${numero.replace('/', '-')}.pdf`;

/** Huella en grupos de 4 para leerla en voz alta: «8F3A 21C9 7B04». */
export const huellaCorta = (h: string, grupos = 3) => (h.toUpperCase().match(/.{4}/g) ?? []).slice(0, grupos).join(' ');
