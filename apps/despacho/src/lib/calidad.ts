/** Calidad del lote (Almacén, Fase B2): plantillas, rojo fenol y análisis. Funciones puras. */

export type ResultadoRojoFenol = 'adecuado' | 'revisar' | 'crudo';
export const RESULTADOS_ROJO_FENOL: { id: ResultadoRojoFenol; nombre: string; clase: string; ayuda: string }[] = [
  { id: 'adecuado', nombre: 'Adecuado', clase: 'ok', ayuda: 'Pocos puntos rojos aislados a los 5 minutos.' },
  { id: 'revisar', nombre: 'Revisar', clase: 'alerta', ayuda: 'Ningún punto rojo: posible sobrecocción. Lo confirma el laboratorio.' },
  { id: 'crudo', nombre: 'Crudo', clase: 'pendiente', ayuda: 'Muchos puntos rojos antes de 1 minuto. Retiene el lote.' },
];
export const nombreRojoFenol = (r: string) => RESULTADOS_ROJO_FENOL.find((x) => x.id === r)?.nombre ?? r;
export const claseRojoFenol = (r: string) => RESULTADOS_ROJO_FENOL.find((x) => x.id === r)?.clase ?? 'gris';

export type Momento = 'planta' | 'laboratorio';
export const NOMBRE_MOMENTO: Record<Momento, string> = { planta: 'Control en planta', laboratorio: 'Laboratorio' };

export interface Parametro {
  id: string;
  producto_id: string;
  momento: Momento;
  nombre: string;
  unidad: string | null;
  tipo: 'numero' | 'si_no';
  minimo: number | null;
  maximo: number | null;
  aceptado: boolean | null;
  referencia: string | null;
  obligatorio: boolean;
  retiene: boolean;
  orden: number;
  activo: boolean;
  /** Fase 2b: % de grano de ese tamaño (C-1, C-2 o C-3); define la clase del lote. */
  clase_tamano?: 'C-1' | 'C-2' | 'C-3' | null;
}

const num = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 3 });

/** «0,05 a 0,20 ΔpH», «máx. 13 %», «Sí/No: debe ser No», o la referencia escrita. */
export function textoLimite(p: Pick<Parametro, 'tipo' | 'minimo' | 'maximo' | 'aceptado' | 'unidad' | 'referencia'>): string {
  const u = p.unidad ? ` ${p.unidad}` : '';
  let limite = '';
  if (p.tipo === 'si_no') limite = p.aceptado == null ? '' : `debe ser ${p.aceptado ? 'Sí' : 'No'}`;
  else if (p.minimo != null && p.maximo != null) limite = `${num(p.minimo)} a ${num(p.maximo)}${u}`;
  else if (p.maximo != null) limite = `máx. ${num(p.maximo)}${u}`;
  else if (p.minimo != null) limite = `mín. ${num(p.minimo)}${u}`;
  if (limite && p.referencia) return `${limite} · ${p.referencia}`;
  return limite || p.referencia || 'Informativo';
}

/** Lee «11,2» o «11.2»; null si está vacío; NaN si no es número. */
export function leerValor(texto: string): number | null {
  const t = texto.trim();
  if (!t) return null;
  return Number(t.replace(',', '.'));
}

/** ¿El valor sale del límite? null si no hay valor o el parámetro es informativo. */
export function fueraDeLimite(p: Pick<Parametro, 'tipo' | 'minimo' | 'maximo' | 'aceptado'>, valor: number | boolean | null | undefined): boolean | null {
  if (valor === null || valor === undefined) return null;
  if (p.tipo === 'si_no') return p.aceptado == null ? null : valor !== p.aceptado;
  const n = Number(valor);
  if (!Number.isFinite(n)) return null;
  if (p.minimo == null && p.maximo == null) return null;
  return (p.minimo != null && n < Number(p.minimo)) || (p.maximo != null && n > Number(p.maximo));
}

/** Valor guardado para mostrar: «11,2 %», «Sí», «No». */
export function textoValor(p: Pick<Parametro, 'tipo' | 'unidad'>, valor: unknown): string {
  if (valor === null || valor === undefined || valor === '') return '—';
  if (p.tipo === 'si_no') return valor === true ? 'Sí' : 'No';
  return `${num(Number(valor))}${p.unidad ? ` ${p.unidad}` : ''}`;
}

/** Minutos desde la última prueba de rojo fenol (o desde el registro del lote si no hay ninguna). */
export function minutosSinPrueba(ultimaPrueba: string | null, registroLote: string, ahora = new Date()): number {
  return Math.max(0, Math.floor((ahora.getTime() - Date.parse(ultimaPrueba ?? registroLote)) / 60_000));
}
