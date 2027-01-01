/**
 * Análisis de planta (AN-08, Yacuiba): textos y cuentas de las seis vistas.
 * Funciones puras. Las reglas que valen son las de la base (migración 20280903000100): aquí se repiten para avisar antes de enviar.
 */
export const VISTAS_ANALISIS = [
  { n: 1, href: '/calidad/recepcion', clave: 'AN-01', texto: 'Recepción' },
  { n: 2, href: '/calidad/proceso', clave: 'AN-02', texto: 'Proceso' },
  { n: 3, href: '/calidad/terminado', clave: 'AN-03', texto: 'Producto terminado' },
  { n: 4, href: '/calidad/laboratorio', clave: 'AN-04', texto: 'Laboratorio' },
  { n: 5, href: '/calidad/historial', clave: 'AN-05', texto: 'Historial' },
  { n: 6, href: '/calidad/fichas', clave: 'AN-06', texto: 'Fichas técnicas' },
] as const;

/** «38.000 kg»; sin dato no es cero. */
export const kilos = (n: number | string | null | undefined, max = 1): string => (n === null || n === undefined || n === '' || !Number.isFinite(Number(n)) ? 'Sin dato' : `${Number(n).toLocaleString('de-DE', { maximumFractionDigits: max })} kg`);
export const numero = (n: number | string | null | undefined, max = 4): string => (n === null || n === undefined || n === '' ? '—' : Number(n).toLocaleString('de-DE', { maximumFractionDigits: max }));

/** «31/12/2026 · 17:27», hora de Bolivia. */
export function momento(iso: string | null | undefined): string {
  if (!iso) return '—';
  if (/^\d{4}-\d{2}-\d{2}$/.test(iso)) return iso.split('-').reverse().join('/');
  const l = new Date(Date.parse(iso) - 4 * 3_600_000).toISOString();
  return `${l.slice(0, 10).split('-').reverse().join('/')} · ${l.slice(11, 16)}`;
}
export const dia = (iso: string | null | undefined) => momento(iso).slice(0, 10);
/** Hora de Bolivia para un campo de fecha y hora, y de vuelta. */
export const ahoraBo = (atrasMin = 0) => new Date(Date.now() - 4 * 3_600_000 - atrasMin * 60_000).toISOString().slice(0, 16);
export const aIso = (local: string) => (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(local) ? `${local.slice(0, 16)}:00-04:00` : '');
export const aLocal = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 16);

/** «12,5» → 12.5. null si está vacío; NaN si no es un número. */
export function leer(t: string | null | undefined): number | null {
  const s = (t ?? '').trim();
  if (!s) return null;
  return /^\d+([.,]\d+)?$/.test(s) ? Number(s.replace(',', '.')) : NaN;
}

/** Qué pasa con la hora de la toma. Tardía pide el motivo; futura no vale. */
export function horaToma(local: string, ahora: number, tolerancia: number): 'falta' | 'futura' | 'tardia' | 'ok' {
  const i = aIso(local);
  if (!i) return 'falta';
  const min = (ahora - Date.parse(i)) / 60_000;
  return min < -1 ? 'futura' : min > tolerancia ? 'tardia' : 'ok';
}
export function errorToma(local: string, tardio: string, tolerancia: number, desde?: string | null): string | null {
  const s = horaToma(local, Date.now(), tolerancia);
  if (s === 'falta') return 'Indique la fecha y la hora de la muestra.';
  if (s === 'futura') return 'La hora de la muestra no puede ser futura.';
  if (desde && Date.parse(aIso(local)) < Date.parse(desde) - 60_000) return 'La muestra no puede ser anterior a su origen.';
  if (s === 'tardia' && tardio.trim().length < 5) return 'El registro es tardío: escriba el motivo.';
  return null;
}

export interface Pesos { total: string; [clave: string]: string }
/**
 * Composición por pesos: las fracciones no pasan del total y, si se pide exacta, lo completan.
 * Un campo vacío queda pendiente: no se toma como cero.
 */
