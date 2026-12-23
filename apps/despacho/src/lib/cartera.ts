/**
 * Cartera de pedidos (reportes · R2): cuánto pidió cada cliente, cuánto se programó, despachó y
 * entregó, el saldo y lo atrasado. Se calcula con los mismos datos y reglas que la página del pedido
 * (resumenDespacho): un camión sin peso de balanza se estima con las toneladas del envío.
 */
import { formatoFecha, resumenDespacho, sumarDias, TOLERANCIA, type CamionDespacho } from './pedidos.ts';

export interface EnvioCartera {
  id: string;
  numero: number;
  toneladas: number;
  fecha_carga_planificada: string | null;
  entrega_vigente: string;
  estado: string;
  camiones_necesarios: number | null;
  camiones: CamionDespacho[];
  /** Último tramo previsto (2 con transbordo). */
  tramos?: number;
}

export interface PedidoCartera {
  id: string;
  codigo: string;
  orden_compra: string | null;
  estado: string;
  incoterm: string;
  toneladas: number;
  entrega_hasta: string | null;
  cliente_id: string;
  cliente: string;
  producto: string;
  destino: string;
  /** Tolerancia ± % del pedido (contrato o cotización); sin dato, la general de 3 %. */
  tolerancia_pct?: number | null;
  /** Toneladas vendidas por notas de venta local y reconocidas para este pedido. */
  venta_local?: number;
  envios: EnvioCartera[];
}

const ABIERTO = new Set(['planificado', 'pendiente', 'en_curso']);

export interface CalculoEnvio {
  envio: EnvioCartera;
  pedido: PedidoCartera;
  programadas: number;
  enviadas: number;
  entregadas: number;
  saldo: number;
  camionesSalidos: number;
  camionesAsignados: number;
  camionesNecesarios: number;
  /** Camiones que salieron sin ticket de balanza (su peso es estimado). */
  estimados: number;
  abierto: boolean;
  atrasado: boolean;
  diasAtraso: number;
  /** Motivos de riesgo del envío (vacío si no está en riesgo). */
  motivos: string[];
  enRiesgo: boolean;
}

export interface CalculoPedido {
  pedido: PedidoCartera;
  pedidas: number;
  programadas: number;
  sinProgramar: number;
  enviadas: number;
  entregadas: number;
  enCamino: number;
  saldo: number;
  avance: number;
  atrasado: boolean;
  enviosAtrasados: number;
  proxima: string | null;
  /** Próxima fecha de carga con camiones por salir. */
  proximaCarga: string | null;
  estimados: number;
  /** Motivos de riesgo del pedido, con el envío al que se refieren. */
  riesgos: string[];
  enRiesgo: boolean;
  envios: CalculoEnvio[];
}

const dias = (desde: string, hasta: string) => Math.round((Date.parse(hasta) - Date.parse(desde)) / 86_400_000);

/** Tolerancia del pedido como fracción (0,03 = 3 %). */
export const toleranciaDe = (p: { tolerancia_pct?: number | null }) =>
  p.tolerancia_pct != null && Number.isFinite(Number(p.tolerancia_pct)) ? Number(p.tolerancia_pct) / 100 : TOLERANCIA;

/** Días de aviso antes de la carga: si faltan camiones asignados, el envío queda en riesgo. */
export const DIAS_AVISO_CARGA = 2;

const ddmm = (f: string) => formatoFecha(f).slice(0, 5);

/**
 * Envío en riesgo (con saldo y abierto) si:
 *  (a) su fecha de carga ya pasó y faltan camiones por salir;
 *  (b) carga dentro de DIAS_AVISO_CARGA días y le faltan camiones asignados;
 *  (c) su entrega cae después de la fecha límite del pedido.
 */
