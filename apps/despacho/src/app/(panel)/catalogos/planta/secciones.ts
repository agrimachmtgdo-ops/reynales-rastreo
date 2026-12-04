/** Secciones de Catálogos → Planta («etapas» se edita dentro de Líneas y etapas). */
export type SeccionPlanta = 'productores' | 'lineas' | 'etapas' | 'equipos' | 'silos' | 'motivos' | 'turnos';

export const MEDICION: Record<string, string> = { pesado: 'Pesado en báscula', calculado: 'Calculado', estimado: 'Estimado' };
export const TIPO_SILO: Record<string, string> = { silo: 'Silo', almacen: 'Almacén', tolva: 'Tolva' };
export const DESTINO_MERMA: Record<string, string> = {
  descarte: 'Descarte', alimento_animal: 'Alimento animal', reproceso: 'Reproceso', harina: 'Pasa a harina',
};
