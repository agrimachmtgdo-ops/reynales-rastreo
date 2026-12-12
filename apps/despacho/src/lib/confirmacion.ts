/**
 * C4 · Lógica del diálogo de confirmación (sin React, para probarla sola).
 * Diseño «Patrones comunes», punto 1: título con la pregunta, texto con la consecuencia, «Volver» y el botón
 * con el verbo de la acción; rojo solo si no se puede deshacer; «Motivo» obligatorio cuando la acción lo guarda.
 */
export interface OpcionesConfirmar {
  /** La pregunta: «¿Anular la proforma 140/26?». */
  titulo: string;
  /** La consecuencia: «El cliente ya no podrá firmarla. Esto no se puede deshacer.» */
  texto?: string;
  /** Verbo del botón: «Sí, anular». */
  accion: string;
  /** No se puede deshacer: el botón va en rojo. */
  peligro?: boolean;
  /** Pide un motivo obligatorio (solo donde la acción ya lo guarda en la base). */
  motivo?: { etiqueta?: string; minimo?: number; maximo?: number; placeholder?: string };
}

export type EstadoConfirmar =
  | { fase: 'cerrado' }
  | { fase: 'abierto'; opciones: OpcionesConfirmar; motivo: string; error: string | null };

export type AccionConfirmar =
  | { tipo: 'abrir'; opciones: OpcionesConfirmar }
  | { tipo: 'escribir'; motivo: string }
  | { tipo: 'cancelar' }
  | { tipo: 'confirmar' };

/** Resultado de pulsar el botón de acción: si se confirma, con el motivo escrito. */
export type Respuesta = { ok: true; motivo: string | null } | { ok: false };

export const MINIMO_MOTIVO = 5;

/** El motivo vale si tiene al menos `minimo` letras (sin contar espacios de los bordes). */
export function errorMotivo(motivo: string, o: OpcionesConfirmar): string | null {
  if (!o.motivo) return null;
  const min = o.motivo.minimo ?? MINIMO_MOTIVO;
  const t = motivo.trim();
  if (t.length < min) return t.length === 0 ? 'Escriba el motivo: es obligatorio.' : `El motivo necesita al menos ${min} letras.`;
  if (o.motivo.maximo && t.length > o.motivo.maximo) return `El motivo admite hasta ${o.motivo.maximo} letras.`;
  return null;
}

/** Paso del diálogo. Devuelve el nuevo estado y, si se cerró, la respuesta para quien lo abrió. */
export function pasoConfirmar(e: EstadoConfirmar, a: AccionConfirmar): { estado: EstadoConfirmar; respuesta?: Respuesta } {
  switch (a.tipo) {
    case 'abrir':
      return { estado: { fase: 'abierto', opciones: a.opciones, motivo: '', error: null } };
    case 'escribir':
      return e.fase === 'abierto' ? { estado: { ...e, motivo: a.motivo, error: e.error ? errorMotivo(a.motivo, e.opciones) : null } } : { estado: e };
    case 'cancelar':
      return e.fase === 'abierto' ? { estado: { fase: 'cerrado' }, respuesta: { ok: false } } : { estado: e };
    case 'confirmar': {
      if (e.fase !== 'abierto') return { estado: e };
      const error = errorMotivo(e.motivo, e.opciones);
      if (error) return { estado: { ...e, error } };
      return { estado: { fase: 'cerrado' }, respuesta: { ok: true, motivo: e.opciones.motivo ? e.motivo.trim() : null } };
    }
  }
}

/**
 * Convierte un texto antiguo de confirmación («Se anulará 140/26. No se puede deshacer. ¿Anular?») en título y
 * consecuencia: la pregunta final («¿Anular?») va de título y lo demás de texto. Si la pregunta va primero
 * («¿Quitar esta tarifa? Los pedidos no cambian.»), también funciona.
 */
export function partirPregunta(texto: string, boton?: string): { titulo: string; texto: string | null } {
  const t = texto.trim();
  const m = t.match(/¿[^¿?]*\?/g);
  if (!m || m.length === 0) return { titulo: t, texto: null };
  const pregunta = m[m.length - 1]!;
  const resto = t.replace(pregunta, ' ').replace(/\s+/g, ' ').trim();
  // «¿Continuar?» no dice qué se hace: el título toma el botón («¿Cancelar el pedido?»).
  const generica = /^¿\s*(continuar|confirmar)\s*\?$/i.test(pregunta);
  const b = limpiarBoton(boton ?? '');
  const titulo = generica && b.length > 1 ? `¿${b}?` : pregunta;
  return { titulo, texto: resto || null };
}

/** «No se puede deshacer» en el texto, o un botón rojo: la acción es irreversible y el botón va en rojo. */
export function esIrreversible(texto: string, claseBoton = ''): boolean {
  return /no se puede deshacer|no se podr[áa]/i.test(texto) || /\bpeligro\b/.test(claseBoton);
}

/** Texto del botón sin signos al inicio ni paréntesis: «+ Generar pedido» → «Generar pedido». */
export function limpiarBoton(boton: string): string {
  return boton.trim().replace(/^[×✕]$/, 'Quitar')
    .replace(/\s*\([^)]*\)/g, '')
    .replace(/^[^\p{L}\p{N}]+/u, '')
    .trim();
}

/**
 * Verbo del botón a partir del botón que abrió el diálogo: «Anular 140/26» → «Sí, anular 140/26».
 * Se quitan los signos del inicio («+ Generar pedido» → «Sí, generar pedido») y lo que va entre paréntesis
 * («Borrar su PIN (si lo olvidó)» → «Sí, borrar su PIN»). Si el botón no es un verbo («Descartada», «No interesa»),
 * quien lo usa pasa la acción explícita (FormularioAccion: accionConfirmar).
 */
export function verboAccion(boton: string): string {
  const b = limpiarBoton(boton);
  if (!b) return 'Sí, continuar';
  return `Sí, ${b.charAt(0).toLowerCase()}${b.slice(1)}`;
}