export function revisarPesos(p: Record<string, string>, claves: string[], exacta: boolean): { error: string | null; total: number; suma: number; pct: Record<string, number> } {
  const total = leer(p.total); const v = claves.map((k) => [k, leer(p[k])] as const);
  const suma = Math.round(v.reduce((s, [, n]) => s + (n && Number.isFinite(n) ? n : 0), 0) * 1000) / 1000;
  const pct = Object.fromEntries(v.filter(([, n]) => n !== null && Number.isFinite(n) && total && total > 0).map(([k, n]) => [k, (100 * n!) / total!]));
  const r = (error: string | null) => ({ error, total: total && Number.isFinite(total) ? total : 0, suma, pct });
  if (total === null) return r('Escriba el peso de la muestra.');
  if (!Number.isFinite(total) || total <= 0) return r('El peso de la muestra no es válido.');
  if (v.some(([, n]) => n !== null && !Number.isFinite(n))) return r('Hay un peso que no es un número.');
  if (exacta && v.some(([, n]) => n === null)) return r('Complete todos los pesos. Use 0 solo si lo comprobó.');
  if (suma > total + 0.0005) return r(`Los pesos suman ${numero(suma)} g y la muestra pesó ${numero(total)} g.`);
  if (exacta && Math.abs(suma - total) > 0.0005) return r(`Faltan ${numero(Math.round((total - suma) * 1000) / 1000)} g para completar la muestra.`);
  return r(null);
}

/** Clase de soya para leche según su composición (igual que ana__clase). */
export function claseDe(c1: number, c2: number, c3: number): string {
  if (c1 > 80) return 'C-1';
  if (c2 > 80) return 'C-2';
  if (c3 > 80) return 'C-3';
  const x = [c1 + c2 >= 70 && c1 !== c2 ? (c1 > c2 ? 'C-1:C-2' : 'C-2:C-1') : null, c2 + c3 >= 80 && c3 <= 30 ? 'C-2:C-3' : null].filter((t): t is string => !!t);
  return x.length === 0 ? 'Sin clase' : x.length === 1 ? x[0]! : 'Revisión por coincidencia';
}

/** «≤ 13 %», «0,05 a 0,20 ΔpH», «Adecuado» o «Sin límite aprobado». */
export function limite(p: { minimo?: number | null; maximo?: number | null; aceptado?: boolean | null; unidad?: string | null; tipo?: string | null }): string {
  const u = p.unidad ? ` ${p.unidad}` : '';
  if (p.aceptado !== null && p.aceptado !== undefined) return p.aceptado ? 'Sí' : 'No';
  if (p.minimo != null && p.maximo != null) return `${numero(p.minimo)} a ${numero(p.maximo)}${u}`;
  if (p.maximo != null) return `≤ ${numero(p.maximo)}${u}`;
  if (p.minimo != null) return `≥ ${numero(p.minimo)}${u}`;
  return 'Sin límite aprobado';
}
export function fueraDe(p: { minimo?: number | null; maximo?: number | null; aceptado?: boolean | null; tipo?: string | null }, v: number | boolean | null): boolean {
  if (v === null) return false;
  if (typeof v === 'boolean') return p.aceptado != null && v !== p.aceptado;
  return (p.minimo != null && v < p.minimo) || (p.maximo != null && v > p.maximo);
}
export const valorTexto = (v: unknown, unidad?: string | null) => (v === null || v === undefined || v === '' ? 'Sin dato' : typeof v === 'boolean' ? (v ? 'Sí' : 'No') : `${numero(v as number)}${unidad ? ` ${unidad}` : ''}`);

