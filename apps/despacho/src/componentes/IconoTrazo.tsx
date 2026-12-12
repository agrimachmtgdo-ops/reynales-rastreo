/** Ícono de trazo (24×24) que acompaña a un texto en botones de Catálogos; no se lee en voz alta. */
export default function IconoTrazo({ d, tamano = 18 }: { d: string; tamano?: number }) {
  return (
    <svg viewBox="0 0 24 24" width={tamano} height={tamano} fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}

export const ICONO_MAS = 'M12 5v14M5 12h14';
export const ICONO_VOLVER = 'M19 12H5M12 19l-7-7 7-7';
export const ICONO_LAPIZ = 'M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z';
export const ICONO_RENOVAR = 'M21 12a9 9 0 1 1-2.6-6.4M21 4v5h-5';
export const ICONO_HOJA = 'M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9zM14 3v6h6M9 13h6M9 17h6';
