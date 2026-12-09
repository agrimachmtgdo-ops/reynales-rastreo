/** Tiempos y esperas (ola 2, entrega 3): tipos y cálculos puros. Todo en horas. */
import { horasEntre, mediana, peor10 } from './reportes';

export interface CamionTiempos {
  id: string;
  mision_id: string;
  mision: string;
  cliente_id: string;
  cliente: string;
  transportista_id: string;
  transportista: string;
  placa: string;
  tramo: number;
  ultimoTramo: boolean;
  llegada_fabrica: string | null;
  inicio_carga: string | null;
  fin_carga: string | null;
  salida: string | null;
  llega_frontera: string | null;
  cruza_frontera: string | null;
  /** Paso de frontera (nombre), canal y levante de aduana (entrega 5). */
  frontera: string | null;
  canal: string | null;
  levante: string | null;
  llegada_destino: string | null;
  entrega: string | null;
}

export interface Medidas {
  /** Llegada a fábrica → inicio de carga (inspección aprobada). */
  esperaFabrica: number | null;
  /** Inicio → cierre de carga con precinto. */
  carga: number | null;
  /** Cierre de carga → salida de fábrica. */
  despacho: number | null;
  /** Llegada a frontera → cruce. */
  frontera: number | null;
  /** Llegada a frontera → levante de aduana. */
  aduana: number | null;
  /** Salida → llegada a destino (último tramo). */
  viaje: number | null;
  /** Llegada a destino → entrega (descarga y espera en el cliente). */
  esperaDestino: number | null;
}

function inicioEsperaDestino(c: CamionTiempos): string | null {
  if (!c.llegada_destino) return null;
  return c.cruza_frontera && c.cruza_frontera > c.llegada_destino ? c.cruza_frontera : c.llegada_destino;
}

export function medir(c: CamionTiempos): Medidas {
  const fabrica = c.tramo === 1;
  const carga = fabrica && c.inicio_carga && c.fin_carga && c.fin_carga > c.inicio_carga ? horasEntre(c.inicio_carga, c.fin_carga) : null;
  return {
    esperaFabrica: fabrica ? horasEntre(c.llegada_fabrica, c.inicio_carga) : null,
    carga,
    despacho: fabrica ? horasEntre(c.fin_carga, c.salida) : null,
    frontera: horasEntre(c.llega_frontera, c.cruza_frontera),
    aduana: horasEntre(c.llega_frontera, c.levante),
    viaje: c.ultimoTramo ? horasEntre(c.salida, c.llegada_destino) : null,
    // R2a (LOG-R10): si el destino está en la frontera (CPT Desaguadero), la espera en destino
    // empieza después del cruce, para no contar dos veces el tiempo de frontera.
    esperaDestino: c.ultimoTramo ? horasEntre(inicioEsperaDestino(c), c.entrega) : null,
  };
}

export type ClaveMedida = keyof Medidas;
export const MEDIDAS: { clave: ClaveMedida; nombre: string }[] = [
  { clave: 'esperaFabrica', nombre: 'Espera en fábrica' },
  { clave: 'carga', nombre: 'Carga' },
  { clave: 'despacho', nombre: 'Cierre → salida' },
  { clave: 'frontera', nombre: 'Frontera' },
  { clave: 'aduana', nombre: 'Hasta el levante' },
  { clave: 'viaje', nombre: 'Viaje hasta destino' },
  { clave: 'esperaDestino', nombre: 'Espera en destino' },
];

export interface Estadistica { n: number; mediana: number | null; peor10: number | null }
const estad = (v: (number | null)[]): Estadistica => {
  const x = v.filter((n): n is number => n != null);
  return { n: x.length, mediana: mediana(x), peor10: peor10(x) };
};

export interface GrupoTiempos { id: string; nombre: string; camiones: number; medidas: Record<ClaveMedida, Estadistica>; canales: Record<'verde' | 'amarillo' | 'rojo', number> }

export function agrupar(camiones: CamionTiempos[], por: 'transportista' | 'cliente' | 'frontera'): GrupoTiempos[] {
  const grupos = new Map<string, { nombre: string; filas: { c: CamionTiempos; m: Medidas }[] }>();
  for (const c of camiones) {
    if (por === 'frontera' && !c.frontera) continue;
    const id = por === 'transportista' ? c.transportista_id : por === 'cliente' ? c.cliente_id : c.frontera!;
    const nombre = por === 'transportista' ? c.transportista : por === 'cliente' ? c.cliente : c.frontera!;
    const g = grupos.get(id) ?? { nombre, filas: [] };
    g.filas.push({ c, m: medir(c) });
    grupos.set(id, g);
  }
  return [...grupos].map(([id, g]) => ({
    id, nombre: g.nombre, camiones: g.filas.length,
    canales: {
      verde: g.filas.filter((f) => f.c.canal === 'verde').length,
      amarillo: g.filas.filter((f) => f.c.canal === 'amarillo').length,
      rojo: g.filas.filter((f) => f.c.canal === 'rojo').length,
    },
    medidas: Object.fromEntries(MEDIDAS.map(({ clave }) => [clave, estad(g.filas.map((f) => f.m[clave]))])) as Record<ClaveMedida, Estadistica>,
  })).sort((a, b) => b.camiones - a.camiones || a.nombre.localeCompare(b.nombre));
}

export function resumirTiempos(camiones: CamionTiempos[]) {
  const m = camiones.map(medir);
  const finales = camiones.filter((c) => c.ultimoTramo && c.entrega);
  return {
    camiones: camiones.length,
    medidas: Object.fromEntries(MEDIDAS.map(({ clave }) => [clave, estad(m.map((x) => x[clave]))])) as Record<ClaveMedida, Estadistica>,
    entregados: finales.length,
    conLlegada: finales.filter((c) => c.llegada_destino).length,
    sinLlegadaFabrica: camiones.filter((c) => c.tramo === 1 && c.salida && !c.llegada_fabrica).length,
    deFabrica: camiones.filter((c) => c.tramo === 1 && c.salida).length,
  };
}

export interface EsperaLarga { camion: CamionTiempos; donde: 'fábrica' | 'destino'; horas: number }

/** Las esperas más largas del período (fábrica y destino), para revisarlas una por una. */
export function esperasLargas(camiones: CamionTiempos[], maximo = 10): EsperaLarga[] {
  const out: EsperaLarga[] = [];
  for (const c of camiones) {
    const m = medir(c);
    if (m.esperaFabrica != null) out.push({ camion: c, donde: 'fábrica', horas: m.esperaFabrica });
    if (m.esperaDestino != null) out.push({ camion: c, donde: 'destino', horas: m.esperaDestino });
  }
  return out.sort((a, b) => b.horas - a.horas).slice(0, maximo);
}
