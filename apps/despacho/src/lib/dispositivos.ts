/** Estado de servicio de los dispositivos de las extrusoras: solo «operativo y validado» produce mediciones oficiales. */
export type EstadoDispositivo = 'en_pruebas' | 'instalado_por_validar' | 'operativo_validado' | 'fuera_servicio' | 'mantenimiento';

export const ESTADO_DISPOSITIVO: Record<EstadoDispositivo, { texto: string; clase: string }> = {
  en_pruebas: { texto: 'En pruebas', clase: 'gris' },
  instalado_por_validar: { texto: 'Instalado, pendiente de validación', clase: 'ambar' },
  operativo_validado: { texto: 'Operativo y validado', clase: 'verde' },
  fuera_servicio: { texto: 'Fuera de servicio', clase: 'rojo' },
  mantenimiento: { texto: 'Mantenimiento', clase: 'ambar' },
};

/** Cambios que ofrece la pantalla. Para operar hace falta haber registrado antes la instalación en la máquina. */
export function estadosSiguientes(actual: EstadoDispositivo, activo: boolean): EstadoDispositivo[] {
  const todos: EstadoDispositivo[] = ['en_pruebas', 'instalado_por_validar', 'operativo_validado', 'mantenimiento', 'fuera_servicio'];
  return todos.filter((e) => e !== actual && (e !== 'operativo_validado' || (activo && actual === 'instalado_por_validar')));
}

/** De dónde sale una hora de marcha. «desconocido» nunca se muestra como cero. */
export const ORIGEN_HORAS: Record<string, { texto: string; clase: string }> = {
  horometro: { texto: 'Medido', clase: 'verde' }, manual: { texto: 'Manual', clase: 'verde' },
  horario: { texto: 'Estimado', clase: 'ambar' }, desconocido: { texto: 'Sin registro histórico', clase: 'gris' },
};
