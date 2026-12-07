import Link from 'next/link';
import { formatoFecha } from '@/lib/pedidos';
import { formatoTc, type EstadoTipoCambio } from '@/lib/tipoCambio';

/**
 * Aviso dorado cuando a las 09:00 (La Paz) todavía no hay tipo de cambio del día.
 * Se muestra en el módulo Tipo de cambio, en Precios y en Reportes → Costos.
 */
export default function AvisoTipoCambio({ estado, esAdmin, enModulo = false }: { estado: EstadoTipoCambio | null; esAdmin: boolean; enModulo?: boolean }) {
  if (!estado?.alerta) return null;
  const fallo = estado.ultima_lectura && !estado.ultima_lectura.ok;
  const usa = estado.fecha_valor ? `Se usa el del ${formatoFecha(estado.fecha_valor)} (Bs ${formatoTc(estado.valor_hoy)}).` : '';
  return (
    <div className="tc-aviso" role="status">
      <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0zM12 9v4M12 17h.01" />
      </svg>
      <div>
        <strong>Todavía no hay tipo de cambio de hoy</strong>
        <span>{fallo ? 'La última lectura de la web del BCB falló. ' : 'El BCB todavía no lo publicó o no se pudo leer. '}{usa}</span>
      </div>
      {esAdmin
        ? <Link className="boton" href={enModulo ? '#cargar' : '/tipo-cambio#cargar'}>Cargar a mano</Link>
        : !enModulo && <Link className="boton secundario" href="/tipo-cambio">Ver tipo de cambio</Link>}
    </div>
  );
}
