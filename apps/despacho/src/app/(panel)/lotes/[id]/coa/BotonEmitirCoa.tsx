'use client';
import { registrarEmisionCoa } from '@/app/(panel)/calidad/acciones';

/** Imprime o guarda el certificado y deja escrito quién lo emitió. Un borrador se imprime sin registrarse como emisión. */
export default function BotonEmitirCoa({ lote, vigente }: { lote: string; vigente: boolean }) {
  const emitir = () => {
    if (vigente) void registrarEmisionCoa(lote).catch(() => {});
    window.print();
  };
  return <button type="button" className="boton no-imprimir" onClick={emitir} title="Imprimir o guardar como PDF">{vigente ? 'Descargar PDF' : 'Imprimir borrador'}</button>;
}
