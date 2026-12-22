import FormularioAccion from './FormularioAccion';
import { MOTIVOS_JUSTIFICACION, NOMBRE_ESTADO_EVENTO, NOMBRE_MOTIVO, type EventoTransportista } from '@/lib/liquidacion';
import { revisarEvento } from '@/app/(panel)/reportes/transportistas/eventos/acciones';

const hora = (iso: string | null) =>
  iso ? new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '—';
const CLASE: Record<EventoTransportista['estado'], string> = { por_revisar: 'pendiente', confirmado: 'alerta', justificado: 'gris' };

/** R3b: estado del evento y, para logística, gerencia o el administrador, Confirmar / Justificar / Reabrir. */
export default function RevisarEvento({ e, puedeEditar }: { e: EventoTransportista; puedeEditar: boolean }) {
  const ocultos = (accion: string) => (
    <>
      <input type="hidden" name="clave" value={e.clave} />
      <input type="hidden" name="accion" value={accion} />
      <input type="hidden" name="transportista" value={e.transportista_id} />
    </>
  );
  return (
    <div className="revisar-evento">
      <span className={`etiqueta-estado ${CLASE[e.estado]}`}>{NOMBRE_ESTADO_EVENTO[e.estado]}</span>
      {e.estado !== 'por_revisar' && (
        <span className="sub-celda">
          {e.motivo ? `${NOMBRE_MOTIVO[e.motivo]} · ` : ''}{e.nota ? `«${e.nota}» · ` : ''}{e.revisado_por ?? '—'} · {hora(e.revisado_en)}
        </span>
      )}
      {puedeEditar && (
        <div className="acciones-evento no-imprimir">
          {e.estado === 'por_revisar' && (
            <FormularioAccion accion={revisarEvento} boton="Confirmar" claseBoton="boton secundario boton-chico">{ocultos('confirmar')}</FormularioAccion>
          )}
          {e.estado !== 'justificado' && (
            <details className="agregar">
              <summary>Justificar</summary>
              <FormularioAccion accion={revisarEvento} boton="Justificar · no cuenta" cancelar>
                {ocultos('justificar')}
                <fieldset className="opciones-responsable">
                  <legend className="etiqueta-campo">Motivo</legend>
                  {MOTIVOS_JUSTIFICACION.map((m) => (
                    <label key={m.id} className="opcion-responsable">
                      <input type="radio" name="motivo" value={m.id} required /> <span><strong>{m.nombre}</strong></span>
                    </label>
                  ))}
                </fieldset>
                <label><span className="etiqueta-campo">Nota (obligatoria)</span>
                  <input name="nota" required minLength={5} maxLength={500} placeholder="Ej.: bloqueo en Caracollo registrado por despacho" />
                </label>
              </FormularioAccion>
            </details>
          )}
          {e.estado !== 'por_revisar' && (
            <FormularioAccion accion={revisarEvento} boton="Reabrir" claseBoton="boton secundario boton-chico">{ocultos('reabrir')}</FormularioAccion>
          )}
        </div>
      )}
    </div>
  );
}
