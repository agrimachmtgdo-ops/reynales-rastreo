/**
 * Existencias en silos de harina · consulta de gerencia (solo lectura).
 *
 * Un saldo en libros no es harina comprobada: cada silo dice de dónde sale su cifra. Que no haya lotes con saldo tampoco
 * prueba que esté vacío, y un error de lectura nunca se muestra como cero.
 */
import { resumenEnsayos, type Ensayo } from './capacidadSilos.ts';
import { ESTADOS_LOTE } from './lotesProducidos.ts';

export interface LoteSilo { id: string; codigo: string; fecha: string; estado: string; saldo_kg: number; sin_control_kg: number }
export interface BalanceSilo {
  desde: string | null; inicial_kg: number; produccion_kg: number; recibidas_kg: number; envasados_kg: number; realizadas_kg: number; ajustes_kg: number; suma_kg: number;
}
export type ClaseMovimiento = 'inicial' | 'produccion' | 'transferencia_recibida' | 'envasado' | 'transferencia_realizada' | 'ajuste';
export interface MovimientoSilo { en: string; registrado_en: string; clase: ClaseMovimiento; kg: number; turno_id: string | null; envasado_id: string | null }
export interface SiloExistencia {
  id: string; codigo: string; nombre: string | null; producto: string | null; capacidad_kg: number | null; capacidad_tipo: 'provisional' | 'comprobada';
  /** La configurada en Catálogos. `capacidad_kg` es la que se usa en las cuentas: la comprobada y, si falta, la nominal. */
  capacidad_nominal_kg?: number | null; ensayos?: number; saldo_kg: number | null; movimientos: number;
  control: { en: string; tipo: 'cierre' | 'conteo'; comprobado: boolean; fisico_kg: number; libros_kg: number | null; posteriores: number; tolerancia_pct: number } | null;
  conteo_por_aprobar: { en: string; contado_kg: number; sistema_kg: number } | null;
  balance: BalanceSilo; turno_pendiente: { abierto: boolean; texto: string } | null;
  /** null al consultar una fecha pasada: la Calidad de entonces no se puede afirmar. */
  lotes: LoteSilo[] | null;
  ultimo_ingreso: { en: string; registrado_en: string; kg: number; turno_id: string | null } | null;
  ultimo_envasado: { en: string; registrado_en: string; kg: number; unidades: number; presentacion: string } | null;
  detalle: MovimientoSilo[];
}
/** Con un conteo físico abierto, quien puede contar recibe `silos: null`. */
export interface ExistenciasSilos {
  calculado_en: string; corte: string | null; conteo_abierto: string | null; silos: SiloExistencia[] | null;
  /** Turno en marcha y el primer silo con lugar, en el orden del rebalse. */
  produccion_en_curso: { turno_id: string; desde: string; silo_id: string | null } | null;
}

/** Presentaciones del catálogo, para la equivalencia teórica. */
export const PRESENTACIONES_KG: [string, number][] = [['sacos de 50 kg', 50], ['sacos de 40 kg', 40], ['big bags de 1.200 kg', 1200]];
/** Desde qué ocupación se avisa que el silo está por llenarse. */
export const PCT_PROXIMO = 90;
/** Días que vale un conteo físico (el mismo criterio del panel de Confiabilidad). */
export const DIAS_CONTEO = 7;
const MARGEN_KG = 0.5;

export type Existencia = 'sin_informacion' | 'sin_saldo' | 'vacio_comprobado' | 'estimada' | 'comprobada';
export type Capacidad = 'proximo' | 'alcanzada' | 'exceso';
type Clase = '' | 'verde' | 'oro' | 'naranja' | 'rojo' | 'azul';
export type Icono = 'duda' | 'nada' | 'bien' | 'aprox' | 'alto' | 'alerta' | 'balanza' | 'entra' | 'sale';
/** El color nunca va solo: lleva texto e ícono. */
export interface Sello { texto: string; clase: Clase; icono: Icono }
export const EXISTENCIA: Record<Existencia, Sello> = {
  sin_informacion: { texto: 'Sin información disponible', clase: '', icono: 'duda' },
  sin_saldo: { texto: 'Sin saldo registrado', clase: '', icono: 'nada' },
  vacio_comprobado: { texto: 'Vacío comprobado físicamente', clase: 'verde', icono: 'bien' },
  estimada: { texto: 'Existencia estimada', clase: 'oro', icono: 'aprox' },
  comprobada: { texto: 'Existencia comprobada', clase: 'verde', icono: 'bien' },
};
export const CAPACIDAD: Record<Capacidad, Sello> = {
  proximo: { texto: 'Próximo a su capacidad', clase: 'oro', icono: 'alto' },
  alcanzada: { texto: 'Capacidad provisional alcanzada', clase: 'oro', icono: 'alto' },
  exceso: { texto: 'Exceso sobre su capacidad', clase: 'rojo', icono: 'alerta' },
};

