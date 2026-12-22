import { etiquetaFaltaCarga, textoFaltaCarga, type FaltaCarga } from '@/lib/documentosCarga';

/** Marca del pedido de exportación al que le falta el contrato o el anticipo; no muestra nada si está completo. */
export default function ChipFaltaCarga({ faltan }: { faltan?: FaltaCarga[] }) {
  if (!faltan?.length) return null;
  return <span className="semaforo-pago pendiente" title={`Se puede producir y programar. Antes de cargar falta ${textoFaltaCarga(faltan)}.`}>{etiquetaFaltaCarga(faltan)}</span>;
}
