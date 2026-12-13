/**
 * Tablero de producción (plan v2, P2): tipos de resumen_produccion() y reglas de los semáforos.
 * Todo es puro (sin base de datos) para poder probarlo. Las metas son las del plan v2; en P4 pasan a ser editables.
 */

export type Tono = 'bien' | 'atencion' | 'bajo' | 'neutro';
export type ClavePeriodo = '7d' | 'mes' | 'hoy';

export interface DiaResumen {
  fecha: string; turnos: number; aprobados: number; abiertos: number; provisional: boolean;
  envasado_kg: number | null; envasado_unidades: number | null; llenado_kg: number | null;
  materia_prima_kg: number | null; soya_kg: number | null; aditivos_kg: number | null;
  his_ext_kg: number | null; descarte_kg: number | null; reproceso_kg: number | null;
  rendimiento_pct: number | null; semaforo: string | null;
  disponibilidad_pct: number | null; desempeno_pct: number | null; calidad_pct: number | null; oee: number | null;
  parada_min: number | null;
}

export interface CorteResumen {
  desde: string; hasta: string; estado: string; estimado_kg: number | null; real_kg: number | null; diferencia_pct: number | null;
  factor_actual: number | null; factor_propuesto: number | null; factor_aprobado: number | null; aprobado_en: string | null;
}

export interface SiloResumen { silo_id: string; codigo: string; capacidad_kg: number | null; kg: number; lotes: number; desde: string | null; dias: number | null }

export interface Atender { tipo: string; cantidad?: number; desde?: string; hasta?: string; dias?: number; silo?: string }

export interface ResumenLinea {
  linea_id: string; linea: string; codigo: string | null; estimado: boolean; registro_consumo: string | null;
  capacidad_kg_h: number | null; desde: string; hasta: string;
  turnos: number; aprobados: number; provisionales: number;
  envasado_kg: number; envasado_unidades: number; envasado_oficial_kg: number;
  llenado_kg: number; llenado_oficial_kg: number; produccion_kg: number;
  materia_prima_kg: number; soya_kg: number; aditivos_kg: number;
  his_ext_kg: number; descarte_kg: number; reproceso_kg: number; merma_kg: number;
  rendimiento_pct: number | null; dias_con_rendimiento: number; dias_sin_cierre: number;
  horas: {
    horario_h: number; marcha_h: number; planificada_h: number; parada_min: number; fuente: 'horometro' | 'mixta' | 'horario';
    disponibilidad_pct: number | null;
    equipos: { id: string; nombre: string; marcha_h: number; turno_h: number; horometro_turnos: number; horario_turnos: number }[];
  };
  oee: { disponibilidad_pct: number | null; desempeno_pct: number | null; calidad_pct: number | null; oee: number | null; en_curso?: boolean } | null;
  dias: DiaResumen[];
  productos: { producto_id: string; producto: string; presentacion: string | null; kg: number; unidades: number; origen: 'turno' | 'silo' }[];
  harina: { factor_en_uso: number | null; envasado_silo_kg: number; envasado_silo_unidades: number; envasado_real_kg: number;
    cortes: CorteResumen[]; silos: SiloResumen[] } | null;
  por_atender: Atender[];
}

/** Metas del plan v2 (aprobado 13-dic-2026). En P4 se guardan en Configuración. */
export const METAS = {
  disponibilidad: { bien: 85, bajo: 70 },
  calidad: { bien: 97, bajo: 95 },
  /** Envasado frente a lo posible en las horas de turno (capacidad × horas). */
  capacidad: { bien: 90, bajo: 75, revisar: 105 },
  /** Desvío del factor en uso frente al último real del corte, en %. */
  factorDesvio: { atencion: 5, bajo: 10 },
  siloDias: { atencion: 7, bajo: 15 },
} as const;

const DIA = 86_400_000;
const sumar = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) + d * DIA).toISOString().slice(0, 10);
const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const diaMes = (f: string) => `${Number(f.slice(8, 10))} de ${MESES[Number(f.slice(5, 7)) - 1]}`;

export function leerPeriodo(v: string | undefined): ClavePeriodo {
  return v === 'mes' || v === 'hoy' ? v : '7d';
}

/** Fechas y título de cada período del tablero. */
export function periodo(clave: ClavePeriodo, hoy: string): { desde: string; hasta: string; titulo: string } {
  if (clave === 'hoy') return { desde: hoy, hasta: hoy, titulo: `Hoy · ${diaMes(hoy)}` };
  if (clave === 'mes') {
    const desde = `${hoy.slice(0, 8)}01`;
    return { desde, hasta: hoy, titulo: `Este mes · ${diaMes(desde)} al ${diaMes(hoy)}` };
  }
  const desde = sumar(hoy, -6);
  return { desde, hasta: hoy, titulo: `Últimos 7 días · ${diaMes(desde)} al ${diaMes(hoy)}` };
}

const num = (v: unknown): number | null => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v));

