import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import { textoExcepcionHis, TIPO_INCIDENCIA, type HisExtTurno } from '@/lib/hisExt';
import { incidenciaHisExt, pedirExcepcionHisExt } from './accionesHisExt';

const local = (ms: number) => new Date(ms - 4 * 3_600_000).toISOString().slice(0, 16);

/** Lo que no es ni kilos ni «no se usó»: una incidencia que lo explica, o pedir unas horas más. Ninguna de las dos descuenta kilos. */
export default function ExcepcionHisExt({ turnoId, v }: { turnoId: string; v: HisExtTurno }) {
  const x = v.entrega?.excepcion, ahora = Date.now(), tope = v.entrega?.tope_h ?? 12;
  if (!v.entrega?.falta) return null;
  const t = x ? textoExcepcionHis(x, fechaHoraBo) : null;
  return (<>
    {t && x && <p className={`pt-alerta ${t.tono}`} role="status"><strong>{t.titulo}</strong> {t.detalle} <small>Motivo del pedido: «{x.causa}»</small></p>}
    <details className="hx-corregir"><summary>Se usó, pero no se puede registrar el consumo</summary>
      <FormularioAccion accion={incidenciaHisExt.bind(null, turnoId, true)} boton="Declarar con la incidencia" claseBoton="boton secundario" clase="hx-form"
        confirmar="El turno queda declarado con la incidencia y sin descontar kilos. ¿Declarar así?" accionConfirmar="Sí, declarar">
        <p className="ayuda">Por ejemplo, un big bag que no figura en libros. Permite entregar; no descuenta kilos y quien apruebe tiene que escribir su motivo.</p>
        <input type="hidden" name="uid" value={randomUUID()} />
        <div className="hx-campos">
          <label>Qué ocurrió *<select name="tipo" required defaultValue={Number(v.saldo_kg ?? 0) > 0 ? 'otro' : 'sin_saldo'}>{Object.entries(TIPO_INCIDENCIA).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></label>
          <label>Lote, si se conoce<input name="lote" maxLength={40} autoComplete="off" /></label>
          <label>Kilos, si se conocen<input name="kg" inputMode="decimal" maxLength={9} autoComplete="off" /></label>
        </div>
        <label>Descripción *<textarea name="nota" rows={2} required minLength={20} maxLength={500} /></label>
      </FormularioAccion>
    </details>
    {!x?.vigente && <details className="hx-corregir"><summary>{x?.estado === 'solicitada' ? 'Cambiar la solicitud' : 'Todavía no se conoce la cantidad: pedir una excepción'}</summary>
      <FormularioAccion accion={pedirExcepcionHisExt.bind(null, turnoId)} boton="Pedir la excepción" claseBoton="boton secundario" clase="hx-form">
        <p className="ayuda">Dura {tope} horas como máximo y la autoriza otra persona de Producción o Gerencia, con su cuenta. No registra kilos y el turno no se aprueba hasta declararlos.</p>
        <input type="hidden" name="uid" value={randomUUID()} />
        <div className="hx-campos">
          <label>Quién lo va a declarar *<input name="responsable" required minLength={3} maxLength={80} autoComplete="off" /></label>
          <label>Hasta cuándo *<input type="datetime-local" name="plazo" required min={local(ahora)} max={local(ahora + tope * 3_600_000)} /></label>
        </div>
        <label>Por qué no se conoce *<textarea name="causa" rows={2} required minLength={20} maxLength={500} placeholder="Ej. la balanza está sin energía y los big bags no se pesaron" /></label>
      </FormularioAccion>
    </details>}
  </>);
}
