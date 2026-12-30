/**
 * Fase 3 de la ficha técnica · Certificado de análisis (COA) del lote.
 * Arma las tablas del certificado con los análisis del lote y los límites de su plantilla
 * (diseño «Certificado de análisis (COA) - v1 lote», aprobado por Ronald el 2026-12-03).
 * Sin dependencias del servidor: lo usa la hoja del panel y, más adelante, la del cliente.
 */
import type { Parametro } from './calidad';
import type { ComposicionCoa } from './composicion';

/** Igual que fueraDeLimite de calidad.ts (copiado para que este archivo no tenga dependencias en las pruebas). */
function fueraDeLimite(p: Pick<Parametro, 'tipo' | 'minimo' | 'maximo' | 'aceptado'>, valor: number | boolean | null | undefined): boolean | null {
  if (valor === null || valor === undefined) return null;
  if (p.tipo === 'si_no') return p.aceptado == null ? null : valor !== p.aceptado;
  const n = Number(valor);
  if (!Number.isFinite(n) || (p.minimo == null && p.maximo == null)) return null;
  return (p.minimo != null && n < Number(p.minimo)) || (p.maximo != null && n > Number(p.maximo));
}

export type Etapa = 'inicio' | 'medio' | 'final';
export const ETAPAS: Etapa[] = ['inicio', 'medio', 'final'];
export const NOMBRE_ETAPA: Record<Etapa, string> = { inicio: 'Inicio', medio: 'Medio', final: 'Final' };

export interface AnalisisCoa {
  tipo: 'planta' | 'laboratorio';
  etapa: Etapa | null;
  laboratorio: string | null;
  numero_informe: string | null;
  fecha_muestra: string | null;
  valores: Record<string, number | boolean>;
  creado_en: string;
  /** Módulo de Calidad: un avance sin terminar y una versión ya corregida no entran al certificado. */
  id?: string; corrige_id?: string | null; parcial?: boolean | null;
}

export type Dictamen = 'conforme' | 'aceptado' | 'fuera' | 'rechazo' | 'sin_dato' | 'informativo';
export const TEXTO_DICTAMEN: Record<Dictamen, string> = {
  conforme: 'Conforme', aceptado: 'Aceptado', fuera: 'Fuera de límite', rechazo: 'Rechazo', sin_dato: 'Sin dato', informativo: 'Informativo',
};

export interface FilaCoa { parametro: string; unidad: string; especificacion: string; resultado: string; dictamen: Dictamen; nota: number | null }
export interface FilaEtapas { parametro: string; unidad: string; especificacion: string; valores: Record<Etapa, string>; dictamen: Dictamen; nota: number | null }

export interface Coa {
  planta: { fecha: string | null; filas: FilaCoa[] } | null;
  laboratorio: { fuente: string; filas: FilaCoa[] } | null;
  aflatoxinas: { filas: FilaEtapas[]; completas: boolean } | null;
  observaciones: string[];
  /** Fase 2b: % de grano C-1, C-2, C-3 del control en planta y la clase que cumplen. */
  composicion: ComposicionCoa | null;
  /** Hay resultados conformes, ninguno fuera de límite sin aceptar y nada obligatorio pendiente. */
  conforme: boolean;
  /** Parámetros obligatorios sin resultado o sin límite aprobado: no hay conformidad automática. Falta en certificados guardados antes. */
  pendientes?: string[];
  /** La plantilla autorizada no pide informe externo y no hay ninguno con resultados. */
  externoNoExigido?: boolean;
}

const cifra = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 3 });

/** Especificación sin unidad: «9 – 13», «mín. 36», «máx. 1», «No», «Sí». */
export function especificacionParametro(p: Pick<Parametro, 'tipo' | 'minimo' | 'maximo' | 'aceptado'>): string {
  if (p.tipo === 'si_no') return p.aceptado == null ? 'Informativo' : p.aceptado ? 'Sí' : 'No';
  if (p.minimo != null && p.maximo != null) return `${cifra(p.minimo)} – ${cifra(p.maximo)}`;
  if (p.maximo != null) return `máx. ${cifra(p.maximo)}`;
  if (p.minimo != null) return `mín. ${cifra(p.minimo)}`;
  return 'Informativo';
}

/** Valor sin unidad: «11,8», «Sí», «No», «—». */
export function resultadoParametro(p: Pick<Parametro, 'tipo'>, v: unknown): string {
  if (v === null || v === undefined || v === '') return '—';
  if (p.tipo === 'si_no') return v === true ? 'Sí' : 'No';
  return Number.isFinite(Number(v)) ? cifra(Number(v)) : String(v);
}

