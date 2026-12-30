import { tiene, todo } from './menuAnterior.ts';
import type { Permisos } from './perfiles.ts';

export interface Circuito { id: 'exportacion' | 'local'; href: string; texto: string }
const EXPORTACION: Circuito = { id: 'exportacion', href: '/almacen', texto: 'Exportación' };
const LOCAL: Circuito = { id: 'local', href: '/erp/ventas-locales/carga', texto: 'Ventas locales' };

/** Pestañas que puede abrir el usuario. `local` lo decide la base (vl_yo). La abierta siempre está. */
export function circuitosCarga(p: Permisos, local: boolean, activa: Circuito['id']): Circuito[] {
  const exporta = !p.modulosApagados.includes('despacho') && (todo(p) || tiene(p, 'almacen', 'produccion', 'logistica'));
  return [...(exporta || activa === 'exportacion' ? [EXPORTACION] : []), ...((local && !p.modulosApagados.includes('erp')) || activa === 'local' ? [LOCAL] : [])];
}