/** Más alto es mejor: bien desde «bien», bajo por debajo de «bajo». */
function tonoMayor(v: number | null, m: { bien: number; bajo: number }): Tono {
  if (v === null) return 'neutro';
  return v >= m.bien ? 'bien' : v < m.bajo ? 'bajo' : 'atencion';
}

export const tonoDisponibilidad = (pct: unknown) => tonoMayor(num(pct), METAS.disponibilidad);
export const tonoCalidad = (pct: unknown) => tonoMayor(num(pct), METAS.calidad);

/** Antigüedad de lo que está en un silo (días desde el lote más antiguo). */
export function tonoSilo(s: Pick<SiloResumen, 'kg' | 'dias' | 'capacidad_kg'>): Tono {
  if (!(Number(s.kg) > 0)) return 'neutro';
  if (num(s.capacidad_kg) && Number(s.kg) > Number(s.capacidad_kg)) return 'bajo';
  const d = num(s.dias) ?? 0;
  return d >= METAS.siloDias.bajo ? 'bajo' : d >= METAS.siloDias.atencion ? 'atencion' : 'bien';
}

/**
 * Indicador principal: lo producido frente a lo posible en las horas de turno (capacidad × horas).
 * Pasar la capacidad no es «bien»: indica que el kg/h de la línea está mal cargado.
 */
export function avanceCapacidad(r: Pick<ResumenLinea, 'produccion_kg' | 'capacidad_kg_h' | 'horas'>): { posibleKg: number | null; pct: number | null; tono: Tono; revisar: boolean } {
  const cap = num(r.capacidad_kg_h);
  const h = num(r.horas?.horario_h);
  if (!cap || !h) return { posibleKg: null, pct: null, tono: 'neutro', revisar: false };
  const posibleKg = cap * h;
  const pct = Math.round((Number(r.produccion_kg) / posibleKg) * 1000) / 10;
  if (pct > METAS.capacidad.revisar) return { posibleKg, pct, tono: 'atencion', revisar: true };
  return { posibleKg, pct, tono: tonoMayor(pct, METAS.capacidad), revisar: false };
}

/** Velocidad real (factor) de una línea pesada: lo envasado ÷ (capacidad × horas de marcha). */
export function factorVelocidad(r: Pick<ResumenLinea, 'estimado' | 'oee'>): number | null {
  if (r.estimado) return null;
  const d = num(r.oee?.desempeno_pct);
  return d === null ? null : Math.round(d) / 100;
}

/** Último factor real de harina: el que propuso el corte quincenal más reciente (aprobado o por aprobar). */
export function ultimoFactorReal(cortes: CorteResumen[] | null | undefined): { factor: number; hasta: string; aprobado: boolean } | null {
  const c = (cortes ?? []).find((x) => num(x.factor_propuesto) !== null);
  return c ? { factor: Number(c.factor_propuesto), hasta: c.hasta, aprobado: c.estado === 'aprobado' } : null;
}

/** Desvío del factor en uso frente al real, en % del real. */
export function desvioFactor(enUso: unknown, real: unknown): { pct: number | null; tono: Tono } {
  const u = num(enUso); const r = num(real);
  if (u === null || r === null || r === 0) return { pct: null, tono: 'neutro' };
  const pct = Math.round(Math.abs(u - r) / r * 1000) / 10;
  return { pct, tono: pct > METAS.factorDesvio.bajo ? 'bajo' : pct > METAS.factorDesvio.atencion ? 'atencion' : 'bien' };
}

export interface Aviso { tono: Tono; texto: string; href: string }

const plural = (n: number, uno: string, varios: string) => `${n} ${n === 1 ? uno : varios}`;