/** Cuánto se puede confiar en el saldo, y por qué. */
export interface Confianza { nivel: 'Alta' | 'Media' | 'Baja' | 'Sin dato'; motivo: string }
export type Operacion = 'llenado' | 'envasado' | 'ambos';
export const OPERACION: Record<Operacion, Sello> = {
  llenado: { texto: 'En llenado, estimado', clase: 'azul', icono: 'entra' }, envasado: { texto: 'En envasado', clase: 'azul', icono: 'sale' }, ambos: { texto: 'En llenado y envasado', clase: 'azul', icono: 'entra' },
};

export const operacionEn = (llenando: boolean, envasando: boolean): Operacion | null => (llenando && envasando ? 'ambos' : llenando ? 'llenado' : envasando ? 'envasado' : null);

export interface EstadoSilo {
  existencia: Existencia; capacidad: Capacidad | null;
  /** Por qué falta conciliar; vacío si no hay nada que revisar. */
  conciliar: string[];
  /** Kilos en libros que no caben. */
  exceso_kg: number;
  /** Kilos que faltan para llenarlo, según libros. Sin capacidad o sin saldo, null. */
  libre_kg: number | null; ocupacion_pct: number | null;
  confianza: Confianza;
}

const num = (n: unknown): number | null => (n == null || n === '' || !Number.isFinite(Number(n)) ? null : Number(n));
const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;

export function excesoKg(s: Pick<SiloExistencia, 'saldo_kg' | 'capacidad_kg'>): number {
  const saldo = num(s.saldo_kg), cap = num(s.capacidad_kg);
  return saldo != null && cap != null && cap > 0 && saldo > cap + MARGEN_KG ? saldo - cap : 0;
}

/** Diferencia entre lo que dan los movimientos y el saldo de los lotes: son dos cuentas distintas y deben coincidir. */
export function diferenciaBalance(s: Pick<SiloExistencia, 'balance' | 'saldo_kg'>): number {
  const b = s.balance;
  const calculado = Number(b.inicial_kg) + Number(b.produccion_kg) + Number(b.recibidas_kg) - Number(b.envasados_kg) - Number(b.realizadas_kg) + Number(b.ajustes_kg);
  const porMovimientos = Number(b.suma_kg) - Number(s.saldo_kg ?? 0), porPartes = calculado - Number(s.saldo_kg ?? 0);
  const mayor = Math.abs(porPartes) > Math.abs(porMovimientos) ? porPartes : porMovimientos;
  return Math.abs(mayor) <= MARGEN_KG ? 0 : mayor;
}

