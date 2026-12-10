/** Secciones de Catálogos → Planta («etapas» se edita dentro de Líneas y etapas; «tipos» dentro de Proveedores). */
export type SeccionPlanta = 'proveedores' | 'tipos' | 'lineas' | 'etapas' | 'equipos' | 'silos' | 'motivos' | 'turnos' | 'jefes';

export const MEDICION: Record<string, string> = { pesado: 'Pesado en báscula', calculado: 'Calculado', estimado: 'Estimado' };
export const TIPO_SILO: Record<string, string> = { silo: 'Silo', almacen: 'Almacén', tolva: 'Tolva' };
/** Grupo de la merma (M1): fijo por motivo. HIS-EXT y Grano partido son «aprovechado a silo». */
export const DESTINO_MERMA: Record<string, string> = {
  descarte: 'Descarte · pérdida', his_ext: 'Aprovechado · HIS-EXT', partido: 'Aprovechado · Grano partido',
  reproceso: 'Reproceso · vuelve a la línea', harina: 'Aprovechado · Pasa a harina',
};
export const RECEPCION_TIPO: Record<string, string> = {
  soya: 'Recepción de soya en grano', aditivo: 'Recepción de aditivo (cuarentena)', otro: 'Otro material · sin recepción todavía',
};