/** Los valores se guardan con el id del parámetro; los registros antiguos pueden traer el nombre. */
export function valorDe(a: AnalisisCoa | undefined, p: Pick<Parametro, 'id' | 'nombre'>): number | boolean | undefined {
  if (!a) return undefined;
  if (Object.prototype.hasOwnProperty.call(a.valores, p.id)) return a.valores[p.id];
  if (Object.prototype.hasOwnProperty.call(a.valores, p.nombre)) return a.valores[p.nombre];
  return undefined;
}

function dictamenDe(p: Parametro, v: number | boolean | undefined, liberado: boolean): Dictamen {
  if (v === undefined) return 'sin_dato';
  const fuera = fueraDeLimite(p, v);
  if (fuera === null) return 'informativo';
  if (!fuera) return 'conforme';
  if (p.retiene) return 'rechazo';
  return liberado ? 'aceptado' : 'fuera';
}

const esAflatoxina = (p: Pick<Parametro, 'nombre'>) => /aflatoxina/i.test(p.nombre);
const masReciente = (lista: AnalisisCoa[]) => [...lista].sort((a, b) => b.creado_en.localeCompare(a.creado_en));

/**
 * Arma el certificado. Vale el último control en planta y, del laboratorio, el último informe
 * que trae cada parámetro (las aflatoxinas, por etapa si el producto lleva 3 muestras).
 */
