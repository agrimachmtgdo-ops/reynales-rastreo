import Link from 'next/link';
import { textoPisoBajoCosto, type PisoFrenteCosto } from '@/lib/costoCierre';

const ICONO = 'M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z';

/**
 * Etapa 2B · Aviso para administración y gerencia: el piso FCA en planta quedó por debajo del último costo de cierre
 * aprobado. Solo informa: el piso no cambia solo; se fija en Precios → Costo de cierre o en la lista de precios.
 */
export default function AvisoPisoCosto({ filas, enlace = true }: { filas: PisoFrenteCosto[]; enlace?: boolean }) {
  const bajos = filas.filter((f) => f.debajo);
  if (bajos.length === 0) return null;
  return (
    <div className="aviso-atencion aviso-precios aviso-piso-costo" role="status">
      <span className="aviso-atencion-icono" aria-hidden="true">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d={ICONO} /></svg>
      </span>
      <div className="aviso-atencion-texto">
        <strong>{bajos.length === 1 ? 'Piso por debajo del costo de cierre' : `${bajos.length} pisos por debajo del costo de cierre`}</strong>
        {bajos.map((f) => <span key={`${f.producto_id}|${f.lugar_id}`}>{f.producto}: {textoPisoBajoCosto(f)}.</span>)}
      </div>
      {enlace && <Link className="aviso-precios-accion" href="/precios/costo-cierre">Ver costo de cierre</Link>}
    </div>
  );
}
