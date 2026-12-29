import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import type { ExcepcionHis } from '@/lib/hisExt';
import { resolverExcepcionHisExt } from './accionesHisExt';
import './resolverExcepcion.css';

/** Autorizar o rechazar una entrega sin la cantidad de HIS-EXT. Queda la cuenta de quien está en sesión, no un nombre escrito. */
export default function ResolverExcepcion({ turnoId, x, puede }: { turnoId: string; x: ExcepcionHis; puede: boolean }) {
  if (x.estado !== 'solicitada') return null;
  return (
    <div className="rx">
      <p><strong>{x.por ?? 'Planta'} pide entregar sin la cantidad de HIS-EXT hasta el {fechaHoraBo(x.plazo)}.</strong> Lo declararía {x.responsable}. «{x.causa}»</p>
      {!puede ? <p className="rp-ayuda">La autoriza otra persona de Producción o Gerencia: ni quien la pidió ni quien registró el turno.</p> : (
        <div className="rx-botones">
          <FormularioAccion accion={resolverExcepcionHisExt.bind(null, turnoId, x.id, true)} boton="Autorizar" clase="rx-form"
            confirmar={`Podrán entregar el turno sin esa cantidad hasta el ${fechaHoraBo(x.plazo)}. Queda con su nombre. ¿Autorizar?`}>
            <input type="hidden" name="uid" value={randomUUID()} />
          </FormularioAccion>
          <details><summary>No autorizar</summary>
            <FormularioAccion accion={resolverExcepcionHisExt.bind(null, turnoId, x.id, false)} boton="Rechazar" claseBoton="boton secundario" clase="rx-form">
              <input type="hidden" name="uid" value={randomUUID()} />
              <label>Por qué *<input name="nota" required minLength={5} maxLength={300} autoComplete="off" /></label>
            </FormularioAccion></details>
        </div>)}
    </div>
  );
}
