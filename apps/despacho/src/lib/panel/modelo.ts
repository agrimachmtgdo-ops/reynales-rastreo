/**
 * Panel gerencial · forma común de todo lo que se muestra. La pantalla, el Excel, el PDF y las respuestas del asistente
 * se arman con estas mismas piezas: por eso los cuatro dicen siempre lo mismo. Sin base de datos.
 *
 * Regla de Gerencia (26-dic-2026): lo que no se conoce nunca se reemplaza por cero. Un indicador sin cifra dice por qué.
 */

/** De dónde sale una cifra. Se escribe siempre junto a ella; el color nunca va solo. */
export type Certeza = 'medido' | 'declarado' | 'estimado' | 'libros' | 'documentos' | 'calculado';
export const CERTEZA: Record<Certeza, string> = {
  medido: 'Medido', declarado: 'Declarado', estimado: 'Estimado', libros: 'En libros, sin comprobar', documentos: 'Según documentos', calculado: 'Calculado',
};

/** Por qué falta la cifra o por qué todavía no es definitiva. */
export type Falta = 'registro' | 'validacion' | 'insuficiente' | 'respaldo' | 'conteo' | 'acceso' | 'lectura';
export const FALTA: Record<Falta, string> = {
  registro: 'Pendiente de registro', validacion: 'Pendiente de validación', insuficiente: 'Información insuficiente', respaldo: 'Sin respaldo',
  conteo: 'Oculto por el conteo físico', acceso: 'Sin acceso', lectura: 'No se pudo leer',
};

export type Unidad = 'kg' | 'BOB' | 'USD' | '%' | 'h' | 'días' | 'casos' | 'camiones';
export type Tono = 'bien' | 'atencion' | 'alerta' | 'neutro';

export interface Indicador {
  id: string; nombre: string;
  /** null: no se conoce. Entonces `falta` dice el motivo. */
  valor: number | null; unidad: Unidad;
  certeza: Certeza;
  /** Con valor, la cifra es provisional; sin valor, es lo que se muestra en su lugar. */
  falta?: Falta;
  /** Una segunda cifra que no se suma con la primera (p. ej. dólares junto a bolivianos). */
  ademas?: string;
  /** Qué abarca la cifra. */
  alcance: string;
  /** Explicación corta: el motivo de la falta o lo que hay que saber para leerla. */
  nota?: string;
  comparacion?: string;
  meta?: string;
  fuente: string;
  /** Fecha del dato: del período o del saldo. */
  corte: string;
  enlace?: string;
  tono?: Tono;
}

export interface CeldaTabla { t: string; /** Valor para el Excel; sin él se exporta el texto. */ v?: number | null; tono?: Tono; enlace?: string }
export interface Columna { t: string; der?: boolean }
export interface Tabla { id: string; titulo: string; nota?: string; columnas: Columna[]; filas: CeldaTabla[][]; vacio: string; enlace?: { t: string; href: string }; /** Detalle largo: se dibuja cerrado. */ plegada?: boolean }

/** Barras por día: lo real y su meta. Un día sin meta queda sin raya, no con meta cero. `meta` null: no se compara con nada. */
export interface Grafico { id: string; titulo: string; nota?: string; unidad: Unidad; real: string; meta: string | null; puntos: { etiqueta: string; real: number | null; meta: number | null; estimado?: boolean }[] }

export type Naturaleza = 'gerencia' | 'operativa';
/** A quién le toca: a la persona que mira, a Gerencia como cargo o a un área. No se mezclan. */
export type Destino = 'usted' | 'gerencia' | 'area';
export const DESTINO: Record<Destino, string> = { usted: 'Asignado a usted', gerencia: 'Dirigido a Gerencia', area: 'Tarea del área' };
export interface Decision {
  id: string; titulo: string; naturaleza: Naturaleza; destino: Destino; area: string; responsable: string; plazo: string; vencido: boolean; consecuencia: string; enlace: string; accion: string;
  /** Orden: riesgo de Calidad, impacto, urgencia y fecha. Menor va primero. */
  orden: [calidad: number, impacto: number, urgencia: number, fecha: string];
}

export interface Seccion { titulo: string; nota?: string; enlace?: { t: string; href: string }; indicadores?: Indicador[]; graficos?: Grafico[]; tablas?: Tabla[] }
export interface Fuente { nombre: string; dato: string; estado: 'leida' | 'error' | 'acceso' | 'conteo' }

const n = (v: number, d: number) => v.toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: d });
export function cifra(valor: number, unidad: Unidad): string {
  switch (unidad) {
    case 'kg': return Math.abs(valor) >= 100_000 ? `${n(valor / 1000, 1)} t` : `${n(valor, 0)} kg`;
    case 'BOB': return `Bs ${valor.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
    case 'USD': return `USD ${valor.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
    case '%': return `${n(valor, 1)} %`;
    case 'h': return `${n(valor, 1)} h`;
    case 'días': return `${n(valor, 0)} ${valor === 1 ? 'día' : 'días'}`;
    case 'camiones': return `${n(valor, 0)} ${valor === 1 ? 'camión' : 'camiones'}`;
    default: return n(valor, 0);
  }
}
/** Lo que se lee en grande: la cifra o el motivo por el que no hay cifra. */
export const textoValor = (i: Pick<Indicador, 'valor' | 'unidad' | 'falta'>) => (i.valor === null ? FALTA[i.falta ?? 'insuficiente'] : cifra(i.valor, i.unidad));
/** Etiqueta que acompaña a la cifra. */
export const etiqueta = (i: Pick<Indicador, 'valor' | 'certeza' | 'falta'>) => (i.valor !== null && i.falta ? `${CERTEZA[i.certeza]} · ${FALTA[i.falta].toLowerCase()}` : i.valor === null ? '' : CERTEZA[i.certeza]);

/** Número de la base o null. Un vacío no es cero. */
export const num = (v: unknown): number | null => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v));
export const suma = (xs: (number | null | undefined)[]) => xs.reduce<number>((a, x) => a + (Number(x) || 0), 0);
export const kgCelda = (v: number | null | undefined, falta: Falta = 'registro'): CeldaTabla => (v == null ? { t: FALTA[falta], v: null, tono: 'neutro' } : { t: `${(Math.round(v) || 0).toLocaleString('es-BO')} kg`, v: Math.round(v) || 0 });

/** Lo que falta, sin cifra: para una fuente que no se pudo leer, sin permiso o cerrada por el conteo. */
export const sinCifra = (base: Omit<Indicador, 'valor' | 'falta' | 'nota'>, falta: Falta, nota: string): Indicador => ({ ...base, valor: null, falta, nota, tono: 'neutro' });