/** Estado de un silo dentro de su línea. `ahora` es la hora del cálculo en la base. */
export function estadoSilo(s: SiloExistencia, todos: SiloExistencia[], ahora: string): EstadoSilo {
  const saldo = num(s.saldo_kg), cap = num(s.capacidad_kg);
  if (saldo == null || (Number(s.movimientos) === 0 && saldo === 0 && !s.control)) {
    return { existencia: 'sin_informacion', capacidad: null, conciliar: [], exceso_kg: 0, libre_kg: null, ocupacion_pct: null, confianza: { nivel: 'Sin dato', motivo: 'No hay registros de este silo.' } };
  }
  const exceso = excesoKg(s), c = s.control, conciliar: string[] = [];
  if (exceso > 0) conciliar.push(`En libros hay ${kg(exceso)} más de los que caben.`);
  const dif = diferenciaBalance(s);
  if (dif !== 0) conciliar.push(`Los movimientos y los lotes no coinciden: ${kg(Math.abs(dif))} de diferencia.`);
  if (s.conteo_por_aprobar) conciliar.push(`El último conteo dio ${kg(Number(s.conteo_por_aprobar.contado_kg))} y el sistema tenía ${kg(Number(s.conteo_por_aprobar.sistema_kg))}.`);
  const libros = num(c?.libros_kg);
  const conteoCoincide = !!c && libros != null && Math.abs(Number(c.fisico_kg) - libros) <= Math.max(MARGEN_KG, (libros * Number(c.tolerancia_pct)) / 100);
  if (c && c.tipo === 'conteo' && !conteoCoincide) conciliar.push(`Se contaron ${kg(Number(c.fisico_kg))} y en libros había ${kg(libros ?? 0)} a esa hora.`);
  // El exceso de un silo no se descuenta de otro, pero obliga a revisar los demás: esa harina está en alguna parte.
  const ajenos = todos.filter((x) => x.id !== s.id && excesoKg(x) > 0).map((x) => x.codigo);
  if (exceso === 0 && ajenos.length && (cap == null || saldo < cap - MARGEN_KG)) {
    conciliar.push(`${ajenos.join(' y ')} ${ajenos.length > 1 ? 'pasan' : 'pasa'} su capacidad en libros: parte de esa harina puede estar aquí.`);
  }
  const quieto = !!c && Number(c.posteriores) === 0;
  const reciente = !!c && Date.parse(ahora) - Date.parse(c.en) <= DIAS_CONTEO * 86_400_000;
  let existencia: Existencia;
  if (saldo <= MARGEN_KG) existencia = c?.comprobado && quieto && Number(c.fisico_kg) === 0 && !conciliar.length ? 'vacio_comprobado' : 'sin_saldo';
  else existencia = c?.tipo === 'conteo' && quieto && reciente && conteoCoincide && !conciliar.length ? 'comprobada' : 'estimada';
  const conCap = cap != null && cap > 0;
  const pct = conCap ? (saldo / cap) * 100 : null;
  const capacidad: Capacidad | null = !conCap ? null : exceso > 0 ? 'exceso' : saldo >= cap - MARGEN_KG ? 'alcanzada' : pct! >= PCT_PROXIMO ? 'proximo' : null;
  const confianza: Confianza = conciliar.length ? { nivel: 'Baja', motivo: 'Tiene diferencias por conciliar.' }
    : existencia === 'comprobada' || existencia === 'vacio_comprobado' ? { nivel: 'Alta', motivo: 'Coincide con el último control físico.' }
      : c && !c.comprobado ? { nivel: 'Baja', motivo: 'Se declaró vacío al envasar, sin comprobación física.' }
      : c && reciente ? { nivel: 'Media', motivo: 'Calculado desde un control físico de los últimos 7 días.' }
        : { nivel: 'Baja', motivo: c ? 'El último control físico tiene más de 7 días.' : 'Nunca se contó.' };
  return { existencia, capacidad, conciliar, exceso_kg: exceso, libre_kg: conCap ? Math.max(cap - saldo, 0) : null, ocupacion_pct: pct, confianza };
}

/** Unidades enteras que daría el saldo. Es una cuenta, no un conteo. */
export const unidadesTeoricas = (saldoKg: number, kgUnidad: number) => Math.floor(saldoKg / kgUnidad + 1e-6);

export function sellos(e: EstadoSilo, operacion: Operacion | null = null): Sello[] {
  return [...(operacion ? [OPERACION[operacion]] : []), EXISTENCIA[e.existencia], ...(e.capacidad ? [CAPACIDAD[e.capacidad]] : []), ...(e.conciliar.length ? [{ texto: 'Pendiente de conciliación', clase: 'naranja' as const, icono: 'balanza' as const }] : [])];
}

export type GrupoCalidad = 'liberada' | 'analisis' | 'retenida';
const RETENIDOS = ['retenido', 'rechazado', 'en_reproceso'];
export const grupoCalidad = (estado: string): GrupoCalidad => (estado === 'liberado' ? 'liberada' : RETENIDOS.includes(estado) ? 'retenida' : 'analisis');
export const TEXTO_CALIDAD: Record<GrupoCalidad, Sello> = {
  liberada: { texto: 'Liberada', clase: 'verde', icono: 'bien' }, analisis: { texto: 'En análisis', clase: 'oro', icono: 'aprox' }, retenida: { texto: 'Retenida', clase: 'rojo', icono: 'alerta' },
};
export const nombreEstado = (e: string) => ESTADOS_LOTE.find((x) => x.id === e)?.nombre ?? e;

/** Kilos por estado de Calidad, y cuántos de los liberados entraron después del análisis. */
export function calidadSilo(lotes: LoteSilo[] | null): { liberada: number; analisis: number; retenida: number; sin_control: number } {
  const r = { liberada: 0, analisis: 0, retenida: 0, sin_control: 0 };
  for (const l of lotes ?? []) { r[grupoCalidad(l.estado)] += Number(l.saldo_kg); r.sin_control += Number(l.sin_control_kg ?? 0); }
  return r;
}

