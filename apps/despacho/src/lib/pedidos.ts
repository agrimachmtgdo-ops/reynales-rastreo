/** Pedidos de clientes: tipos, nombres que ve el usuario y cálculos simples. */

export const INCOTERMS = ['EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF'] as const;
export type Incoterm = (typeof INCOTERMS)[number];

export const ESTADO_PEDIDO: Record<string, string> = {
  borrador: 'Borrador',
  confirmado: 'Confirmado',
  en_ejecucion: 'En ejecución',
  cumplido: 'Cumplido',
  cancelado: 'Cancelado',
};
export const ESTADO_ENVIO: Record<string, string> = {
  planificado: 'Planificado',
  pendiente: 'Confirmado',
  en_curso: 'En curso',
  cumplido: 'Cumplido',
  cancelado: 'Cancelado',
};
export const CAUSAS: { id: string; nombre: string }[] = [
  { id: 'cliente', nombre: 'Pedido del cliente' },
  { id: 'produccion', nombre: 'Producción (falta de producto)' },
  { id: 'transporte', nombre: 'Transporte (sin camión)' },
  { id: 'aduana', nombre: 'Aduana o documentos' },
  { id: 'clima_via', nombre: 'Clima o bloqueo de vía' },
  { id: 'otra', nombre: 'Otra (explique en la nota)' },
];
export const nombreCausa = (c: string) => CAUSAS.find((x) => x.id === c)?.nombre ?? MOTIVOS_CIERRE.find((x) => x.id === c)?.nombre ?? c;

/** Motivos para cerrar un pedido con lo entregado (el saldo no se despacha). */
export const MOTIVOS_CIERRE: { id: string; nombre: string }[] = [
  { id: 'cliente_acepta_saldo', nombre: 'El cliente acepta lo entregado' },
  { id: 'saldo_anulado', nombre: 'Saldo anulado (no se despachará)' },
  { id: 'otro', nombre: 'Otro (explique en la nota)' },
];

/** Nombre del estado del pedido; un pedido cerrado a mano con saldo se ve como tal. */
export function nombreEstadoPedido(estado: string, cerradoEn?: string | null): string {
  if (estado === 'cumplido' && cerradoEn) return 'Cerrado con saldo';
  return ESTADO_PEDIDO[estado] ?? estado;
}

/** Dónde se mide el cumplimiento según el Incoterm: al cargar (EXW) o al entregar en el destino. */
export function hitoPorIncoterm(incoterm: string | null | undefined): 'carga' | 'entrega' {
  return incoterm?.toUpperCase() === 'EXW' ? 'carga' : 'entrega';
}
export const NOMBRE_HITO: Record<string, string> = {
  carga: 'al cargar en fábrica',
  entrega: 'al entregar en el destino',
};

export interface EnvioPedido {
  id: string;
  numero: number;
  toneladas: number;
  fecha_carga_planificada: string | null;
  entrega_comprometida: string | null;
  entrega_vigente: string;
  estado: string;
  camiones_necesarios?: number | null;
}

/** Fecha AAAA-MM-DD como «10/12/2026» (sin cambiar de día por la zona horaria). */
export function formatoFecha(f: string | null | undefined): string {
  if (!f) return '—';
  const [a, m, d] = f.slice(0, 10).split('-');
  return `${d}/${m}/${a}`;
}

export const formatoToneladas = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })} t`;

/** Suma de toneladas de los envíos que no están cancelados. */
export function toneladasVivas(envios: Pick<EnvioPedido, 'toneladas' | 'estado'>[]): number {
  return envios.filter((e) => e.estado !== 'cancelado').reduce((s, e) => s + Number(e.toneladas), 0);
}

/** Próxima entrega pendiente (la fecha vigente más cercana). */
export function proximaEntrega(envios: Pick<EnvioPedido, 'entrega_vigente' | 'estado'>[]): string | null {
  return envios.filter((e) => e.estado === 'planificado' || e.estado === 'pendiente' || e.estado === 'en_curso')
    .map((e) => e.entrega_vigente).sort().at(0) ?? null;
}

/** Lo programado puede superar lo pedido hasta 3 % (peso real de cada camión). */
export const TOLERANCIA = 0.03;
/** Toneladas que suele llevar un camión (para estimar cuántos camiones lleva un envío). */
export const TONELADAS_POR_CAMION = 29;

export const plural = (n: number, uno: string, varios: string) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })} ${n === 1 ? uno : varios}`;

