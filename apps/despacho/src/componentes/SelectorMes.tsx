import Link from 'next/link';

const trazo = { viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round', 'aria-hidden': true, focusable: false } as const;

/**
 * Selector de mes de los reportes: ‹ mes ›. Sin enlace siguiente cuando el mes es el actual.
 * `href` arma el enlace de cada mes (AAAA-MM).
 */
export default function SelectorMes({ nombre, anterior, siguiente, href, textoAnterior, textoSiguiente }: {
  nombre: string; anterior: string; siguiente: string | null; href: (mes: string) => string;
  textoAnterior: string; textoSiguiente?: string;
}) {
  return (
    <div className="selector-mes">
      <Link href={href(anterior)} aria-label={`Ver ${textoAnterior}`} title={textoAnterior}>
        <svg {...trazo}><path d="m15 18-6-6 6-6" /></svg>
      </Link>
      <span className="selector-mes-nombre">
        <svg {...trazo}><rect x="3" y="4" width="18" height="18" rx="2" /><path d="M16 2v4M8 2v4M3 10h18" /></svg>
        {nombre}
      </span>
      {siguiente ? (
        <Link href={href(siguiente)} aria-label={`Ver ${textoSiguiente ?? 'mes siguiente'}`} title={textoSiguiente}>
          <svg {...trazo}><path d="m9 18 6-6-6-6" /></svg>
        </Link>
      ) : (
        <span className="selector-mes-inactivo" aria-hidden="true"><svg {...trazo}><path d="m9 18 6-6-6-6" /></svg></span>
      )}
    </div>
  );
}
