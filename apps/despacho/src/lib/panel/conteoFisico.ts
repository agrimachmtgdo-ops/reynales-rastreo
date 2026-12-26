/**
 * Panel gerencial · inventario físico (01.03): llevar una medición a la hora de corte, comparar sin compensar y exigir dos personas distintas. Son las reglas del diseño aprobado,
 * en funciones puras. El conteo oficial se hace en su módulo (/produccion/confiabilidad/conteo): desde aquí no se abre, no se anota y no se ajusta nada.
 */
export interface MovimientoCorte { id: string; /** Cuándo ocurrió, no cuándo se cargó. */ en: string; /** Cuándo llegó al ERP. */ registrado?: string; /** Positivo entra, negativo sale. */ kg: number }
/**
 * Lo físico, llevado a la hora de corte. Si se midió después, se resta lo que entró y se suma lo que salió entre el corte y la medición; si se midió antes, al revés.
 * Cada movimiento cuenta una vez aunque llegue repetido. `tardios`: ocurrieron antes del corte y se cargaron después.
 */
export function alCorte(medido: { en: string; kg: number }, corte: string, movs: MovimientoCorte[]): { kg: number; usados: number; tardios: MovimientoCorte[] } {
  const c = Date.parse(corte), m = Date.parse(medido.en), unicos = [...new Map(movs.map((x) => [x.id, x])).values()], desde = Math.min(c, m), hasta = Math.max(c, m), entre = unicos.filter((x) => { const t = Date.parse(x.en); return t > desde && t <= hasta; }), neto = entre.reduce((s, x) => s + x.kg, 0);
  return { kg: m >= c ? medido.kg - neto : medido.kg + neto, usados: entre.length, tardios: unicos.filter((x) => x.registrado && Date.parse(x.en) <= c && Date.parse(x.registrado) > c) };
}
export type ClaseDiferencia = 'pendiente' | 'especial' | 'coincide' | 'sobrante' | 'faltante';
export interface Diferencia { clase: ClaseDiferencia; kg: number | null; /** null: sin libros positivos no hay porcentaje. */ pct: number | null }
/** Una lectura que falta no es cero, y cero contado con libros en cero es una coincidencia. Con libros en cero o negativos se revisa aparte. */
export function diferencia(fisico: number | null, libros: number): Diferencia {
  if (fisico === null || !Number.isFinite(fisico)) return { clase: 'pendiente', kg: null, pct: null };
  const kg = Math.round((fisico - libros) * 10) / 10;
  if (libros <= 0 && kg !== 0) return { clase: 'especial', kg, pct: null };
  return { clase: kg === 0 ? 'coincide' : kg > 0 ? 'sobrante' : 'faltante', kg, pct: libros > 0 ? (kg / libros) * 100 : null };
}
/** Sobrantes y faltantes brutos: uno no tapa al otro. */
export const brutos = (ds: Diferencia[]) => ({ sobrante: ds.reduce((s, d) => s + Math.max(0, d.kg ?? 0), 0), faltante: ds.reduce((s, d) => s + Math.max(0, -(d.kg ?? 0)), 0), pendientes: ds.filter((d) => d.clase === 'pendiente').length });
/** Neto de un big bag o de sacos: lo pesado menos la tara. null: falta un dato o la tara pasa al bruto. */
export const neto = (bruto: number | null, tara: number | null): number | null => (bruto === null || tara === null || bruto < 0 || tara < 0 || tara > bruto ? null : Math.round((bruto - tara) * 10) / 10);

export interface Tolerancia { pct: number; version: string }
/** Sin regla, lo mira una persona. Nunca se ajusta solo. */
export const dentro = (d: Diferencia, t: Tolerancia | null): 'dentro' | 'fuera' | 'revisar' => (!t || d.clase === 'pendiente' || d.clase === 'especial' || d.pct === null ? 'revisar' : Math.abs(d.pct) <= t.pct ? 'dentro' : 'fuera');

