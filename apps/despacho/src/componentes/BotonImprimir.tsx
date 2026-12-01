'use client';

/** Abre el diálogo de impresión: desde ahí se imprime o se guarda como PDF. */
export default function BotonImprimir({ principal = false }: { principal?: boolean }) {
  return (
    <button type="button" className={`boton${principal ? '' : ' secundario'} no-imprimir`} onClick={() => window.print()}>
      Imprimir / guardar PDF
    </button>
  );
}