/** Pone la capacidad físicamente comprobada (mediana de tres ensayos o más) donde exista. Con menos ensayos sigue la nominal, provisional. */
export function conCapacidadComprobada(silos: SiloExistencia[], ensayos: Ensayo[]): SiloExistencia[] {
  return silos.map((s) => {
    const m = resumenEnsayos(ensayos.filter((e) => e.silo_id === s.id));
    return { ...s, capacidad_nominal_kg: s.capacidad_kg, ensayos: m?.cantidad ?? 0, ...(m?.suficiente ? { capacidad_kg: m.kg, capacidad_tipo: 'comprobada' as const } : { capacidad_tipo: 'provisional' as const }) };
  });
}
/** Hora de la última medición física: un conteo o un vacío comprobado. Declararlo vacío al envasar no es medirlo. */
export const ultimaMedicion = (s: Pick<SiloExistencia, 'control'>): string | null => (s.control?.comprobado ? s.control.en : null);

export interface ResumenSilos {
  /** Libre de cada silo menos el exceso: el máximo teórico para programar. */
  libre_neta_kg: number;
  /** De lo pendiente de ubicación, lo que no entraría ni llenando todos los silos. */
  no_cabe_kg: number;
  sin_medir_capacidad: string[]; sin_medir_saldo: string[];
  capacidad_kg: number; sin_capacidad: string[]; registrada_kg: number; por_ubicar_kg: number; libre_estimada_kg: number; por_comprobar_kg: number; liberada_kg: number; sin_control_kg: number; analisis_kg: number; retenida_kg: number;
  inconsistencias: { kg: number; silos: string[] }; libre_confiable: { kg: number; silos: string[] }; sin_informacion: string[];
}

/** Resumen de la línea. El exceso de un silo no se compensa con el lugar de otro: solo suma lugar un silo comprobado. */
export function resumenSilos(silos: SiloExistencia[], ahora: string): ResumenSilos {
  const r: ResumenSilos = { libre_neta_kg: 0, no_cabe_kg: 0, sin_medir_capacidad: [], sin_medir_saldo: [], capacidad_kg: 0, sin_capacidad: [], registrada_kg: 0, por_ubicar_kg: 0, libre_estimada_kg: 0, por_comprobar_kg: 0, liberada_kg: 0, sin_control_kg: 0, analisis_kg: 0, retenida_kg: 0,
    inconsistencias: { kg: 0, silos: [] }, libre_confiable: { kg: 0, silos: [] }, sin_informacion: [] };
  for (const s of silos) {
    const e = estadoSilo(s, silos, ahora), saldo = num(s.saldo_kg) ?? 0;
    if (num(s.capacidad_kg)) r.capacidad_kg += Number(s.capacidad_kg); else r.sin_capacidad.push(s.codigo);
    if (s.capacidad_tipo !== 'comprobada') r.sin_medir_capacidad.push(s.codigo);
    if (!ultimaMedicion(s)) r.sin_medir_saldo.push(s.codigo);
    if (e.existencia === 'sin_informacion') { r.sin_informacion.push(s.codigo); continue; }
    r.registrada_kg += saldo; r.libre_estimada_kg += e.libre_kg ?? 0;
    // Lo que pasa la capacidad de un silo no puede estar ahí: es producción sin ubicación conocida. Ya está dentro de lo registrado.
    r.por_ubicar_kg += e.exceso_kg;
    if (e.existencia !== 'comprobada') r.por_comprobar_kg += saldo;
    const c = calidadSilo(s.lotes);
    r.liberada_kg += c.liberada; r.analisis_kg += c.analisis; r.retenida_kg += c.retenida; r.sin_control_kg += c.sin_control;
    if (e.conciliar.length) { r.inconsistencias.kg += saldo; r.inconsistencias.silos.push(s.codigo); }
    else if (e.libre_kg != null && (e.existencia === 'comprobada' || e.existencia === 'vacio_comprobado')) { r.libre_confiable.kg += e.libre_kg; r.libre_confiable.silos.push(s.codigo); }
  }
  r.libre_neta_kg = r.libre_estimada_kg - r.por_ubicar_kg;
  r.no_cabe_kg = Math.max(0, -r.libre_neta_kg);
  return r;
}

export const CLASE_MOVIMIENTO: Record<ClaseMovimiento, string> = {
  inicial: 'Saldo inicial', produccion: 'Producción', transferencia_recibida: 'Transferencia recibida', envasado: 'Envasado', transferencia_realizada: 'Transferencia realizada', ajuste: 'Ajuste',
};
/** Horas entre que ocurrió y que se cargó, si pasan de 2: explica saldos que llegan tarde. */
export function atrasoHoras(m: Pick<MovimientoSilo, 'en' | 'registrado_en'>): number | null {
  const h = (Date.parse(m.registrado_en) - Date.parse(m.en)) / 3_600_000;
  return h > 2 ? Math.round(h) : null;
}
