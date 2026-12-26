import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { estadoHisExt, type HisExtTurno } from '@/lib/hisExt';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { kgTexto } from '@/lib/turnos';
import { anularConstanciaHisExt } from './accionesHisExt';
import DeclaracionHisExt from './DeclaracionHisExt';

/** HIS-EXT del turno: el cierre ya no lo descuenta solo. Se registra lo usado o se deja constancia de que no se usó. */
export default function HisExtDelTurno({ turnoId, v, dentro }: { turnoId: string; v: HisExtTurno; /** Dentro de la operación de turno, que ya muestra el estado y el saldo. */ dentro?: { sinSaldo: boolean } }) {
  const e = estadoHisExt(v);
  const registrado = Number(v.registrado_kg ?? 0);
  const abierto = v.puede && !v.confirmacion;
  return (
    <section className="pt-seccion hx" aria-labelledby="hx-titulo">
      {dentro ? <h2 id="hx-titulo" className="solo-lector">Declaración de HIS-EXT</h2> : <>
        <h2 id="hx-titulo">HIS-EXT usado en el turno <small className="pl-sub">{v.silo ?? 'HIS-EXT'} · disponible {kgTexto(Number(v.saldo_kg ?? 0))}</small></h2>
        <p className={`pt-alerta ${e.tono}`} role="status"><strong>{e.texto}</strong></p></>}
      {(v.registros ?? []).map((r) => (
        <div key={r.id} className="pl-aditivos-fila"><span>{horaLaPaz(r.registrado_en)}<small> · {r.nota ?? (r.estimada ? 'Estimado' : 'Registrado')}</small></span><strong>{kgTexto(Number(r.kg))}</strong></div>
      ))}
      {!dentro && v.confirmacion?.nota && <p className="ayuda">Constancia de las {horaLaPaz(v.confirmacion.registrado_en)}: {v.confirmacion.nota}</p>}
      {abierto && (
        <DeclaracionHisExt turnoId={turnoId} uid={randomUUID()} silo={v.silo ?? 'HIS-EXT'} saldoKg={dentro?.sinSaldo ? null : Number(v.saldo_kg ?? 0)} registradoKg={registrado} />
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