/** Color de la etiqueta por estado: el rojo es solo para lo retenido, rechazado o fuera de límite. */
export function clase(estado: string): string {
  if (/^Liberado histórico/.test(estado)) return 'tag light';
  if (/^(Retenido|Rechazado|Rechazada|Fuera de límite|Anulado|Vencida|Retenida|Crudo|Desviada|Retener)/.test(estado)) return 'tag bad';
  if (/^(Liberado$|Liberado vigente|Liberada|Aceptado$|Conforme|Vigente|Emitido|Adecuado|Validado|Sin observaciones|Al día|Completo|Salida registrada)/.test(estado)) return 'tag';
  if (/^(Histórico|Histórica|Sustituido|Documental|Control interno|Parada|Cerrado|Sin exigir|Informativo|No exigido|Archivada|Anterior a Portería)/.test(estado)) return 'tag light';
  return 'note';
}

export const sinTilde = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
export const coincide = (q: string, ...partes: (string | null | undefined)[]) => { const x = sinTilde(q.trim()); return !x || sinTilde(partes.filter(Boolean).join(' ')).includes(x); };

export const NOMBRE_DICTAMEN: Record<string, string> = { liberado: 'Liberado', restringido: 'Restringido', contramuestra: 'Contramuestra solicitada', reproceso: 'Reproceso', rechazado: 'Rechazado', retenido: 'Retenido', evaluacion: 'Vuelve a evaluación', revisado: 'Liberación revisada' };

// ── Situación e incidencias (AN-08.1) ───────────────────────────────────────────────────────────────────────────────
/** Por qué un lote liberado pide revisión. «revision» la resuelve Calidad por escrito; «evidencia» exige el dato que falta. Puede venir de su lote de silo. */
export interface MotivoRevision { motivo: string; resuelve: 'revision' | 'evidencia'; lote_id: string; lote: string }
export interface Liberacion { en: string | null; usuario: string | null; motivo: string | null; automatico: boolean; historica: boolean; revisada: { en: string; usuario: string | null; motivo: string } | null }
/** Hay evidencia propia que falta, viene del silo o basta con la revisión escrita. */
export function revisionPosible(r: MotivoRevision[], lote: string): { puede: boolean; porque: string | null; silo: MotivoRevision | null } {
  const silo = r.find((x) => x.lote_id !== lote) ?? null;
  if (r.some((x) => x.lote_id === lote && x.resuelve === 'evidencia')) return { puede: false, porque: 'Falta evidencia. Una confirmación no la reemplaza.', silo };
  if (silo) return { puede: false, porque: `Primero se resuelve en su lote de silo ${silo.lote}.`, silo };
  return { puede: r.length > 0, porque: null, silo };
}
export type CategoriaIncidencia = 'operativa' | 'documental' | 'cobertura';
export const CATEGORIAS: [CategoriaIncidencia, string, string][] = [['operativa', 'Operativas', 'Hechos que se contrastan o resuelven en planta.'], ['documental', 'Documentación', 'Falta respaldo o un dato del registro.'], ['cobertura', 'Cobertura', 'El análisis no cubre lo que hay en existencia.']];
export const categoriaDe = (i: { categoria?: CategoriaIncidencia }): CategoriaIncidencia => i.categoria ?? 'operativa';
/** «0 operativas · 2 de documentación · 1 de cobertura». El cero operativo se dice si hay otros requisitos pendientes. */
export function textoIncidencias(i: { categoria?: CategoriaIncidencia }[]): string {
  if (!i.length) return 'Sin incidencias abiertas';
  const n = (c: CategoriaIncidencia) => i.filter((x) => categoriaDe(x) === c).length; const o = n('operativa');
  return [`${o} ${o === 1 ? 'operativa' : 'operativas'}`, n('documental') ? `${n('documental')} de documentación` : null, n('cobertura') ? `${n('cobertura')} de cobertura` : null].filter(Boolean).join(' · ');
}
export const METODO_CONSUMO = { pesado: 'Pesado', contado: 'Contado', declarado: 'Declarado', estimado: 'Estimado', sin_respaldo: 'Sin respaldo' } as const;
/** Diferencia entre lo consumido y lo que los registros explican. Nunca se llama merma. */
export function balanceJornada(j: { consumo_kg: number; producto_kg: number; subproducto_kg: number }): number { return Math.round((Number(j.consumo_kg) - Number(j.producto_kg) - Number(j.subproducto_kg)) * 1000) / 1000; }

