'use client';

/** Abre el diálogo de impresión: desde ahí se imprime o se guarda como PDF. */
export default function BotonImprimir({ principal = false, texto = 'Imprimir / guardar PDF' }: { principal?: boolean; texto?: string }) {
  return (
    <button type="button" className={`boton${principal ? '' : ' secundario'} no-imprimir`} onClick={() => window.print()} title="Imprimir o guardar como PDF">
      <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <path d="M6 9V2h12v7M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2" /><rect x="6" y="14" width="12" height="8" />
      </svg>
      {texto}
    </button>
  );
}
