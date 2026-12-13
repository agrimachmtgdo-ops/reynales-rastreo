/**
 * Etapa 2B · Costo de cierre mensual por planta y producto (USD/t): tipos, suma del costo, margen de planta y textos.
 * Lo ven solo administración y gerencia (puede_ver_costo_planta). Sin base de datos: solo cálculos.
 */

export const COMPONENTES_COSTO = [
  ['materia_prima', 'Materia prima'],
  ['energia', 'Energía'],
  ['mano_obra', 'Mano de obra'],
  ['envases', 'Envases'],
  ['mantenimiento_depreciacion', 'Mantenimiento y depreciación'],
  ['otros', 'Otros'],
] as const;

export type ComponenteCosto = (typeof COMPONENTES_COSTO)[number][0];
export type Componentes = Record<ComponenteCosto, number>;

export type EstadoCosto = 'borrador' | 'conciliado' | 'aprobado' | 'devuelto' | 'reemplazado';

export const ESTADOS_COSTO: Record<EstadoCosto, string> = {
  borrador: 'Por conciliar',
  conciliado: 'Por aprobar',
  aprobado: 'Aprobado',
  devuelto: 'Devuelto',
  reemplazado: 'Reemplazado',
};

export interface CostoCierre extends Componentes {
  id: string;
  mes: string;
  lugar_id: string;
  producto_id: string;
  version: number;
  costo_usd_t: number;
  toneladas_mes: number | null;
  tipo_cambio: number | null;
  nota: string | null;
  estado: EstadoCosto;
  cargado_por: string | null;
  cargado_en: string;
  conciliado_por: string | null;
  conciliado_en: string | null;
  aprobado_por: string | null;
  aprobado_en: string | null;
  motivo_aprobacion: string | null;
  devuelto_por: string | null;
  devuelto_en: string | null;
  comentario_devolucion: string | null;
}

export const COLUMNAS_COSTO =
  'id, mes, lugar_id, producto_id, version, materia_prima, energia, mano_obra, envases, mantenimiento_depreciacion, otros, costo_usd_t, ' +
  'toneladas_mes, tipo_cambio, nota, estado, cargado_por, cargado_en, conciliado_por, conciliado_en, aprobado_por, aprobado_en, ' +
  'motivo_aprobacion, devuelto_por, devuelto_en, comentario_devolucion';

/** Piso FCA/EXW vigente frente al último costo aprobado (función piso_frente_costo). */
export interface PisoFrenteCosto {
  producto_id: string;
  producto: string;
  lugar_id: string;
  lugar: string;
  mes: string;
  version: number;
  costo_usd_t: number;
  incoterm: string | null;
  precio_lista: number | null;
  piso_usd_t: number | null;
  debajo: boolean;
}

/** Costo aprobado vigente (función costo_cierre_vigente). */
export interface CostoVigente {
  mes: string;
  version: number;
  costo_usd_t: number;
}

const redondear = (n: number) => Math.round(n * 100) / 100;

/** Costo por tonelada = suma de los seis componentes (igual que la columna generada de la base). */
export function sumarCosto(c: Partial<Componentes>): number {
  return redondear(COMPONENTES_COSTO.reduce((s, [k]) => s + (Number(c[k]) || 0), 0));
}

/** Margen de planta = netback − costo, por tonelada y por las toneladas de la línea. */
export function margenPlanta(netback: number, costo: number, toneladas: number): { porTn: number; total: number } {
  const porTn = redondear(netback - costo);
  return { porTn, total: redondear(porTn * (toneladas || 0)) };
}

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const MESES_CORTOS = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/** «2026-12-01» → «diciembre 2026». */
export const nombreMes = (mes: string) => `${MESES[Number(mes.slice(5, 7)) - 1] ?? ''} ${mes.slice(0, 4)}`;

/** «2026-12-01», «2026-12-15» → «1–15 dic»; meses distintos: «16 nov–15 dic». */
export function rangoCorte(desde: string, hasta: string | null): string {
  const d = Number(desde.slice(8, 10));
  const md = MESES_CORTOS[Number(desde.slice(5, 7)) - 1] ?? '';
  if (!hasta) return `desde ${d} ${md}`;
  const h = Number(hasta.slice(8, 10));
  const mh = MESES_CORTOS[Number(hasta.slice(5, 7)) - 1] ?? '';
  return md === mh ? `${d}–${h} ${mh}` : `${d} ${md}–${h} ${mh}`;
}

/** «USD 415,00». */
export const usdT = (n: number) => `USD ${n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

/** Texto del aviso: «El piso FCA Planta Yacuiba (USD 395,00) está por debajo del costo de cierre aprobado de diciembre 2026 (USD 415,00)». */
export function textoPisoBajoCosto(p: PisoFrenteCosto): string {
  return `El piso ${p.incoterm ?? 'FCA'} ${p.lugar} (${p.piso_usd_t != null ? usdT(p.piso_usd_t) : 'sin piso'}) está por debajo del costo de cierre aprobado de ${nombreMes(p.mes)} (${usdT(p.costo_usd_t)})`;
}

/** Convierte lo que devuelve la base (numeric como texto) a números. */
export function leerCosto(x: Record<string, unknown>): CostoCierre {
  const n = (v: unknown) => (v == null ? null : Number(v));
  const c = x as unknown as CostoCierre;
  return {
    ...c,
    materia_prima: Number(x.materia_prima ?? 0), energia: Number(x.energia ?? 0), mano_obra: Number(x.mano_obra ?? 0),
    envases: Number(x.envases ?? 0), mantenimiento_depreciacion: Number(x.mantenimiento_depreciacion ?? 0), otros: Number(x.otros ?? 0),
    costo_usd_t: Number(x.costo_usd_t ?? 0), toneladas_mes: n(x.toneladas_mes), tipo_cambio: n(x.tipo_cambio),
  };
}

export function leerPisoFrenteCosto(x: Record<string, unknown>): PisoFrenteCosto {
  return {
    ...(x as unknown as PisoFrenteCosto),
    costo_usd_t: Number(x.costo_usd_t), piso_usd_t: x.piso_usd_t == null ? null : Number(x.piso_usd_t),
    precio_lista: x.precio_lista == null ? null : Number(x.precio_lista), debajo: !!x.debajo,
  };
}
