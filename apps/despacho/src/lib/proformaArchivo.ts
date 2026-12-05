/** W4a · nombre del archivo PDF de la proforma: «Proforma-138-26.pdf», «Proforma-138-26-v2.pdf». */
export function nombreArchivoProforma(c: { numero: number | null; anio: number | null; version: number }): string {
  if (c.numero == null || c.anio == null) return 'Proforma-borrador.pdf';
  const base = `Proforma-${String(c.numero).padStart(3, '0')}-${String(c.anio % 100).padStart(2, '0')}`;
  return `${base}${c.version > 1 ? `-v${c.version}` : ''}.pdf`;
}