/** Los cuatro puntos de «Revisión para dictamen». Cada requisito de la base cae en uno y solo uno. */
export type Punto = 'proceso' | 'producto' | 'documento' | 'cobertura';
export interface RequisitoLote { requisito: string; cumple: boolean; exige_motivo: boolean }
export function puntoDe(requisito: string): Punto {
  if (/rojo fenol|«Crudo»|Desviaciones de proceso|Muestras de sus turnos|Calidad confirmó la retención|Recepción de origen/i.test(requisito)) return 'proceso';
  if (/^(Informe|Contramuestra pendiente|Aflatoxinas: muestras|Análisis nuevo posterior al reproceso)/i.test(requisito)) return 'documento';
  if (/cubre la producción|fracciones|Lotes? de silo de origen|posteriores a la última producción/i.test(requisito)) return 'cobertura';
  return 'producto';
}
/** Un requisito sin cumplir, dicho como lo que falta: la base los nombra ya cumplidos. */
const FALTA: Record<string, string> = {
  'La muestra cubre la producción vigente del lote': 'Falta una muestra que cubra la producción vigente', 'Informe del laboratorio': 'Falta el informe del laboratorio', 'Informe externo con resultados y respaldo': 'Falta el informe externo con resultados y respaldo',
  'Control físico en planta': 'Falta el control físico en planta', 'Al menos una prueba de rojo fenol': 'Falta una prueba de rojo fenol', 'Ninguna prueba «Crudo» sin resolver': 'Hay una prueba «Crudo» sin resolver', 'Desviaciones de proceso cerradas por Calidad': 'Hay desviaciones de proceso abiertas',
  'Muestras de sus turnos vinculadas a un lote': 'Hay muestras de sus turnos sin vincular', 'Control de planta completo': 'Falta completar el control de planta',
  'Ningún valor de rechazo fuera de límite': 'Hay un valor de rechazo fuera de límite', 'Valores dentro de límite': 'Hay valores fuera de límite', 'Valores de evaluación dentro de límite': 'Hay valores por evaluar fuera de límite', 'Análisis del aditivo (laboratorio o planta)': 'Falta el análisis del aditivo',
};
export const loQueFalta = (r: string): string => FALTA[r] ?? r.replace(/^Control de planta completo: falta /, 'Falta en el control de planta: ').replace(/^Informe externo con resultados y respaldo: falta /, 'Falta en el informe externo: ');
/** Lo que falta en un punto; una lista vacía significa que está completo. */
export const faltaEn = (r: RequisitoLote[], p: Punto) => r.filter((x) => !x.cumple && puntoDe(x.requisito) === p);
/** Se puede dictaminar: solo quedan puntos que se resuelven con un fundamento escrito. */
export const listoParaDictaminar = (r: RequisitoLote[]) => r.length > 0 && r.every((x) => x.cumple || x.exige_motivo);

/** Una muestra tal como la devuelve ana__muestra. */
export interface MuestraLab {
  id: string; codigo: string; referencia: string; lote_id: string; fraccion_id: string | null; etapa: string | null; tomada_en: string; tardio_motivo: string | null; cubre_lote: boolean; cobertura_nota: string | null; kg: number; vigente: boolean; contramuestra_de: string | null; motivo: string | null;
  archivada_en: string | null; archivada_motivo: string | null; usuario: string | null; creado_en: string; envio: { laboratorio: string; enviado_en: string; entrega_prevista: string | null; usuario: string | null } | null;
  informe: { id: string; numero: string; version: number; fecha: string; validado_en: string | null; fuera_limite: string[]; fuera_rechazo: string[]; valores: Record<string, number | boolean>; limites: LimiteMuestra[] } | null;
}
export interface LimiteMuestra { id: string; nombre: string; unidad: string | null; minimo: number | null; maximo: number | null; aceptado: boolean | null; obligatorio: boolean; retiene?: boolean; referencia?: string | null }

