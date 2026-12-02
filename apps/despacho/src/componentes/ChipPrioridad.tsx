import { NOMBRE_PRIORIDAD, esPrioridad } from '@/lib/pedidos';

/** Etiqueta de la prioridad de despacho. La prioridad normal no se muestra (salvo que se pida). */
export default function ChipPrioridad({ prioridad, mostrarNormal = false, titulo }: { prioridad: string | null | undefined; mostrarNormal?: boolean; titulo?: string | null }) {
  if (!esPrioridad(prioridad) || (prioridad === 'normal' && !mostrarNormal)) return null;
  return (
    <span className={`chip-prioridad prioridad-${prioridad}`} title={titulo ?? undefined}>
      {prioridad !== 'normal' && <svg viewBox="0 0 24 24" width="12" height="12" aria-hidden="true" focusable="false"><path d={prioridad === 'urgente' ? 'M13 2L4 14h7l-1 8 9-12h-7l1-8z' : 'M12 19V5M5 12l7-7 7 7'} fill={prioridad === 'urgente' ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinejoin="round" strokeLinecap="round" /></svg>}
      {NOMBRE_PRIORIDAD[prioridad]}
    </span>
  );
}
