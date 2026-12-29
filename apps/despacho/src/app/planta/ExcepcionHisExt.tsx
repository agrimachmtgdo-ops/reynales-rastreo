import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import type { HisExtTurno } from '@/lib/hisExt';
import { excepcionHisExt } from './accionesHisExt';

const local = (ms: number) => new Date(ms - 4 * 3_600_000).toISOString().slice(0, 16);

/** Entregar sin conocer la cantidad: queda quién la declara, hasta cuándo, por qué y quién lo autorizó. No registra kilos. */
export default function ExcepcionHisExt({ turnoId, v }: { turnoId: string; v: HisExtTurno }) {
  const x = v.entrega?.excepcion, ahora = Date.now();
  if (!v.entrega?.falta) return null;
  return (<>
    {x && <p className={`pt-alerta ${x.vencida ? 'rojo' : 'oro'}`}><strong>{x.vencida ? `El plazo venció el ${fechaHoraBo(x.plazo)}.` : `Entrega con excepción hasta el ${fechaHoraBo(x.plazo)}.`}</strong> Lo declara {x.responsable}. Autorizó {x.autoriza}. «{x.causa}» El turno no se aprueba hasta declararlo.</p>}
    <details className="hx-corregir"><summary>{x ? 'Cambiar la excepción' : 'No puedo determinar la cantidad ahora'}</summary>
      <FormularioAccion accion={excepcionHisExt.bind(null, turnoId)} boton="Guardar excepción" claseBoton="boton secundario" clase="hx-form">
        <p className="ayuda">Permite entregar el turno. No registra kilos, no se toma como cero y la aprobación sigue bloqueada.</p>
        <input type="hidden" name="uid" value={randomUUID()} />
        <div className="hx-campos">
          <label>Quién lo va a declarar *<input name="responsable" required minLength={3} maxLength={80} autoComplete="off" /></label>
          <label>Hasta cuándo *<input type="datetime-local" name="plazo" required min={local(ahora)} max={local(ahora + 72 * 3_600_000)} /></label>
          <label>Quién lo autoriza *<input name="autoriza" required minLength={3} maxLength={80} autoComplete="off" /></label>
        </div>
        <label>Por qué no se conoce *<textarea name="causa" rows={2} required minLength={20} maxLength={500} placeholder="Ej. la balanza está sin energía y los big bags no se pesaron" /></label>
      </FormularioAccion>
    </details>
  </>);
}