/** Conclusión de una muestra frente a los límites con que se registró. Sin límite aprobado no hay conformidad automática. */
export function conclusion(limites: LimiteMuestra[], valores: Record<string, number | boolean>): 'Documental' | 'Sin límite aprobado' | 'Fuera de límite' | 'Incompleto' | 'Conforme' | 'Límites no conservados' {
  const v = (l: LimiteMuestra) => valores[l.id] ?? null;
  if (!Object.keys(valores).length) return 'Documental';
  if (!limites.length) return 'Límites no conservados';
  if (limites.some((l) => fueraDe(l, v(l)))) return 'Fuera de límite';
  if (limites.some((l) => l.obligatorio && v(l) === null)) return 'Incompleto';
  if (limites.some((l) => l.obligatorio && l.minimo == null && l.maximo == null && l.aceptado == null)) return 'Sin límite aprobado';
  return 'Conforme';
}
/** Dónde está una muestra: del envío al resultado. «hoy» en AAAA-MM-DD, hora de Bolivia. */
export function estadoMuestra(m: MuestraLab, hoy: string): string {
  if (m.informe) { const c = conclusion(m.informe.limites, m.informe.valores); return c === 'Conforme' && (!m.vigente || (!m.cubre_lote && !m.fraccion_id)) ? 'Revisar alcance' : c; }
  if (!m.envio) return 'Por enviar';
  return m.envio.entrega_prevista && m.envio.entrega_prevista < hoy ? 'Vencida' : 'En laboratorio';
}

/** Tres preguntas distintas de un certificado: qué dio el análisis, si su respaldo está completo y si se puede emitir. Un buen resultado no responde las otras dos. */
export function tresDelCertificado(e: { obligatorio: boolean; valor: unknown; dictamen: string }[], falta: string[], faltaInforme: string[]): { resultado: string; respaldo: string; aptitud: string } {
  const malo = e.some((x) => x.dictamen === 'evaluacion' || x.dictamen === 'rechazo'); const sin = e.some((x) => x.obligatorio && (x.valor === null || x.valor === undefined));
  return { resultado: !e.some((x) => x.valor !== null && x.valor !== undefined) ? 'Sin resultados' : malo ? 'Fuera de límite' : sin ? 'Incompleto' : e.some((x) => x.dictamen === 'sin_limite') ? 'Sin límite aprobado' : 'Conforme',
    respaldo: faltaInforme.length || falta.some((x) => /informe|muestra/i.test(x)) ? 'Incompleto' : 'Completo', aptitud: falta.length ? 'Pendiente' : 'Completo' };
}

// ── Fichas técnicas ─────────────────────────────────────────────────────────────────────────────────────────────────
export type EtapaFicha = 'recepcion' | 'proceso' | 'planta' | 'laboratorio';
export interface ParametroFicha {
  clave: string; etapa: EtapaFicha; nombre: string; unidad: string | null; tipo: 'numero' | 'si_no' | 'proceso'; minimo: number | null; maximo: number | null; aceptado: boolean | null; exigencia: 'obligatorio' | 'opcional' | 'condicional'; accion: 'retener' | 'evaluar' | 'informativo';
  frecuencia: string; intervalo: number | null; en_certificado: boolean; metodo: string | null; base: string; muestra: string | null; decimales: number | null; fuente: string | null; clase_tamano: string | null;
}
export interface CondicionFicha { tipo: 'Cliente' | 'Contrato' | 'Destino'; quien: string; clave: string; etapa: EtapaFicha; nombre?: string; unidad?: string | null; minimo: number | null; maximo: number | null; respaldo: string; ref_tipo?: 'cliente' | 'pedido' | 'cotizacion' | 'destino'; ref_id?: string }
/** Lo que pide un cliente, contrato o destino por encima de la ficha, medido en un lote. `falta` nulo: lo cumple con respaldo. */
export type AptitudPedido = CondicionFicha & { falta: string | null };
export interface DefinicionFicha { parametros: ParametroFicha[]; condiciones: CondicionFicha[] }

