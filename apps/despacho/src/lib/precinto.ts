/** Cómo llegó el precinto al transbordo o al cliente (M3a, LOG-2). */
export type EstadoPrecinto = 'intacto' | 'no_coincide' | 'roto' | 'sin_precinto';

export const ESTADO_PRECINTO: Record<EstadoPrecinto, string> = {
  intacto: 'Intacto',
  no_coincide: 'No coincide el número',
  roto: 'Roto o abierto',
  sin_precinto: 'Sin precinto',
};

/** true si el precinto merece revisión (despacho recibe una incidencia). */
export const precintoConProblema = (e: string | null | undefined) => e === 'no_coincide' || e === 'roto';