export function calcularEnvio(e: EnvioCartera, pedido: PedidoCartera, hoy: string): CalculoEnvio {
  const r = resumenDespacho(Number(e.toneladas), e.camiones_necesarios, e.camiones, e.tramos ?? 1);
  const abierto = ABIERTO.has(e.estado);
  const saldo = e.estado === 'cumplido' || e.estado === 'cancelado' ? 0 : r.saldo;
  const tol = toleranciaDe(pedido);
  const atrasado = abierto && saldo > r.programadas * tol && e.entrega_vigente < hoy;
  const motivos: string[] = [];
  const carga = e.fecha_carga_planificada;
  if (abierto && saldo > r.programadas * tol) {
    if (carga && carga < hoy && r.camionesSalidos < r.camionesNecesarios) {
      motivos.push(`Carga del ${ddmm(carga)} atrasada: salieron ${r.camionesSalidos} de ${r.camionesNecesarios} camiones`);
    } else if (carga && carga >= hoy && carga <= sumarDias(hoy, DIAS_AVISO_CARGA) && r.camionesAsignados < r.camionesNecesarios) {
      const cuando = carga === hoy ? 'hoy' : carga === sumarDias(hoy, 1) ? 'mañana' : `el ${ddmm(carga)}`;
      motivos.push(r.camionesAsignados === 0
        ? `Carga ${cuando} sin camión asignado`
        : `Carga ${cuando} con ${r.camionesAsignados} de ${r.camionesNecesarios} camiones asignados`);
    }
    if (pedido.entrega_hasta && e.entrega_vigente > pedido.entrega_hasta) {
      motivos.push(`Entrega ${ddmm(e.entrega_vigente)}, después de la fecha límite (${ddmm(pedido.entrega_hasta)})`);
    }
  }
  return {
    envio: e, pedido,
    programadas: e.estado === 'cancelado' ? 0 : r.programadas,
    enviadas: r.enviadas, entregadas: r.entregadas, saldo,
    camionesSalidos: r.camionesSalidos,
    camionesAsignados: r.camionesAsignados,
    camionesNecesarios: r.camionesNecesarios,
    estimados: r.estimados,
    abierto, atrasado,
    diasAtraso: atrasado ? dias(e.entrega_vigente, hoy) : 0,
    motivos,
    enRiesgo: motivos.length > 0,
  };
}

export function calcularPedido(p: PedidoCartera, hoy: string): CalculoPedido {
  const envios = p.envios.map((e) => calcularEnvio(e, p, hoy)).sort((a, b) => a.envio.numero - b.envio.numero);
  const pedidas = Number(p.toneladas) || 0;
  const local = Number(p.venta_local) || 0;
  const programadas = envios.reduce((t, e) => t + e.programadas, local);
  const enviadas = envios.reduce((t, e) => t + e.enviadas, local);
  const entregadas = envios.reduce((t, e) => t + e.entregadas, local);
  const saldo = Math.max(0, pedidas - enviadas);
  const enviosAtrasados = envios.filter((e) => e.atrasado).length;
  const tol = toleranciaDe(p);
  const vencido = !!p.entrega_hasta && p.entrega_hasta < hoy && saldo > pedidas * tol;
  // (d) fecha límite vencida con saldo, más los motivos de cada envío.
  const riesgos = [
    ...(vencido ? [`Fecha límite vencida (${formatoFecha(p.entrega_hasta)}) con ${Math.round(saldo)} t por enviar`] : []),
    ...envios.flatMap((e) => e.motivos.map((m) => `Envío ${e.envio.numero}: ${m}`)),
  ];
  return {
    pedido: p, pedidas, programadas,
    sinProgramar: Math.max(0, pedidas - programadas) > pedidas * tol ? pedidas - programadas : 0,
    enviadas, entregadas, enCamino: Math.max(0, enviadas - entregadas), saldo,
    avance: pedidas > 0 ? Math.min(1, enviadas / pedidas) : 0,
    atrasado: enviosAtrasados > 0 || vencido,
    enviosAtrasados,
    proxima: envios.filter((e) => e.abierto && e.saldo > 0).map((e) => e.envio.entrega_vigente).sort().at(0) ?? null,
    proximaCarga: envios.filter((e) => e.abierto && e.saldo > 0 && e.camionesSalidos < e.camionesNecesarios && e.envio.fecha_carga_planificada)
      .map((e) => e.envio.fecha_carga_planificada!).sort().at(0) ?? null,
    estimados: envios.reduce((t, e) => t + e.estimados, 0),
    riesgos,
    enRiesgo: riesgos.length > 0,
    envios,
  };
}

