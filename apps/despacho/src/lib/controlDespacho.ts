/**
 * Control de despacho · Entrega 1 (reglas 3, 6 y 9).
 * - Regla 9: el estado del envío se cuenta por camión, no por el camión menos avanzado.
 * - Regla 3: cuándo se puede dividir un envío que cargó menos camiones.
 * - Regla 6: camiones sin pedido al transportista (sin tarifa).
 */

export interface CamionEstado {
  etapa: string;
  tramo: number;
  ausencia_causa?: string | null;
  fin_carga?: string | null;
  solicitud_id?: string | null;
}

const ORDEN: { etapa: string; uno: string; varios: string }[] = [
  { etapa: 'entregado', uno: 'entregado', varios: 'entregados' },
  { etapa: 'cruzo_frontera', uno: 'cruzó frontera', varios: 'cruzaron frontera' },
  { etapa: 'en_frontera', uno: 'en frontera', varios: 'en frontera' },
  { etapa: 'en_ruta', uno: 'en ruta', varios: 'en ruta' },
  { etapa: 'cargado', uno: 'cargado', varios: 'cargados' },
  { etapa: 'programado', uno: 'sin cargar', varios: 'sin cargar' },
];

/** Camiones vivos del tramo 1 (sin anulados ni los que no se presentaron). */
export function camionesVivosTramo1<T extends CamionEstado>(camiones: T[]): T[] {
  return camiones.filter((c) => c.tramo === 1 && c.etapa !== 'cancelado' && !c.ausencia_causa);
}

/** «2 entregados · 1 en ruta · 1 sin cargar» (tramo 1). Vacío si no hay camiones. */
export function estadoPorCamion(camiones: CamionEstado[]): { etapa: string; cantidad: number; texto: string }[] {
  const vivos = camionesVivosTramo1(camiones);
  return ORDEN
    .map((o) => {
      const cantidad = vivos.filter((c) => c.etapa === o.etapa).length;
      return { etapa: o.etapa, cantidad, texto: `${cantidad} ${cantidad === 1 ? o.uno : o.varios}` };
    })
    .filter((p) => p.cantidad > 0);
}

/** Un camión cuenta como cargado si cerró la carga o ya avanzó de etapa (igual que en la base). */
export const estaCargado = (c: CamionEstado) => !!c.fin_carga || c.etapa !== 'programado';

/**
 * Regla 3: un envío se puede dividir cuando su fecha de carga ya pasó, cargó al menos un camión,
 * menos de los necesarios, y no le queda ningún camión sin cargar.
 */
export function divisionEnvio(camiones: CamionEstado[], necesarios: number, fechaCarga: string, hoy: string) {
  const vivos = camionesVivosTramo1(camiones);
  const cargados = vivos.filter(estaCargado).length;
  const sinCargar = vivos.length - cargados;
  const faltan = Math.max(0, necesarios - cargados);
  const sugerir = fechaCarga < hoy && cargados > 0 && faltan > 0 && sinCargar === 0;
  return { cargados, sinCargar, faltan, sugerir };
}

/** Regla 6: camiones vivos que no están unidos a un pedido al transportista (no tienen tarifa). */
export function camionesSinTarifa<T extends CamionEstado>(camiones: T[]): T[] {
  return camiones.filter((c) => c.etapa !== 'cancelado' && !c.solicitud_id);
}

/** Mensaje del bloqueo «envío completo» sin el código técnico. */
export function mensajeEnvioCompleto(m: string): string | null {
  const i = m.indexOf('ENVIO_COMPLETO:');
  return i < 0 ? null : m.slice(i + 'ENVIO_COMPLETO:'.length).trim();
}

export const CAUSAS_DIVIDIR: { valor: string; texto: string }[] = [
  { valor: 'transporte', texto: 'Transporte (faltaron camiones)' },
  { valor: 'produccion', texto: 'Producción (no hubo carga)' },
  { valor: 'cliente', texto: 'Pedido del cliente' },
  { valor: 'aduana', texto: 'Aduana o documentos' },
  { valor: 'clima_via', texto: 'Clima o vía' },
  { valor: 'otra', texto: 'Otra' },
];