/** Suma días a una fecha AAAA-MM-DD. */
export function sumarDias(fecha: string, dias: number): string {
  const d = new Date(`${fecha}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

/**
 * Reparte unas toneladas en camiones con carga pareja: los menos camiones posibles sin pasar
 * en más de 5 % la capacidad indicada (ej. 150 t a 29 t → 5 camiones de 30 t; 100 t → 4 de 25 t).
 */
export function dividirEnCamiones(total: number, porCamion: number, primeraEntrega: string, cadaDias: number) {
  if (!(total > 0) || !(porCamion > 0) || !primeraEntrega) return [];
  const n = Math.max(1, Math.ceil(total / (porCamion * 1.05) - 1e-9));
  const base = Math.floor((total / n) * 100) / 100;
  const ultimo = Math.round((total - base * (n - 1)) * 100) / 100; // el último absorbe los centésimos
  return Array.from({ length: n }, (_, i) => ({
    toneladas: i === n - 1 ? ultimo : base,
    entrega: sumarDias(primeraEntrega, i * Math.max(0, cadaDias)),
  }));
}

/**
 * Camión de la misión de un envío. El tramo 1 sale de fábrica; con transbordo, los camiones del último
 * tramo son los que entregan al cliente (con sus toneladas declaradas).
 * ticket_balanza / peso_bruto_kg dicen si el peso del tramo 1 salió de la balanza; sin ellos,
 * toneladas_cargadas es lo previsto al armar la misión.
 */
export interface CamionDespacho {
  etapa: string;
  toneladas_cargadas: number | null;
  tramo?: number | null;
  toneladas_declaradas?: number | null;
  ticket_balanza?: string | null;
  peso_bruto_kg?: number | null;
}

/**
 * Viajes de camión de un período: cada día se redondea hacia arriba por separado, porque lo que falta para llenar un
 * camión de hoy no se completa con la carga de otro día. Dividir el total del período da de menos.
 */
export function viajesPorDia(toneladasPorDia: number[], capacidad = TONELADAS_POR_CAMION): number {
  return toneladasPorDia.reduce((t, tn) => t + (tn > 0 ? Math.ceil(tn / capacidad - 1e-9) : 0), 0);
}

/** Columnas de asignaciones que necesita resumenDespacho (todas las de los tramos de la misión). */
export const COLUMNAS_DESPACHO = 'etapa, tramo, toneladas_cargadas, toneladas_declaradas, ticket_balanza, peso_bruto_kg';

/** ¿El peso del camión viene de la balanza de fábrica? Sin datos de balanza, se toma por pesado si tiene toneladas. */
export function pesadoEnBalanza(c: CamionDespacho): boolean {
  if (c.ticket_balanza !== undefined || c.peso_bruto_kg !== undefined) return Boolean(c.ticket_balanza || c.peso_bruto_kg);
  return c.toneladas_cargadas != null;
}

const SIN_SALIR = new Set(['programado', 'cancelado']);

/**
 * Toneladas enviadas (salieron de fábrica), entregadas al cliente, en camino y saldo por despachar de un envío.
 * - Enviadas: camiones del tramo 1 que salieron; peso de balanza o, si falta, lo previsto
 *   (o las toneladas del envío entre los camiones necesarios). Lo que no salió de la balanza es «estimado».
 * - Entregadas: sin transbordo, los camiones del tramo 1 entregados. Con transbordo, los del último tramo
 *   entregados (sus toneladas declaradas); el camión del tramo 1 que llegó a El Alto sigue «en camino».
 */
/**
 * Avance de un envío. `tramosPlaneados` es el último tramo previsto del envío (2 con transbordo en El Alto):
 * con transbordo, «entregado» se mide en el último tramo aunque sus camiones aún no estén asignados,
 * para que la llegada del tramo 1 a El Alto no cuente como entrega al cliente.
 */
export function resumenDespacho(toneladas: number, camionesNecesarios: number | null | undefined, camiones: CamionDespacho[], tramosPlaneados = 1) {
  const programadas = Number(toneladas) || 0;
  const necesarios = Math.max(1, camionesNecesarios || Math.ceil(programadas / TONELADAS_POR_CAMION) || 1);
  const porCamion = programadas / necesarios;
  const tramoDe = (c: CamionDespacho) => Number(c.tramo ?? 1) || 1;
  const fabrica = camiones.filter((c) => tramoDe(c) === 1);
  const ultimo = camiones.reduce((m, c) => (c.etapa === 'cancelado' ? m : Math.max(m, tramoDe(c))), Math.max(1, Number(tramosPlaneados) || 1));
  const salidos = fabrica.filter((c) => !SIN_SALIR.has(c.etapa));
  const peso = (c: CamionDespacho) => (c.toneladas_cargadas != null ? Number(c.toneladas_cargadas) : porCamion);
  const enviadas = salidos.reduce((t, c) => t + peso(c), 0);
  let entregadas: number;
  if (ultimo === 1) {
    entregadas = salidos.filter((c) => c.etapa === 'entregado').reduce((t, c) => t + peso(c), 0);
  } else {
    const finales = camiones.filter((c) => tramoDe(c) === ultimo && c.etapa !== 'cancelado');
    const reparto = finales.length ? enviadas / finales.length : 0;
    entregadas = Math.min(enviadas, finales.filter((c) => c.etapa === 'entregado')
      .reduce((t, c) => t + (c.toneladas_declaradas != null ? Number(c.toneladas_declaradas) : reparto), 0));
  }
  const estimados = salidos.filter((c) => !pesadoEnBalanza(c));
  const saldo = Math.max(0, programadas - enviadas);
  return {
    programadas, porCamion, enviadas, entregadas, saldo,
    enCamino: Math.max(0, enviadas - entregadas),
    camionesNecesarios: necesarios,
    camionesAsignados: fabrica.filter((c) => c.etapa !== 'cancelado').length,
    camionesSalidos: salidos.length,
    conTransbordo: ultimo > 1,
    sinPeso: salidos.filter((c) => c.toneladas_cargadas == null).length,
    /** Camiones que salieron sin ticket de balanza (peso previsto o estimado). */
    estimados: estimados.length,
    tnEstimadas: estimados.reduce((t, c) => t + peso(c), 0),
    /** Toneladas que salieron con peso de balanza (ticket o peso bruto). */
    tnPesadas: salidos.filter((c) => pesadoEnBalanza(c)).reduce((t, c) => t + peso(c), 0),
    camionesSaldo: porCamion > 0 ? Math.ceil(saldo / porCamion - 0.03) : 0,
  };
}

/** Envío de un pedido con los camiones de sus misiones (todos los tramos), como lo entrega el seguimiento público. */
export interface EnvioAvance {
  numero: number;
  toneladas: number;
  camiones_necesarios: number | null;
  /** Último tramo previsto (2 con transbordo); lo envía la página de seguimiento desde la Entrega 3. */
  tramos?: number | null;
  camiones: (CamionDespacho & { balanza?: boolean })[];
}

/**
 * Avance del pedido completo sumando todos sus envíos con resumenDespacho (mismas reglas que el panel).
 * Por despachar = pedido − entregado − en camino (lo que aún no salió de fábrica).
 */
export function avancePedido(totalPedido: number, envios: EnvioAvance[]) {
  const total = Math.max(0, Number(totalPedido) || 0);
  const porEnvio = envios.map((e) => ({
    numero: e.numero,
    ...resumenDespacho(Number(e.toneladas), e.camiones_necesarios,
      e.camiones.map((c) => ({ ...c, ticket_balanza: c.balanza ? 'si' : null, peso_bruto_kg: null })), e.tramos ?? 1),
  }));
  const entregado = Math.min(total, porEnvio.reduce((t, r) => t + r.entregadas, 0));
  const enCamino = Math.min(Math.max(0, total - entregado), porEnvio.reduce((t, r) => t + r.enCamino, 0));
  return { total, entregado, enCamino, porDespachar: Math.max(0, total - entregado - enCamino), porEnvio };
}

/** Dos letras del cliente para el círculo («Molinos Rosa Blanca» → MR). */
export const inicialesCliente = (n: string) => {
  const p = n.split(/\s+/).filter((x) => /\p{L}/u.test(x) && !/^(s\.?a\.?c?\.?|s\.?r\.?l\.?|ltda\.?)$/i.test(x));
  return ((p[0]?.[0] ?? '') + (p[1]?.[0] ?? p[0]?.[1] ?? '')).toUpperCase() || '?';
};
/** Color fijo por cliente (cuatro tonos de la marca). */
export const tono = (n: string) => [...n].reduce((s, c) => s + c.charCodeAt(0), 0) % 4;

// ---------------------------------------------------------------------------
// Prioridad de despacho en fábrica (urgente → alta → normal). Ordena el Programa y la cola de Almacén.
// ---------------------------------------------------------------------------
export const PRIORIDADES = ['normal', 'alta', 'urgente'] as const;
export type Prioridad = (typeof PRIORIDADES)[number];
export const esPrioridad = (v: unknown): v is Prioridad => typeof v === 'string' && (PRIORIDADES as readonly string[]).includes(v);
export const NOMBRE_PRIORIDAD: Record<Prioridad, string> = { normal: 'Normal', alta: 'Prioridad alta', urgente: 'Urgente' };
/** Más de estos pedidos urgentes a la vez es solo un aviso: si todo es urgente, nada lo es. */
export const TOPE_URGENTES = 2;
/** Orden de despacho: 0 urgente, 1 alta, 2 normal (o sin dato). */
export function rangoPrioridad(p: string | null | undefined): number {
  return p === 'urgente' ? 0 : p === 'alta' ? 1 : 2;
}
/** Compara por prioridad; si empatan, usa el desempate dado (la regla que ya tenía cada pantalla). */
export function porPrioridad<T>(prio: (x: T) => string | null | undefined, desempate: (a: T, b: T) => number = () => 0) {
  return (a: T, b: T) => rangoPrioridad(prio(a)) - rangoPrioridad(prio(b)) || desempate(a, b);
}
/** Lee la prioridad escrita en Excel o a mano («Urgente», «alta», «Normal», vacío). */
export function leerPrioridad(v: unknown): Prioridad | null {
  const t = String(v ?? '').trim().toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  if (!t || t === 'normal' || t === 'baja') return 'normal';
  if (t === 'alta' || t === 'prioridad alta' || t === 'prioritario' || t === 'prioritaria') return 'alta';
  if (t === 'urgente' || t === 'muy urgente') return 'urgente';
  return null;
}