// ───────── Práctica: el mismo recorrido, con un lote inventado y sin guardar nada ─────────
export const PASOS_CONTEO = ['Preparación', 'Conteo ciego', 'Conciliación', 'Aprobación', 'Terminado'] as const;
export const PREVIOS = ['Identificar los dos equipos y las áreas', 'Registrar los movimientos previos y detener o separar los posteriores', 'Separar lo cargado en camiones y el producto en proceso', 'Comprobar que quien cuenta no ve saldos y anotar la hora de corte'] as const;
export const CAUSAS = ['Movimiento cargado tarde', 'Ubicación equivocada', 'Diferencia con respaldo, sin otra causa', 'Sin explicación suficiente'] as const;
export interface LecturaPractica { equipo: string; sacos: number }
export interface Practica { paso: 0 | 1 | 2 | 3 | 4; previos: boolean[]; lecturas: LecturaPractica[]; causa: string | null; preparo: string | null; aprobo: string | null; aviso: string | null }
export const practicaNueva = (): Practica => ({ paso: 0, previos: PREVIOS.map(() => false), lecturas: [], causa: null, preparo: null, aprobo: null, aviso: null });
const no = (p: Practica, aviso: string): Practica => ({ ...p, aviso });
export const marcar = (p: Practica, i: number, v: boolean): Practica => (p.paso !== 0 ? p : { ...p, aviso: null, previos: p.previos.map((x, k) => (k === i ? v : x)) });
export const abrirConteo = (p: Practica): Practica => (p.paso !== 0 ? p : p.previos.every(Boolean) ? { ...p, paso: 1, aviso: null } : no(p, 'Falta preparar: marque los cuatro puntos.'));
/** Dos lecturas de dos equipos. La segunda no ve la primera. */
export function anotar(p: Practica, l: LecturaPractica): Practica {
  if (p.paso !== 1) return p;
  if (!l.equipo.trim()) return no(p, 'Anote quién contó.');
  if (!Number.isInteger(l.sacos) || l.sacos < 0) return no(p, 'Anote los sacos con un número entero. Si está vacío, escriba 0.');
  if (p.lecturas.some((x) => x.equipo.trim().toLowerCase() === l.equipo.trim().toLowerCase())) return no(p, 'El segundo conteo lo hace otro equipo.');
  const lecturas = [...p.lecturas, l]; return { ...p, lecturas, paso: lecturas.length === 2 ? 2 : 1, aviso: null };
}
/** Si las dos lecturas no coinciden se conservan las dos y se verifica en planta: no se promedia ni se elige la más cercana a los libros. */
export const discrepan = (p: Practica) => p.lecturas.length === 2 && p.lecturas[0]!.sacos !== p.lecturas[1]!.sacos;
export function conciliar(p: Practica, x: { causa: string; preparo: string; respaldo: boolean }, libros: number): Practica {
  if (p.paso !== 2) return p;
  if (discrepan(p)) return no(p, 'Las dos lecturas no coinciden: se guardan las dos y hay que verificar en planta.');
  if (!x.preparo.trim()) return no(p, 'Anote quién preparó el caso.');
  if (p.lecturas[0]!.sacos !== libros) {
    if (!x.respaldo) return no(p, 'Falta el documento que respalda la diferencia.');
    if (x.causa !== CAUSAS[2]) return no(p, x.causa === CAUSAS[3] ? 'Sin explicación no se aprueba: queda en investigación.' : 'Primero corrija el documento de origen y vuelva a comparar: no se ajusta y se corrige a la vez.');
  }
  return { ...p, paso: 3, causa: p.lecturas[0]!.sacos === libros ? 'Coincide con los libros' : x.causa, preparo: x.preparo.trim(), aviso: null };
}
export function aprobar(p: Practica, quien: string): Practica {
  if (p.paso === 4) return no(p, 'Este caso ya fue aprobado: no se aprueba dos veces.');
  if (p.paso !== 3) return p;
  const q = quien.trim().toLowerCase(); if (!q) return no(p, 'Elija quién aprueba.');
  if (q === p.preparo?.toLowerCase() || p.lecturas.some((l) => l.equipo.trim().toLowerCase() === q)) return no(p, 'Quien contó o preparó el caso no puede aprobarlo.');
  return { ...p, paso: 4, aprobo: quien.trim(), aviso: null };
}
