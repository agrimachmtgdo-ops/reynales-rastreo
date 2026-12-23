import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { METODOS_HIS, estadoHisExt, type HisExtTurno } from '@/lib/hisExt';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { kgTexto } from '@/lib/turnos';
import { anularConstanciaHisExt, confirmarHisExt, registrarHisExt } from './accionesHisExt';

/** HIS-EXT del turno: el cierre ya no lo descuenta solo. Se registra lo usado o se deja constancia de que no se usó. */
export default function HisExtDelTurno({ turnoId, v }: { turnoId: string; v: HisExtTurno }) {
  const e = estadoHisExt(v);
  const registrado = Number(v.registrado_kg ?? 0);
  const abierto = v.puede && !v.confirmacion;
  return (
    <section className="pt-seccion hx" aria-labelledby="hx-titulo">
      <h2 id="hx-titulo">HIS-EXT usado en el turno <small className="pl-sub">{v.silo ?? 'HIS-EXT'} · disponible {kgTexto(Number(v.saldo_kg ?? 0))}</small></h2>
      <p className={`pt-alerta ${e.tono}`} role="status"><strong>{e.texto}</strong></p>
      {(v.registros ?? []).map((r) => (
        <div key={r.id} className="pl-aditivos-fila"><span>{horaLaPaz(r.registrado_en)}<small> · {r.nota ?? (r.estimada ? 'Estimado' : 'Registrado')}</small></span><strong>{kgTexto(Number(r.kg))}</strong></div>
      ))}
      {v.confirmacion?.nota && <p className="ayuda">Constancia de las {horaLaPaz(v.confirmacion.registrado_en)}: {v.confirmacion.nota}</p>}
      {abierto && (
        <div className="hx-opciones">
          {Number(v.saldo_kg ?? 0) > 0 && <FormularioAccion accion={registrarHisExt.bind(null, turnoId)} boton="Registrar HIS-EXT" clase="hx-form">
            <input type="hidden" name="uid" value={randomUUID()} />
            <div className="hx-campos">
              <label>Kilos usados<input name="kg" inputMode="decimal" autoComplete="off" maxLength={9} placeholder="Ej. 2.700" required /></label>
              <label>¿Cómo se conoce la cantidad?
                <select name="metodo" defaultValue="big_bags">{METODOS_HIS.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}</select></label>
              <label>De dónde sale<input name="nota" autoComplete="off" maxLength={200} placeholder="Ej. 3 big bags de 900 kg" /></label>
            </div>
            <label className="hx-total"><input type="checkbox" name="es_total" value="1" /> Es todo el HIS-EXT del turno</label>
          </FormularioAccion>}
          <FormularioAccion accion={confirmarHisExt.bind(null, turnoId)} boton={registrado > 0 ? 'Confirmar que no se usó más' : 'Confirmar que no se usó'} claseBoton="boton secundario" clase="hx-form">
            <label>{registrado > 0 ? 'Observación (opcional)' : '¿Cómo se comprobó que no se usó?'}
              <input name="nota" autoComplete="off" maxLength={200} placeholder="Ej. big bags contados, sin movimiento" required={registrado <= 0} /></label>
          </FormularioAccion>
        </div>
      )}
      {v.puede && v.confirmacion && (
        <details className="hx-corregir"><summary>Corregir la constancia</summary>
          <FormularioAccion accion={anularConstanciaHisExt.bind(null, turnoId)} boton="Anular constancia" claseBoton="boton secundario" clase="hx-form">
            <label>Motivo<input name="motivo" autoComplete="off" maxLength={200} required /></label>
          </FormularioAccion>
        </details>
      )}
    </section>
  );
}