export interface GrupoCartera {
  clave: string;
  nombre: string;
  pedidos: number;
  pedidas: number;
  enviadas: number;
  entregadas: number;
  saldo: number;
  sinProgramar: number;
  atrasados: number;
}

/** Totales por cliente o por producto, de mayor a menor saldo. */
export function carteraPor(pedidos: CalculoPedido[], por: 'cliente' | 'producto'): GrupoCartera[] {
  const mapa = new Map<string, GrupoCartera>();
  for (const c of pedidos) {
    const clave = por === 'cliente' ? c.pedido.cliente_id : c.pedido.producto;
    const nombre = por === 'cliente' ? c.pedido.cliente : c.pedido.producto;
    const g = mapa.get(clave) ?? { clave, nombre, pedidos: 0, pedidas: 0, enviadas: 0, entregadas: 0, saldo: 0, sinProgramar: 0, atrasados: 0 };
    g.pedidos++;
    g.pedidas += c.pedidas;
    g.enviadas += c.enviadas;
    g.entregadas += c.entregadas;
    g.saldo += c.saldo;
    g.sinProgramar += c.sinProgramar;
    if (c.atrasado) g.atrasados++;
    mapa.set(clave, g);
  }
  return [...mapa.values()].sort((a, b) => b.saldo - a.saldo || a.nombre.localeCompare(b.nombre));
}

/** Envíos abiertos con carga planificada en los próximos 14 días, agrupados por día. */
export function proximasCargas(pedidos: CalculoPedido[], hoy: string, cuantosDias = 14) {
  const hasta = sumarDias(hoy, cuantosDias - 1);
  const filas = pedidos.flatMap((p) => p.envios)
    .filter((e) => e.abierto && e.saldo > 0 && e.envio.fecha_carga_planificada && e.envio.fecha_carga_planificada >= hoy && e.envio.fecha_carga_planificada <= hasta)
    .sort((a, b) => a.envio.fecha_carga_planificada!.localeCompare(b.envio.fecha_carga_planificada!) || a.pedido.cliente.localeCompare(b.pedido.cliente));
  const dias = new Map<string, CalculoEnvio[]>();
  for (const f of filas) dias.set(f.envio.fecha_carga_planificada!, [...(dias.get(f.envio.fecha_carga_planificada!) ?? []), f]);
  return [...dias.entries()].map(([fecha, envios]) => ({
    fecha, envios,
    toneladas: envios.reduce((t, e) => t + e.saldo, 0),
    camiones: envios.reduce((t, e) => t + Math.max(0, e.camionesNecesarios - e.camionesSalidos), 0),
  }));
}

/** Envíos abiertos con carga planificada vencida a los que aún les faltan camiones por salir. */
export function cargasVencidas(pedidos: CalculoPedido[], hoy: string) {
  return pedidos.flatMap((p) => p.envios)
    .filter((e) => e.abierto && e.saldo > 0 && e.camionesSalidos < e.camionesNecesarios
      && !!e.envio.fecha_carga_planificada && e.envio.fecha_carga_planificada < hoy);
}

export function resumirCartera(pedidos: CalculoPedido[]) {
  return {
    pedidos: pedidos.length,
    pedidas: pedidos.reduce((t, p) => t + p.pedidas, 0),
    enviadas: pedidos.reduce((t, p) => t + p.enviadas, 0),
    entregadas: pedidos.reduce((t, p) => t + p.entregadas, 0),
    enCamino: pedidos.reduce((t, p) => t + p.enCamino, 0),
    saldo: pedidos.reduce((t, p) => t + p.saldo, 0),
    sinProgramar: pedidos.reduce((t, p) => t + p.sinProgramar, 0),
    atrasados: pedidos.filter((p) => p.atrasado).length,
    enRiesgo: pedidos.filter((p) => p.enRiesgo).length,
  };
}
