/**
 * Documentos y expediente (reportes · R4): expedientes completos al salir de fábrica y hoy,
 * el documento que más falta por cliente y por país, y las entregadas con documentos pendientes.
 * Lo exigido sale de expediente_mision() (los mismos requisitos por cliente y destino del panel).
 */
import { PAISES } from '@reynales/shared';
import { TIPO_DOCUMENTO, type ItemExpediente, type Momento } from './documentos';

export interface DocumentoSubido {
  clave: string;
  asignacion_id: string | null;
  creado_en: string;
}

/** Una misión cuyo primer camión salió de fábrica en el período. */
export interface MisionDocumentos {
  id: string;
  codigo: string;
  etapa: string;
  cliente_id: string;
  cliente: string;
  pais: string;
  destino: string;
  /** Salida del primer camión de fábrica. */
  salida: string;
  /** Salida de cada camión del tramo 1. */
  salidaCamion: Record<string, string>;
  /** Lo exigido hoy y si ya está (expediente_mision). */
  items: ItemExpediente[];
  /** Todos los documentos subidos, también los reemplazados (para saber qué había al salir). */
  documentos: DocumentoSubido[];
}

export const nombreDoc = (clave: string) => TIPO_DOCUMENTO[clave] ?? clave;
export const nombrePais = (p: string) => PAISES[p as keyof typeof PAISES] ?? p;

/** El embarque (booking, BL) llega después de la entrega en frontera: no cuenta para «completo». */
const cuenta = (i: ItemExpediente) => i.momento !== 'embarque';

const corresponde = (d: DocumentoSubido, i: ItemExpediente) =>
  d.clave === i.documento && (i.asignacion_id == null || d.asignacion_id == null || d.asignacion_id === i.asignacion_id);

export interface AnalisisMision {
  mision: MisionDocumentos;
  entregada: boolean;
  /** Documentos de salida de fábrica que no estaban subidos cuando salió el camión. */
  faltabanAlSalir: ItemExpediente[];
  /** Exige algo para la salida de fábrica. */
  exigeAlSalir: boolean;
  completoAlSalir: boolean;
  /** Lo que falta hoy (sin contar el embarque). */
  faltanHoy: ItemExpediente[];
  completoHoy: boolean;
}

export function analizarMision(m: MisionDocumentos): AnalisisMision {
  const deSalida = m.items.filter((i) => i.momento === 'salida_fabrica');
  const faltabanAlSalir = deSalida.filter((i) => {
    const limite = (i.asignacion_id && m.salidaCamion[i.asignacion_id]) || m.salida;
    return !m.documentos.some((d) => corresponde(d, i) && d.creado_en <= limite);
  });
  const faltanHoy = m.items.filter((i) => cuenta(i) && !i.tiene);
  return {
    mision: m,
    entregada: m.etapa === 'entregado',
    faltabanAlSalir,
    exigeAlSalir: deSalida.length > 0,
    completoAlSalir: faltabanAlSalir.length === 0,
    faltanHoy,
    completoHoy: faltanHoy.length === 0,
  };
}

export interface FilaDocumento {
  documento: string;
  momento: Momento;
  /** Misiones que lo exigen. */
  exigen: number;
  faltoAlSalir: number;
  faltaHoy: number;
}

/** Cada documento exigido: en cuántas misiones faltó al salir y en cuántas falta hoy. De más a menos faltante. */
export function porDocumento(misiones: AnalisisMision[]): FilaDocumento[] {
  const mapa = new Map<string, FilaDocumento>();
  for (const a of misiones) {
    const vistos = new Set<string>();
    for (const i of a.mision.items) {
      const k = `${i.documento}|${i.momento}`;
      if (vistos.has(k)) continue;
      vistos.add(k);
      const f = mapa.get(k) ?? { documento: i.documento, momento: i.momento, exigen: 0, faltoAlSalir: 0, faltaHoy: 0 };
      f.exigen++;
      if (a.faltabanAlSalir.some((x) => x.documento === i.documento)) f.faltoAlSalir++;
      if (a.faltanHoy.some((x) => x.documento === i.documento && x.momento === i.momento)) f.faltaHoy++;
      mapa.set(k, f);
    }
  }
  return [...mapa.values()].sort((a, b) => b.faltaHoy - a.faltaHoy || b.faltoAlSalir - a.faltoAlSalir || nombreDoc(a.documento).localeCompare(nombreDoc(b.documento)));
}

export interface GrupoDocumentos {
  clave: string;
  nombre: string;
  misiones: number;
  exigenAlSalir: number;
  completasAlSalir: number;
  pendientesHoy: number;
  /** Documento que más falta (al salir o hoy) en el grupo. */
  masFalta: string | null;
}

/** Totales por cliente o por país de destino, de más a menos pendientes. */
export function documentosPor(misiones: AnalisisMision[], por: 'cliente' | 'pais'): GrupoDocumentos[] {
  const mapa = new Map<string, GrupoDocumentos & { cuenta: Map<string, number> }>();
  for (const a of misiones) {
    const clave = por === 'cliente' ? a.mision.cliente_id : a.mision.pais;
    const nombre = por === 'cliente' ? a.mision.cliente : nombrePais(a.mision.pais);
    const g = mapa.get(clave) ?? { clave, nombre, misiones: 0, exigenAlSalir: 0, completasAlSalir: 0, pendientesHoy: 0, masFalta: null, cuenta: new Map() };
    g.misiones++;
    if (a.exigeAlSalir) {
      g.exigenAlSalir++;
      if (a.completoAlSalir) g.completasAlSalir++;
    }
    if (!a.completoHoy) g.pendientesHoy++;
    for (const d of new Set([...a.faltabanAlSalir, ...a.faltanHoy].map((i) => i.documento))) g.cuenta.set(d, (g.cuenta.get(d) ?? 0) + 1);
    mapa.set(clave, g);
  }
  return [...mapa.values()].map(({ cuenta, ...g }) => ({
    ...g,
    masFalta: [...cuenta.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0]?.[0] ?? null,
  })).sort((a, b) => b.pendientesHoy - a.pendientesHoy || (b.exigenAlSalir - b.completasAlSalir) - (a.exigenAlSalir - a.completasAlSalir) || a.nombre.localeCompare(b.nombre));
}

export function resumirDocumentos(misiones: AnalisisMision[]) {
  const conSalida = misiones.filter((a) => a.exigeAlSalir);
  const entregadas = misiones.filter((a) => a.entregada);
  const filas = porDocumento(misiones);
  const peor = filas.find((f) => f.faltaHoy > 0 || f.faltoAlSalir > 0) ?? null;
  return {
    misiones: misiones.length,
    exigenAlSalir: conSalida.length,
    completasAlSalir: conSalida.filter((a) => a.completoAlSalir).length,
    pctAlSalir: conSalida.length ? conSalida.filter((a) => a.completoAlSalir).length / conSalida.length : null,
    entregadas: entregadas.length,
    entregadasCompletas: entregadas.filter((a) => a.completoHoy).length,
    pctEntregadas: entregadas.length ? entregadas.filter((a) => a.completoHoy).length / entregadas.length : null,
    entregadasPendientes: entregadas.filter((a) => !a.completoHoy).length,
    enCursoPendientes: misiones.filter((a) => !a.entregada && !a.completoHoy).length,
    documentosFaltantesHoy: misiones.reduce((t, a) => t + a.faltanHoy.length, 0),
    masFalta: peor ? peor.documento : null,
  };
}