export const criterio = (p: Pick<ParametroFicha, 'tipo' | 'minimo' | 'maximo' | 'aceptado' | 'unidad' | 'intervalo'>): string => (p.tipo === 'proceso' ? (p.intervalo ? `${p.intervalo} min` : 'Por definir') : p.aceptado === null && p.minimo === null && p.maximo === null ? 'Sin límite' : limite(p));
export const sinLimite = (p: ParametroFicha) => p.tipo !== 'proceso' && !p.clase_tamano && p.minimo === null && p.maximo === null && p.aceptado === null;
/** Parámetros obligatorios que todavía no tienen criterio aprobado: con ellos no hay conformidad automática. */
export const faltanCriterios = (d: DefinicionFicha) => d.parametros.filter((p) => p.exigencia === 'obligatorio' && (sinLimite(p) || (p.tipo === 'proceso' && !p.intervalo)));
/** Qué impide cada criterio que falta en una ficha vigente: un límite detiene la conformidad y el certificado; una frecuencia, solo la comprobación de los controles. */
export function efectoFicha(d: DefinicionFicha): { falta: string; efecto: string }[] {
  const lista = (x: ParametroFicha[]) => x.map((p) => p.nombre).join(', ').replace(/, ([^,]*)$/, ' y $1'); const f = faltanCriterios(d); const lim = f.filter(sinLimite), fre = f.filter((p) => !sinLimite(p));
  return [...(lim.length ? [{ falta: `${lista(lim)}: sin límite aprobado`, efecto: 'La simulación no puede dar conformidad, el certificado no se emite y los lotes liberados piden revisión antes de un nuevo despacho.' }] : []),
    ...(fre.length ? [{ falta: `${lista(fre)}: sin frecuencia aprobada`, efecto: 'No se puede comprobar si se omitió algún control. No impide simular ni emitir.' }] : [])];
}
/** Qué diría la ficha de un valor. No crea resultados ni dictámenes. */
export function simular(p: ParametroFicha, v: number | boolean | null): string {
  if (v === null) return p.exigencia === 'obligatorio' ? 'Falta resultado' : 'No exigido';
  if (sinLimite(p)) return p.exigencia === 'obligatorio' ? 'Falta límite' : 'Informativo';
  return fueraDe(p, v) ? { retener: 'Retener', evaluar: 'Evaluar', informativo: 'Informativo' }[p.accion] : 'Conforme';
}
const clavePar = (p: { etapa: string; clave: string }) => `${p.etapa}:${p.clave}`;
/** Parámetros que cambian entre dos versiones, con el criterio anterior. */
export function cambiosFicha(nueva: DefinicionFicha, antes: DefinicionFicha | null): { p: ParametroFicha; antes: ParametroFicha | null; retirado: boolean }[] {
  const a = new Map((antes?.parametros ?? []).map((p) => [clavePar(p), p])); const n = new Set(nueva.parametros.map(clavePar)); const iguales = (x: ParametroFicha, y: ParametroFicha) => (Object.keys(x) as (keyof ParametroFicha)[]).every((k) => (x[k] ?? null) === (y[k] ?? null));
  return [...nueva.parametros.filter((p) => { const x = a.get(clavePar(p)); return !x || !iguales(p, x); }).map((p) => ({ p, antes: a.get(clavePar(p)) ?? null, retirado: false })), ...(antes?.parametros ?? []).filter((p) => !n.has(clavePar(p))).map((p) => ({ p, antes: p, retirado: true }))];
}
