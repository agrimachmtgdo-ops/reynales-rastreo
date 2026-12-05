/** Flujo comercial V1b · ficha técnica propia de Reynales (especificaciones por producto, con versiones). */

export type TipoParametro = 'rango' | 'minimo' | 'maximo' | 'texto';

export interface ParametroFicha {
  grupo: string;
  parametro: string;
  unidad?: string | null;
  tipo: TipoParametro;
  minimo?: number | null;
  maximo?: number | null;
  texto?: string | null;
  metodo?: string | null;
}

export interface TextoFicha { titulo: string; texto: string }

export interface FichaEspecificacion {
  id: string;
  producto_id: string;
  version: number;
  codigo: string;
  descripcion: string | null;
  norma: string | null;
  parametros: ParametroFicha[];
  textos: TextoFicha[];
  vigente_desde: string;
  vigente: boolean;
  creada_en: string;
}

export const TIPOS_PARAMETRO: { id: TipoParametro; nombre: string }[] = [
  { id: 'rango', nombre: 'Rango' },
  { id: 'minimo', nombre: 'Mínimo' },
  { id: 'maximo', nombre: 'Máximo' },
  { id: 'texto', nombre: 'Texto' },
];

export const GRUPOS_SUGERIDOS = ['Fisicoquímicas', 'Calidad física', 'Inocuidad y sanidad', 'Microbiológicas'];
export const TEXTOS_SUGERIDOS = ['Envase', 'Rotulado', 'Almacenamiento', 'Transporte', 'Control por lote'];

export const COLUMNAS_FICHA = 'id, producto_id, version, codigo, descripcion, norma, parametros, textos, vigente_desde, vigente, creada_en';

/** 9 → «9,0»; 0,5 → «0,5»; 36 → «36,0». */
export const cifraFicha = (n: number | null | undefined) =>
  n == null ? '' : Number(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 3 });

/** Especificación legible: «9,0 – 13,0», «mín. 36,0», «máx. 2,0», «Ausencia». La unidad va aparte. */
export function especificacion(p: ParametroFicha): string {
  switch (p.tipo) {
    case 'rango': return `${cifraFicha(p.minimo)} – ${cifraFicha(p.maximo)}`;
    case 'minimo': return `mín. ${cifraFicha(p.minimo)}`;
    case 'maximo': return `máx. ${cifraFicha(p.maximo)}`;
    default: return p.texto ?? '';
  }
}

/** Parámetros agrupados en el orden en que aparecen. */
export function porGrupo(parametros: ParametroFicha[]): [string, ParametroFicha[]][] {
  const grupos = new Map<string, ParametroFicha[]>();
  for (const p of parametros) grupos.set(p.grupo, [...(grupos.get(p.grupo) ?? []), p]);
  return [...grupos.entries()];
}

/** Código sugerido para un producto nuevo: «Harina Integral» → «FT-HAR». */
export function codigoSugerido(nombre: string): string {
  const base = nombre.normalize('NFD').replace(/[̀-ͯ]/g, '').toUpperCase().replace(/[^A-Z0-9 ]/g, '').trim();
  const calidad = base.match(/C ?([0-9])$/);
  return `FT-${base.slice(0, 3)}${calidad ? `-C${calidad[1]}` : ''}`;
}
