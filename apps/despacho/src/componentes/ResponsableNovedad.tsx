import FormularioAccion from './FormularioAccion';
import { AYUDA_RESPONSABLE_NOVEDAD, NOMBRE_RESPONSABLE_NOVEDAD, RESPONSABLES, razonSugerencia, type NovedadEntrega } from '@/lib/novedades';
import { fijarResponsableNovedad } from '@/app/(panel)/reportes/transportistas/novedades/acciones';

const hora = (iso: string | null) =>
  iso ? new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '—';

export interface CambioResponsable { anterior: string | null; nuevo: string; motivo: string | null; por: string | null; en: string }

/**
 * R3a: «¿Quién responde por esta novedad?». Muestra la sugerencia del sistema y, a logística,
 * gerencia o el administrador, las 4 opciones; cambiar la sugerencia pide motivo.
 */
export default function ResponsableNovedad({ n, puedeEditar, historial = [], conMision = false }: {
  n: NovedadEntrega; puedeEditar: boolean; historial?: CambioResponsable[]; conMision?: boolean;
}) {
  const sugerido = n.sugerido ?? 'por_determinar';
  const actual = n.responsable ?? sugerido;
  return (
    <div className="responsable-novedad">
      <p className="sugerencia-novedad">
        <strong>{n.origen === 'transbordo' ? 'Recepción en el transbordo' : 'Prueba de entrega'}: {razonSugerencia(n)}.</strong>{' '}
        Sugerido: <strong>{NOMBRE_RESPONSABLE_NOVEDAD[sugerido]}</strong>.{' '}
        {n.responsable
          ? <>Confirmado: <strong>{NOMBRE_RESPONSABLE_NOVEDAD[n.responsable]}</strong>{n.confirmado_por ? ` por ${n.confirmado_por}` : ''} · {hora(n.confirmado_en)}{n.motivo ? ` · «${n.motivo}»` : ''}</>
          : <span className="texto-alerta">Sin confirmar: mientras tanto cuenta la sugerencia.</span>}
      </p>
      {puedeEditar && (
        <details className="agregar no-imprimir" open={!n.responsable && !conMision}>
          <summary>{n.responsable ? 'Cambiar quién responde' : '¿Quién responde por esta novedad?'}</summary>
          <FormularioAccion accion={fijarResponsableNovedad} boton="Confirmar responsable" cancelar={!!n.responsable}>
            <input type="hidden" name="origen" value={n.origen} />
            <input type="hidden" name="asignacion" value={n.asignacion_id} />
            <input type="hidden" name="mision" value={n.mision_id} />
            <input type="hidden" name="sugerido" value={sugerido} />
            <fieldset className="opciones-responsable">
              <legend className="solo-lector">Quién responde</legend>
              {RESPONSABLES.map((r) => (
                <label key={r} className="opcion-responsable">
                  <input type="radio" name="responsable" value={r} defaultChecked={r === actual} required />
                  <span><strong>{NOMBRE_RESPONSABLE_NOVEDAD[r]}{r === sugerido ? ' · sugerido' : ''}</strong><span className="sub-celda">{AYUDA_RESPONSABLE_NOVEDAD[r]}</span></span>
                </label>
              ))}
            </fieldset>
            <label><span className="etiqueta-campo">Motivo (obligatorio si no es el sugerido)</span>
              <input name="motivo" maxLength={500} defaultValue={n.motivo ?? ''} placeholder="Ej.: el cliente descargó con montacargas y rompió sacos" />
            </label>
          </FormularioAccion>
        </details>
      )}
      {historial.length > 0 && (
        <details className="agregar">
          <summary>Historial ({historial.length})</summary>
          <ul className="datos-camion">
            {historial.map((h, k) => (
              <li key={k}>{hora(h.en)} · {h.por ?? '—'}: {h.anterior ? `${NOMBRE_RESPONSABLE_NOVEDAD[h.anterior as keyof typeof NOMBRE_RESPONSABLE_NOVEDAD] ?? h.anterior} → ` : ''}<strong>{NOMBRE_RESPONSABLE_NOVEDAD[h.nuevo as keyof typeof NOMBRE_RESPONSABLE_NOVEDAD] ?? h.nuevo}</strong>{h.motivo ? ` · «${h.motivo}»` : ''}</li>
            ))}
          </ul>
        </details>
      )}
    </div>
  );
}
