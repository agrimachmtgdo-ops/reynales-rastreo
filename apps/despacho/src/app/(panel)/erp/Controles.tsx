import { decidir } from './acciones';
import Confirmar from './Confirmar';
import BotonEnviar from './Envio';

/**
 * Aprobar o rechazar algo que espera firma. La base decide si a este usuario le corresponde.
 * Rediseño dic-2026: una acción principal (Aprobar) y Rechazar en un diálogo con motivo obligatorio.
 */
export function Decidir({ clase, id, volver, textoAprobar = 'Aprobar', que }: { clase: string; id: string; volver: string; textoAprobar?: string; que?: string }) {
  return (
    <div className="erp-decidir">
      <form action={decidir}>
        <input type="hidden" name="clase" value={clase} />
        <input type="hidden" name="id" value={id} />
        <input type="hidden" name="volver" value={volver} />
        <BotonEnviar texto={textoAprobar} className="boton boton-chico" name="decision" value="aprobar" />
      </form>
      <form action={decidir}>
        <input type="hidden" name="clase" value={clase} />
        <input type="hidden" name="id" value={id} />
        <input type="hidden" name="volver" value={volver} />
        <input type="hidden" name="decision" value="rechazar" />
        <Confirmar texto="Rechazar" titulo={`Rechazar${que ? ` ${que}` : ''}`} detalle="Quien lo registró verá el motivo." confirmar="Rechazar" peligro motivo />
      </form>
    </div>
  );
}

export type Tono = 'neutral' | 'espera' | 'error' | 'ok';

const TONOS: Record<string, Tono> = {
  registrada: 'espera', parcial: 'espera', registrado: 'espera', propuesto: 'espera', en_precio: 'espera', en_cartera: 'espera', abierto: 'neutral',
  aprobada: 'ok', aprobado: 'ok', recibida: 'ok', pagado: 'ok', confirmado: 'ok', cerrada: 'neutral', liquidada: 'ok',
  rechazada: 'error', rechazado: 'error', vencida: 'error', vencido: 'error', bloqueado: 'error',
  anulada: 'neutral', anulado: 'neutral',
};

/** Tono del estado: verde aprobado, ámbar en espera, rojo vencido o rechazado, gris lo demás. */
export function tonoEstado(estado: string | null | undefined): Tono {
  return (estado && TONOS[estado]) || 'neutral';
}

export function Chip({ children, tono = 'neutral' }: { children: React.ReactNode; tono?: Tono }) {
  return <span className={`erp-chip ${tono}`}>{children}</span>;
}

/** Acciones secundarias de una fila, plegadas en «⋯». */
export function Menu({ children, etiqueta = 'Más acciones' }: { children: React.ReactNode; etiqueta?: string }) {
  return (
    <details className="erp-menu">
      <summary aria-label={etiqueta} title={etiqueta}>⋯</summary>
      <div className="erp-menu-panel">{children}</div>
    </details>
  );
}
