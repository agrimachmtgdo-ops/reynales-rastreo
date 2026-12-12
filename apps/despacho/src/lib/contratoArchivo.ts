/** W5a · nombre del archivo del contrato y huella abreviada (sin dependencias, para las pruebas). */

/** «Contrato 140-2026.pdf». */
export const nombreArchivoContrato = (numero: string) => `Contrato ${numero.replace('/', '-')}.pdf`;

/** Huella en grupos de 4 para leerla en voz alta: «8F3A 21C9 7B04». */
export const huellaCorta = (h: string, grupos = 3) => (h.toUpperCase().match(/.{4}/g) ?? []).slice(0, grupos).join(' ');

/**
 * E2 · Quién firma por el comprador, para su bloque de firma: quien firmó o, si todavía no firmó, el contacto
 * («puede firmar») al que se envió el último enlace. Sin ninguno de los dos, null (queda la línea en blanco).
 */
export function firmanteComprador(
  contrato: { firma_cliente_en?: string | null; firma_cliente_nombre?: string | null; firma_cliente_cargo?: string | null },
  eventos: { tipo: string; detalle: Record<string, unknown> }[],
): { nombre: string; cargo: string | null } | null {
  if (contrato.firma_cliente_en && contrato.firma_cliente_nombre) {
    return { nombre: contrato.firma_cliente_nombre, cargo: contrato.firma_cliente_cargo ?? null };
  }
  const enviado = eventos.filter((e) => e.tipo === 'enviado').at(-1);
  const nombre = typeof enviado?.detalle?.contacto === 'string' ? enviado.detalle.contacto : '';
  if (!nombre) return null;
  const cargo = typeof enviado?.detalle?.cargo === 'string' && enviado.detalle.cargo.trim() ? enviado.detalle.cargo.trim() : null;
  return { nombre, cargo };
}

/** E2 · «Ana Pérez · GERENTE GENERAL · EL COMPRADOR». */
export const lineaFirmante = (f: { nombre: string; cargo: string | null }) =>
  `${f.nombre}${f.cargo ? ` · ${f.cargo.toUpperCase()}` : ''} · EL COMPRADOR`;
