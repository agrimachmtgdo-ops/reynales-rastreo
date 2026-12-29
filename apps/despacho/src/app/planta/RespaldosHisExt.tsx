import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import '@/componentes/lotesHis.css';
import { fechaHoraBo } from '@/lib/fechas';
import { avisoRespaldo, type RespaldosHis } from '@/lib/hisExt';
import { kg1 } from '@/lib/revisionHise';
import { anularRespaldoHisExt, respaldarHisExt } from './accionesHisExt';

const local = (iso: string) => new Date(new Date(iso).getTime() - 4 * 3_600_000).toISOString().slice(0, 16);

/** HIS-EXT guardado después del cierre: qué falta respaldar, quién lo respaldó y lo anulado. Sirve en planta y en «Revisar turno». */
export default function RespaldosHisExt({ turnoId, r, aviso }: { turnoId: string; r: RespaldosHis | null | undefined; /** Clase del aviso de cada pantalla. */ aviso: string }) {
  if (!r?.aplica || !((r.tardios?.length ?? 0) + (r.respaldos?.length ?? 0))) return null;
  const falta = avisoRespaldo(r);
  return (
    <div className="lh lh-respaldos">
      <h4>Ingresos de HIS-EXT guardados después del cierre</h4>
      {falta && <p className={aviso} role="status">{falta}</p>}
      <ul>
        {(r.tardios ?? []).map((x) => (
          <li key={x.movimiento_id}><span><strong>{x.lote}</strong> · {x.silo}</span><strong className="lh-kg">{x.kg == null ? null : kg1(Number(x.kg))}</strong>
            <small className="oro">Sin respaldo. Se guardó el {fechaHoraBo(x.guardado_en)}{x.por ? `, ${x.por}` : ''}</small>
            {r.puede && r.cierre && (
              <details className="hx-corregir no-imprimir"><summary>Dar el respaldo de {x.lote}</summary>
                <FormularioAccion accion={respaldarHisExt.bind(null, turnoId, x.movimiento_id)} boton="Registrar respaldo" claseBoton="boton secundario" clase="hx-form"
                  confirmar="Queda con su nombre y no se edita ni se borra: solo se anula con motivo. Con su respaldo declara otra persona. ¿Registrarlo?" accionConfirmar="Sí, registrar">
                  <input type="hidden" name="uid" value={randomUUID()} />
                  <div className="hx-campos">
                    <label>Cuándo entró al silo *<input type="datetime-local" name="hora" required max={local(r.cierre)} /></label>
                    <label>Kilos que respalda *<input name="kg" inputMode="decimal" required maxLength={9} autoComplete="off" defaultValue={x.kg == null ? '' : String(x.kg).replace('.', ',')} /></label>
                  </div>
                  <label>Documento o evidencia *<input name="documento" required minLength={5} maxLength={200} autoComplete="off" placeholder="Ej. boleta de balanza y su número" /></label>
                  <label>Por qué se guardó después *<textarea name="motivo" rows={2} required minLength={10} maxLength={500} /></label>
                </FormularioAccion></details>
            )}</li>
        ))}
        {(r.respaldos ?? []).map((x) => (
          <li key={x.id}><span><strong>{x.lote}</strong> · {x.silo}</span><strong className="lh-kg">{x.kg == null ? null : kg1(Number(x.kg))}</strong>
            <small className={x.anulado_en ? 'rojo' : 'verde'}>{x.anulado_en ? `Respaldo anulado por ${x.anulado_por ?? 'Producción'} el ${fechaHoraBo(x.anulado_en)}: «${x.motivo_anulacion}»` : `Respaldado: entró el ${fechaHoraBo(x.hora_efectiva)}`}</small>
            <small>{x.anulado_en ? `Decía que entró el ${fechaHoraBo(x.hora_efectiva)}. ` : ''}{x.documento}. «{x.motivo}» {x.por ?? 'Producción'}, {fechaHoraBo(x.en)}</small>
            {r.autoriza && !x.anulado_en && (
              <details className="hx-corregir no-imprimir"><summary>Anular el respaldo</summary>
                <FormularioAccion accion={anularRespaldoHisExt.bind(null, turnoId, x.id)} boton="Anular respaldo" claseBoton="boton secundario" clase="hx-form"
                  confirmar="Si ya se declaró HIS-EXT con este respaldo, el turno no se aprueba hasta corregirlo. ¿Anular?">
                  <label>Motivo *<input name="motivo" required minLength={10} maxLength={300} autoComplete="off" /></label>
                </FormularioAccion></details>
            )}</li>
        ))}
      </ul>
    </div>
  );
}