/** «Por atender»: lo que devuelve la base más lo que se deduce del resumen (factor, silos, capacidad). */
export function avisosPorAtender(lineas: ResumenLinea[]): Aviso[] {
  const avisos: Aviso[] = [];
  for (const r of lineas) {
    const nombre = r.linea;
    for (const a of r.por_atender ?? []) {
      const n = Number(a.cantidad ?? 0);
      if (a.tipo === 'sin_cerrar') avisos.push({ tono: 'bajo', texto: `${nombre}: ${plural(n, 'turno abierto', 'turnos abiertos')} hace más de 24 h`, href: '/produccion/turnos?estado=vencido' });
      else if (a.tipo === 'por_aprobar') avisos.push({ tono: 'atencion', texto: `${nombre}: ${plural(n, 'turno', 'turnos')} por aprobar`, href: '/produccion/turnos?estado=atender' });
      else if (a.tipo === 'cierre_dia') avisos.push({ tono: 'atencion', texto: `${nombre}: ${plural(n, 'día', 'días')} sin cierre del día`, href: '/produccion/turnos/cierre' });
      else if (a.tipo === 'corte_pendiente') avisos.push({ tono: (a.dias ?? 0) > 2 ? 'bajo' : 'atencion', texto: `${nombre}: corte quincenal pendiente (hasta el ${a.hasta?.slice(8, 10)}/${a.hasta?.slice(5, 7)})`, href: '/produccion/balance/corte' });
      else if (a.tipo === 'corte_por_aprobar') avisos.push({ tono: 'atencion', texto: `${nombre}: corte quincenal por aprobar`, href: '/produccion/balance/corte' });
      else if (a.tipo === 'silo_antiguo') avisos.push({ tono: (a.dias ?? 0) >= METAS.siloDias.bajo ? 'bajo' : 'atencion', texto: `Silo ${a.silo}: harina de hace ${plural(Number(a.dias ?? 0), 'día', 'días')}`, href: '/produccion/silos' });
    }
    if (r.estimado && r.harina) {
      const real = ultimoFactorReal(r.harina.cortes);
      const d = desvioFactor(r.harina.factor_en_uso, real?.factor);
      if (real && (d.tono === 'bajo' || d.tono === 'atencion')) {
        avisos.push({ tono: d.tono, texto: `Factor de ${nombre.toLowerCase()} desactualizado: en uso ${dec(r.harina.factor_en_uso)} · último real ≈ ${dec(real.factor)}`, href: '/catalogos?pestana=lineas' });
      }
      for (const s of r.harina.silos ?? []) {
        if (num(s.capacidad_kg) && Number(s.kg) > Number(s.capacidad_kg)) {
          avisos.push({ tono: 'bajo', texto: `Silo ${s.codigo}: estimado ${kg(s.kg)} pasa su capacidad de ${kg(s.capacidad_kg)}`, href: '/produccion/silos' });
        }
      }
    } else {
      const a = avanceCapacidad(r);
      if (a.revisar) avisos.push({ tono: 'atencion', texto: `${nombre}: produjo ${a.pct?.toLocaleString('es-BO')} % de su capacidad; revise los kg/h de la línea`, href: '/catalogos?pestana=lineas' });
    }
  }
  const orden: Record<Tono, number> = { bajo: 0, atencion: 1, neutro: 2, bien: 3 };
  return avisos.sort((a, b) => orden[a.tono] - orden[b.tono]);
}

export const kg = (n: unknown) => `${Math.round(Number(n ?? 0)).toLocaleString('es-BO')} kg`;
export const dec = (n: unknown, d = 2) => (num(n) === null ? '—' : Number(n).toLocaleString('es-BO', { minimumFractionDigits: d, maximumFractionDigits: d }));
export const pctTexto = (n: unknown) => (num(n) === null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`);
export const horasTexto = (h: unknown) => (num(h) === null ? '—' : `${Number(h).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h`);

/** Palabra e ícono de cada tono (el color nunca va solo). */
export const TONO: Record<Tono, { icono: string; palabra: string }> = {
  bien: { icono: '▲', palabra: 'Bien' },
  atencion: { icono: '●', palabra: 'Atención' },
  bajo: { icono: '▼', palabra: 'Bajo' },
  neutro: { icono: '', palabra: '' },
};

export interface FilaDia {
  fecha: string; provisional: boolean;
  soyaKg: number | null; disponibilidad: number | null; rendimiento: number | null; sinCierre: boolean;
  harinaEstKg: number | null; harinaEnvKg: number | null; paradaMin: number;
}

/** Tabla «Por día»: una fila por fecha con datos, la más reciente primero. */
export function filasPorDia(lineas: ResumenLinea[]): FilaDia[] {
  const mapa = new Map<string, FilaDia>();
  const fila = (f: string) => {
    let x = mapa.get(f);
    if (!x) { x = { fecha: f, provisional: false, soyaKg: null, disponibilidad: null, rendimiento: null, sinCierre: false, harinaEstKg: null, harinaEnvKg: null, paradaMin: 0 }; mapa.set(f, x); }
    return x;
  };
  for (const r of lineas) {
    for (const d of r.dias ?? []) {
      const x = fila(d.fecha);
      x.provisional ||= d.provisional;
      x.paradaMin += Number(d.parada_min ?? 0);
      if (r.estimado) {
        x.harinaEstKg = (x.harinaEstKg ?? 0) + Number(d.llenado_kg ?? 0);
        x.harinaEnvKg = (x.harinaEnvKg ?? 0) + Number(d.envasado_kg ?? 0);
      } else {
        x.soyaKg = (x.soyaKg ?? 0) + Number(d.envasado_kg ?? 0);
        x.disponibilidad = num(d.disponibilidad_pct);
        x.rendimiento = num(d.rendimiento_pct);
        x.sinCierre = r.registro_consumo === 'dia' && !(Number(d.soya_kg) > 0);
      }
    }
  }
  return [...mapa.values()].sort((a, b) => b.fecha.localeCompare(a.fecha));
}

export function minutosTexto(m: number): string {
  if (!m) return '0 min';
  const h = Math.floor(m / 60); const r = Math.round(m % 60);
  return h ? `${h} h${r ? ` ${r} min` : ''}` : `${r} min`;
}