export function armarCoa({ parametros, analisis: todos, muestreoEtapas, liberado, motivoLiberacion, composicion = null }: {
  parametros: Parametro[];
  analisis: AnalisisCoa[];
  muestreoEtapas: boolean;
  liberado: boolean;
  motivoLiberacion: string | null;
  /** Composición por tamaño ya calculada (composicionCoa de composicion.ts). */
  composicion?: ComposicionCoa | null;
}): Coa {
  const activos = parametros.filter((p) => p.activo).sort((a, b) => a.orden - b.orden || a.nombre.localeCompare(b.nombre));
  const corregidos = new Set(todos.map((a) => a.corrige_id).filter(Boolean));
  const analisis = todos.filter((a) => !a.parcial && !(a.id && corregidos.has(a.id)));
  const observaciones: string[] = [];
  const pendientes: string[] = [];
  let malo = false;
  let resultados = 0;
  const anotar = (p: Parametro, v: unknown, d: Dictamen): number | null => {
    if (d === 'rechazo' || d === 'fuera') malo = true;
    if (d === 'conforme' || d === 'aceptado') resultados += 1;
    if (p.obligatorio && d === 'sin_dato') pendientes.push(`${p.nombre}: sin resultado`);
    if (p.obligatorio && d === 'informativo') pendientes.push(`${p.nombre}: sin límite aprobado`);
    if (d !== 'aceptado') return null;
    const unidad = p.unidad ? ` ${p.unidad}` : '';
    const limite = p.tipo === 'si_no' ? `debe ser ${especificacionParametro(p)}` : `${especificacionParametro(p)}${unidad}`;
    observaciones.push(`${p.nombre} ${resultadoParametro(p, v)}${unidad} (${limite}): parámetro de evaluación, aceptado${motivoLiberacion ? ` («${motivoLiberacion}»)` : ''}.`);
    return observaciones.length;
  };
  const fila = (p: Parametro, a: AnalisisCoa | undefined): FilaCoa => {
    const v = valorDe(a, p);
    const dictamen = dictamenDe(p, v, liberado);
    return { parametro: p.nombre, unidad: p.unidad ?? '—', especificacion: especificacionParametro(p), resultado: resultadoParametro(p, v), dictamen, nota: anotar(p, v, dictamen) };
  };

  // Control en planta: el último.
  const ultimoPlanta = masReciente(analisis.filter((a) => a.tipo === 'planta'))[0];
  const lab = masReciente(analisis.filter((a) => a.tipo === 'laboratorio'));
  // Lo que hoy se mide en planta pero en ese lote solo consta en un informe anterior sigue bajo el informe que lo midió.
  const soloEnInforme = new Set(activos.filter((p) => p.momento === 'planta' && !p.clase_tamano && valorDe(ultimoPlanta, p) === undefined && lab.some((a) => valorDe(a, p) !== undefined)).map((p) => p.id));
  const deplanta = activos.filter((p) => p.momento === 'planta' && !p.clase_tamano && !soloEnInforme.has(p.id));
  const planta = deplanta.length && ultimoPlanta
    ? { fecha: ultimoPlanta.fecha_muestra ?? ultimoPlanta.creado_en.slice(0, 10), filas: deplanta.map((p) => fila(p, ultimoPlanta)) }
    : null;
  if (!planta) deplanta.forEach((p) => anotar(p, undefined, 'sin_dato'));

  // Laboratorio: por parámetro, el último informe que lo trae.
  const usados = new Set<AnalisisCoa>();
  const delLab = activos.filter((p) => (p.momento === 'laboratorio' || soloEnInforme.has(p.id)) && !(muestreoEtapas && esAflatoxina(p)));
  const filasLab = delLab.map((p) => {
    const a = lab.find((x) => valorDe(x, p) !== undefined);
    if (a) usados.add(a);
    return fila(p, a);
  });
  const fuentes = [...usados].map((a) => [a.laboratorio, a.numero_informe ? `informe ${a.numero_informe}` : null].filter(Boolean).join(' · ')).filter(Boolean);
  // Un informe sin resultados no es un informe: si la plantilla no lo exige, no se muestra una tabla vacía como respaldo.
  const externoExigido = muestreoEtapas || activos.some((p) => p.momento === 'laboratorio' && p.obligatorio);
  const laboratorio = filasLab.length && (usados.size > 0 || (externoExigido && lab.length > 0)) ? { fuente: [...new Set(fuentes)].join('; '), filas: filasLab } : null;

  // Aflatoxinas en 3 muestras: la última de cada etapa.
  let aflatoxinas: Coa['aflatoxinas'] = null;
  if (muestreoEtapas) {
    const porEtapa = Object.fromEntries(ETAPAS.map((e) => [e, lab.find((a) => a.etapa === e)])) as Record<Etapa, AnalisisCoa | undefined>;
    const filas = activos.filter((p) => p.momento === 'laboratorio' && esAflatoxina(p)).map((p): FilaEtapas => {
      const dictamenes = ETAPAS.map((e) => dictamenDe(p, valorDe(porEtapa[e], p), liberado));
      const peor = (['rechazo', 'fuera', 'aceptado', 'sin_dato', 'conforme', 'informativo'] as Dictamen[]).find((d) => dictamenes.includes(d)) ?? 'sin_dato';
      const peorValor = ETAPAS.map((e) => valorDe(porEtapa[e], p)).find((v, i) => dictamenes[i] === peor);
      return {
        parametro: p.nombre, unidad: p.unidad ?? '—', especificacion: especificacionParametro(p),
        valores: Object.fromEntries(ETAPAS.map((e) => [e, resultadoParametro(p, valorDe(porEtapa[e], p))])) as Record<Etapa, string>,
        dictamen: peor, nota: anotar(p, peorValor, peor),
      };
    });
    aflatoxinas = filas.length ? { filas, completas: ETAPAS.every((e) => porEtapa[e]) } : null;
  }

  // Composición por tamaño: va aparte. Si no corresponde a la clase del lote, al liberar queda la observación.
  if (composicion?.cumple === false) {
    if (liberado) {
      observaciones.push(`Composición por tamaño ${composicion.clases.length ? `cumple ${composicion.clases.join(', ')}` : 'fuera de las presentaciones de la ficha'}; liberado como ${composicion.clase}${motivoLiberacion ? ` («${motivoLiberacion}»)` : ''}.`);
    } else {
      malo = true;
    }
  }

  return { planta, laboratorio, aflatoxinas, composicion, observaciones, pendientes, conforme: !malo && pendientes.length === 0 && resultados > 0, externoNoExigido: !externoExigido && !laboratorio };
}

/** Lo que necesita la hoja impresa del COA (panel y cliente). */
export interface DatosHojaCoa {
  numero: string | null;
  emitidoEn: string | null;
  lote: {
    id: string; codigo: string; fecha_produccion: string; vence: string | null; presentacion: string; estado: string;
    unidades_producidas: number | null; kg_producidos: number;
  };
  producto: { nombre: string; partida_arancelaria: string | null; clase_tamano?: string | null };
  ficha: { codigo: string; version: number; norma: string | null; descripcion: string | null } | null;
  liberacion: { creado_en: string; motivo: string | null; usuario: string | null } | null;
  exportador: Record<string, string>;
  coa: Coa;
  /** Producción fase 3: cuándo quedó guardado el certificado (control «Certificado congelado»). */
  congeladoEn?: string | null;
  /** Los análisis cambiaron después de guardarlo: se muestra lo guardado. */
  cambiosPosteriores?: boolean;
}
