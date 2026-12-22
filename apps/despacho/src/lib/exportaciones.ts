/** Control de exportaciones: qué se ve de cada camión y qué hay que advertir. La base entrega los datos sin importes. */
export type Alcance = 'controlado' | 'anterior' | 'apagado' | 'sin_envio' | 'sin_pedido';
export type EstadoContrato = 'vigente' | 'falta' | 'sin_dato';
export type EstadoAnticipo = 'confirmado' | 'confirmado_parcial' | 'presentado' | 'presentado_incompleto' | 'falta' | 'no_corresponde' | 'sin_condiciones' | 'sin_dato';
export type Tono = 'ok' | 'espera' | 'error' | undefined;

export interface CamionExportacion {
  asignacion_id: string; placa: string | null; mision_id: string; mision: string | null; cliente: string | null; etapa: string; fecha: string; envio: number | null;
  pedido_id: string | null; pedido: string | null; cotizacion_id: string | null; proforma: string | null;
  alcance: Alcance; contrato: EstadoContrato; anticipo: EstadoAnticipo; fuera_programa: string | null;
  autorizado_por: string | null; autorizado_en: string | null; autorizado_motivo: string | null;
}
export interface Excepcion {
  id: string; asignacion_id: string; tipo: 'documentos' | 'credito' | 'peso'; accion: string | null; motivo: string; autorizado_por: string; autorizado_en: string;
  placa: string | null; mision_id: string; mision: string | null; cliente: string | null; pedido_id: string | null; pedido: string | null; etapa: string;
}

export const TIPO_EXCEPCION: Record<Excepcion['tipo'], string> = { documentos: 'Contrato o anticipo', credito: 'Crédito', peso: 'Peso' };
export const ANTICIPO: Record<EstadoAnticipo, { texto: string; tono: Tono }> = {
  confirmado: { texto: 'Confirmado por Tesorería', tono: 'ok' },
  confirmado_parcial: { texto: 'Confirmado en parte', tono: 'espera' },
  presentado: { texto: 'Comprobante presentado', tono: 'espera' },
  presentado_incompleto: { texto: 'Comprobante incompleto', tono: 'espera' },
  falta: { texto: 'Falta', tono: 'error' },
  no_corresponde: { texto: 'No corresponde', tono: undefined },
  sin_condiciones: { texto: 'Sin condición de pago', tono: 'espera' },
  sin_dato: { texto: '—', tono: undefined },
};
export const CONTRATO: Record<EstadoContrato, { texto: string; tono: Tono }> = {
  vigente: { texto: 'Firmado', tono: 'ok' }, falta: { texto: 'Falta', tono: 'error' }, sin_dato: { texto: '—', tono: undefined },
};

/** Sin pedido no se puede revisar contrato ni anticipo. */
export const sinVinculo = (a: Alcance) => a === 'sin_envio' || a === 'sin_pedido';
export const AVISO_SIN_PEDIDO = 'Exportación sin pedido: el sistema no controla su contrato ni su anticipo.';

/** Lo que hay que resolver de un camión. Vacío si está en regla o ya se autorizó. */
export function advertencias(c: Pick<CamionExportacion, 'alcance' | 'contrato' | 'anticipo' | 'autorizado_en'>): { texto: string; tono: Tono }[] {
  if (c.alcance === 'sin_envio') return [{ texto: 'Misión sin envío ni pedido', tono: 'error' }];
  if (c.alcance === 'sin_pedido') return [{ texto: 'Envío sin pedido', tono: 'error' }];
  const a: { texto: string; tono: Tono }[] = [];
  const falta = [c.contrato === 'falta' && 'contrato', c.anticipo === 'falta' && 'anticipo'].filter(Boolean);
  if (falta.length && !c.autorizado_en) a.push({ texto: `Falta ${falta.join(' y ')}`, tono: c.alcance === 'controlado' ? 'error' : 'espera' });
  if (['presentado', 'presentado_incompleto', 'confirmado_parcial'].includes(c.anticipo)) a.push({ texto: 'Anticipo por confirmar', tono: 'espera' });
  if (c.anticipo === 'sin_condiciones') a.push({ texto: 'Pedido sin condición de pago', tono: 'espera' });
  return a;
}
export const ALCANCE: Record<Alcance, string> = {
  controlado: 'Se exige antes de cargar', anterior: 'Anterior al control: solo se advierte', apagado: 'Control apagado: solo se advierte',
  sin_envio: 'Fuera del control', sin_pedido: 'Fuera del control',
};

export const FILTROS_EXPORTACION: [string, string][] = [['', 'Todos'], ['resolver', 'Por resolver'], ['sin_pedido', 'Sin pedido'], ['anticipo', 'Anticipo por confirmar'], ['autorizados', 'Con autorización']];
export function filtrarExportaciones(filas: CamionExportacion[], f: { q?: string; estado?: string }): CamionExportacion[] {
  const limpio = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const q = limpio(f.q?.trim() ?? '');
  return filas.filter((c) => {
    if (q && !limpio([c.placa, c.mision, c.cliente, c.pedido, c.proforma].filter(Boolean).join(' ')).includes(q)) return false;
    switch (f.estado) {
      case 'resolver': return advertencias(c).length > 0;
      case 'sin_pedido': return sinVinculo(c.alcance);
      case 'anticipo': return ['presentado', 'presentado_incompleto', 'confirmado_parcial'].includes(c.anticipo);
      case 'autorizados': return !!c.autorizado_en;
      default: return true;
    }
  });
}
