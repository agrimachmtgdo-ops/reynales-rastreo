/**
 * Ficha técnica de la soya · Fase 2b: composición por tamaño del lote.
 * Con los % de grano C-1, C-2 y C-3 del control en planta se calcula a qué presentación
 * corresponde el lote (diseño «Ficha del lote - v4 composición por tamaño», aprobado por Ronald
 * el 2026-12-04). Las mismas reglas están en la base (public.clases_tamano).
 * Sin dependencias en tiempo de ejecución: lo usan la ficha del lote, el formulario y el COA.
 */
import type { Parametro } from './calidad';

export const CLASES_TAMANO = ['C-1', 'C-2', 'C-3', 'C-1:C-2', 'C-2:C-1', 'C-2:C-3'] as const;
export type ClaseTamano = (typeof CLASES_TAMANO)[number];
export type Tamano = 'C-1' | 'C-2' | 'C-3';
export const TAMANOS: Tamano[] = ['C-1', 'C-2', 'C-3'];

export interface Composicion { c1: number; c2: number; c3: number }

/** Reglas de la ficha IR-FT-001 (fase 2): primero las clases puras, después las mezclas. */
export const REGLAS: { clase: ClaseTamano; texto: string; cumple: (c: Composicion) => boolean }[] = [
  { clase: 'C-1', texto: 'Más de 80 % de grano C-1', cumple: (c) => c.c1 > 80 },
  { clase: 'C-2', texto: 'Más de 80 % de grano C-2', cumple: (c) => c.c2 > 80 },
  { clase: 'C-3', texto: 'Más de 80 % de grano C-3', cumple: (c) => c.c3 > 80 },
  { clase: 'C-1:C-2', texto: 'C-1 + C-2 de 70 % o más, con más C-1 que C-2', cumple: (c) => c.c1 + c.c2 >= 70 && c.c1 >= c.c2 },
  { clase: 'C-2:C-1', texto: 'C-1 + C-2 de 70 % o más, con más C-2 que C-1', cumple: (c) => c.c1 + c.c2 >= 70 && c.c2 > c.c1 },
  { clase: 'C-2:C-3', texto: 'C-2 + C-3 de 80 % o más, con C-3 hasta 30 %', cumple: (c) => c.c2 + c.c3 >= 80 && c.c3 <= 30 },
];

const PURAS: ClaseTamano[] = ['C-1', 'C-2', 'C-3'];

/** Clases que cumple la composición, en el orden de REGLAS. */
export function clasesQueCumple(c: Composicion): ClaseTamano[] {
  return REGLAS.filter((r) => r.cumple(c)).map((r) => r.clase);
}

/**
 * Clase que se sugiere: la pura si cumple alguna; si no, la registrada cuando cumple;
 * si no, la primera mezcla que cumple. null si no cumple ninguna.
 */
export function claseSugerida(c: Composicion, registrada?: string | null): ClaseTamano | null {
  const clases = clasesQueCumple(c);
  return clases.find((x) => PURAS.includes(x)) ?? (registrada && clases.includes(registrada as ClaseTamano) ? (registrada as ClaseTamano) : null) ?? clases[0] ?? null;
}

/** Lo que queda fuera de los tres tamaños (polvo, partidos, otros calibres). */
export const fueraDeCalibre = (c: Composicion) => Math.max(0, Math.round((100 - c.c1 - c.c2 - c.c3) * 10) / 10);
export const sumaComposicion = (c: Partial<Composicion>) => (c.c1 ?? 0) + (c.c2 ?? 0) + (c.c3 ?? 0);

/** Evalúa la composición contra la clase registrada del lote (null: el producto no tiene clase). */
export function evaluarComposicion(c: Composicion, registrada: string | null | undefined): {
  clases: ClaseTamano[]; sugerida: ClaseTamano | null; cumple: boolean | null;
} {
  const clases = clasesQueCumple(c);
  return { clases, sugerida: claseSugerida(c, registrada), cumple: registrada ? clases.includes(registrada as ClaseTamano) : null };
}

/** Los tres parámetros de composición de la plantilla (por tamaño), si la plantilla los tiene. */
export function parametrosComposicion(parametros: Pick<Parametro, 'id' | 'nombre' | 'clase_tamano'>[]): Record<Tamano, string> | null {
  const ids = Object.fromEntries(TAMANOS.map((t) => [t, parametros.find((p) => p.clase_tamano === t)?.id])) as Record<Tamano, string | undefined>;
  return TAMANOS.every((t) => ids[t]) ? (ids as Record<Tamano, string>) : null;
}

/** Composición del último control en planta que trae los tres valores. */
export function composicionDe(
  parametros: Pick<Parametro, 'id' | 'nombre' | 'clase_tamano'>[],
  analisis: { tipo: string; valores: Record<string, unknown>; creado_en: string }[],
): (Composicion & { creado_en: string }) | null {
  const ids = parametrosComposicion(parametros);
  if (!ids) return null;
  const n = (v: unknown) => (v === null || v === undefined || v === '' ? NaN : Number(v));
  const a = [...analisis]
    .filter((x) => x.tipo === 'planta')
    .sort((x, y) => y.creado_en.localeCompare(x.creado_en))
    .find((x) => TAMANOS.every((t) => Number.isFinite(n(x.valores[ids[t]]))));
  if (!a) return null;
  return { c1: n(a.valores[ids['C-1']]), c2: n(a.valores[ids['C-2']]), c3: n(a.valores[ids['C-3']]), creado_en: a.creado_en };
}

/** «Soya en grano C-1:C-2» → «C-1:C-2» (la parte después del producto base). */
export function nombreCorto(nombre: string, base: string | null | undefined): string {
  return base && nombre.toLowerCase().startsWith(base.toLowerCase()) ? nombre.slice(base.length).trim() || nombre : nombre;
}

/** Lo que imprime el certificado (COA). */
export interface ComposicionCoa { c1: number; c2: number; c3: number; fuera: number; clases: ClaseTamano[]; clase: string | null; cumple: boolean | null }

export function composicionCoa(
  parametros: Pick<Parametro, 'id' | 'nombre' | 'clase_tamano' | 'activo'>[],
  analisis: { tipo: string; valores: Record<string, unknown>; creado_en: string }[],
  clase: string | null | undefined,
): ComposicionCoa | null {
  const c = composicionDe(parametros.filter((p) => p.activo), analisis);
  if (!c) return null;
  const ev = evaluarComposicion(c, clase);
  return { c1: c.c1, c2: c.c2, c3: c.c3, fuera: fueraDeCalibre(c), clases: ev.clases, clase: clase ?? null, cumple: ev.cumple };
}

const cifra = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });
export const pct = (n: number) => `${cifra(n)} %`;
