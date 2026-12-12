// E8 · Revisión de la plantilla de la proforma antes de enviarla (fuera de la ventana de 24 h).
// La plantilla debe tener el PDF como encabezado (HEADER con formato DOCUMENT) y dos botones de
// respuesta rápida: uno para «Acepto la proforma» y otro para «Tengo una consulta». Si falta algo,
// la función avisa y no envía. Sin dependencias de Deno: se prueba también desde el panel.

export type BotonPlantilla = { type?: string; text?: string };
export type ComponentePlantilla = { type?: string; format?: string; text?: string; buttons?: BotonPlantilla[] };

export type RevisionPlantilla =
  | { ok: true; indiceAcepto: number; indiceConsulta: number }
  | { ok: false; faltas: string[] };

const normal = (t: string | undefined) =>
  (t ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();

export function revisarPlantillaProforma(componentes: ComponentePlantilla[] | undefined): RevisionPlantilla {
  const lista = componentes ?? [];
  const faltas: string[] = [];
  const conPdf = lista.some((c) => c.type?.toUpperCase() === 'HEADER' && c.format?.toUpperCase() === 'DOCUMENT');
  if (!conPdf) faltas.push('el PDF como encabezado (documento)');
  const botones = lista.find((c) => c.type?.toUpperCase() === 'BUTTONS')?.buttons ?? [];
  // El índice cuenta todos los botones de la plantilla, como lo pide Meta al enviar.
  const rapidos = botones.map((b, i) => ({ i, tipo: b.type?.toUpperCase(), texto: normal(b.text) }))
    .filter((b) => b.tipo === 'QUICK_REPLY');
  const acepto = rapidos.find((b) => b.texto.includes('acepto'));
  const consulta = rapidos.find((b) => b.texto.includes('consulta'));
  if (!acepto) faltas.push('el botón de respuesta rápida «Acepto la proforma»');
  if (!consulta) faltas.push('el botón de respuesta rápida «Tengo una consulta»');
  if (faltas.length || !acepto || !consulta) return { ok: false, faltas };
  return { ok: true, indiceAcepto: acepto.i, indiceConsulta: consulta.i };
}

/** Parámetros de los botones: el payload «acepto» / «consulta» vuelve con la respuesta del cliente. */
export function botonesConPayload(r: { indiceAcepto: number; indiceConsulta: number }): Record<string, unknown>[] {
  return [
    { type: 'button', sub_type: 'quick_reply', index: String(r.indiceAcepto), parameters: [{ type: 'payload', payload: 'acepto' }] },
    { type: 'button', sub_type: 'quick_reply', index: String(r.indiceConsulta), parameters: [{ type: 'payload', payload: 'consulta' }] },
  ];
}

export function avisoPlantilla(nombre: string, faltas: string[]): string {
  return `No se envió: a la plantilla «${nombre}» le falta ${faltas.join(' y ')}. `
    + 'Corríjala en 360dialog (y espere la aprobación de Meta) o envíe la proforma cuando el cliente escriba (ventana de 24 h).';
}
