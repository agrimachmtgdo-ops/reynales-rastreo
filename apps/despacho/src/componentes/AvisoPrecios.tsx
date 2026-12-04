import Link from 'next/link';
import { clavePrecio, diaMes, sumarDias, type AvisoPrecio } from '@/lib/precios';

const ICONO = 'M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z';

/**
 * Aviso de precios que vencen (o vencieron) sin reemplazo y, en el Tablero, de propuestas por aprobar.
 * Lo usan la pantalla de Precios y el Tablero (administración y gerencia).
 */
export default function AvisoPrecios({ avisos, nombres, porAprobar = 0, accion, tablero = false }: {
  avisos: AvisoPrecio[];
  /** Nombre del producto por id. */
  nombres: Map<string, string>;
  porAprobar?: number;
  /** Texto del enlace a la celda (por ejemplo «Cargar precio» o «Proponer precio»). */
  accion: string;
  tablero?: boolean;
}) {
  if (avisos.length === 0 && porAprobar === 0) return null;
  const celda = (a: AvisoPrecio) => `/precios?p=${a.producto_id}&i=${encodeURIComponent(clavePrecio(a.incoterm, a.lugar_id))}#panel-precio`;
  const texto = (a: AvisoPrecio) => `${nombres.get(a.producto_id) ?? 'Producto'} ${a.incoterm} ${a.tipo === 'vence' ? 'vence el' : 'venció el'} ${diaMes(a.fecha)}`;
  const primero = avisos[0]!;
  const titulo = avisos.length === 1
    ? `${texto(primero)} sin un precio siguiente`
    : avisos.length > 1 ? `${avisos.length} precios vencen o vencieron sin un precio siguiente`
      : `${porAprobar === 1 ? '1 propuesta de precio espera' : `${porAprobar} propuestas de precio esperan`} su respuesta`;
  return (
    <div className="aviso-atencion aviso-precios" role="status">
      <span className="aviso-atencion-icono" aria-hidden="true">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d={ICONO} /></svg>
      </span>
      <div className="aviso-atencion-texto">
        <strong>{titulo}</strong>
        <span>
          {avisos.length === 1 && (primero.tipo === 'vence'
            ? `Desde el ${diaMes(sumarDias(primero.fecha, 1))} sus cotizaciones irían sin lista ni piso.`
            : 'Las cotizaciones de este producto salen sin lista ni piso.')}
          {avisos.length > 1 && avisos.slice(0, 3).map((a, i) => <span key={`${a.producto_id}|${clavePrecio(a.incoterm, a.lugar_id)}`}>{i > 0 && ' · '}<Link href={celda(a)}>{texto(a)}</Link></span>)}
          {avisos.length > 3 && ` y ${avisos.length - 3} más`}
          {avisos.length > 0 && porAprobar > 0 && ' · '}
          {porAprobar > 0 && avisos.length > 0 && <Link href="/precios?ver=aprobar">{porAprobar === 1 ? '1 propuesta por aprobar' : `${porAprobar} propuestas por aprobar`}</Link>}
          {tablero && avisos.length > 0 && ' Este aviso lo ven administración y gerencia.'}
        </span>
      </div>
      {avisos.length === 1 ? <Link className="boton-enlace aviso-precios-accion" href={celda(primero)}>{accion}</Link>
        : avisos.length === 0 ? <Link className="boton-enlace aviso-precios-accion" href="/precios?ver=aprobar">Revisar</Link>
          : <Link className="boton-enlace aviso-precios-accion" href="/precios">Ver precios</Link>}
    </div>
  );
}
