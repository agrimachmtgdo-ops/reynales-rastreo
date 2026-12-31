import { randomUUID } from 'node:crypto';
import CampoHora from '@/componentes/CampoHora';
import FormularioAccion from '@/componentes/FormularioAccion';
import { NOMBRE_ACCION, pasoExtrusora, type MarchaTurno } from '@/lib/extrusorasTurno';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { registrarExtrusora } from './accionesExtrusoras';
import './extrusorasTurno.css';

/** Arranque y parada de cada extrusora: los anota Producción con la hora real. Calidad los lee para saber cuándo toca cada prueba. */
export default function ExtrusorasTurno({ turnoId, v, edita }: { turnoId: string; v: MarchaTurno; edita: boolean }) {
  const faltan = v.equipos.filter((e) => pasoExtrusora(e).sigue === 'arranque').length;
  return (
    <section className="tarjeta ex" aria-labelledby="ex-titulo">
      <h2 id="ex-titulo">Arranque y parada de las extrusoras</h2>
      {edita && faltan > 0 && <p className="ayuda">Anote la hora real de cada una.{v.obligatorio ? ' El turno no se cierra sin el arranque y la parada.' : ''}</p>}
      <ul>
        {v.equipos.map((e) => {
          const p = pasoExtrusora(e); const uid = randomUUID();
          const corregibles = (['arranque', 'parada'] as const).filter((a) => (a === 'arranque' ? !!e.arranque || !!e.sin_trabajo : !!e.parada));
          return (
            <li key={e.id}>
              <div className="ex-cabeza"><strong>{e.nombre}</strong><span className={`etiqueta-estado ${p.tono}`}>{p.texto}</span></div>
              {edita && p.sigue && (
                <FormularioAccion accion={registrarExtrusora.bind(null, turnoId, e.id)} boton={p.sigue === 'arranque' ? 'Registrar arranque' : 'Registrar parada final'} clase="ex-form">
                  <input type="hidden" name="uid" value={uid} /><input type="hidden" name="accion" value={p.sigue} />
                  <label>{p.sigue === 'arranque' ? 'Hora de arranque' : 'Hora de parada final'} *<CampoHora name="hora" required /></label>
                </FormularioAccion>
              )}
              {edita && (corregibles.length > 0 || !e.rojo_fenol) && (
                <details>
                  <summary>{corregibles.length ? 'Corregir' : 'No trabajó en el turno'}</summary>
                  {corregibles.map((a) => (
                    <FormularioAccion key={a} accion={registrarExtrusora.bind(null, turnoId, e.id)} boton={`Corregir ${a === 'arranque' ? 'arranque' : 'parada'}`} claseBoton="boton secundario" clase="ex-form">
                      <input type="hidden" name="uid" value={randomUUID()} /><input type="hidden" name="accion" value={a} />
                      <label>{a === 'arranque' ? 'Hora de arranque' : 'Hora de parada final'} *<CampoHora name="hora" required /></label>
                      <label>Motivo de la corrección *<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" /></label>
                    </FormularioAccion>
                  ))}
                  {!e.sin_trabajo && !e.rojo_fenol && (
                    <FormularioAccion accion={registrarExtrusora.bind(null, turnoId, e.id)} boton="Declarar que no trabajó" claseBoton="boton secundario" clase="ex-form">
                      <input type="hidden" name="uid" value={randomUUID()} /><input type="hidden" name="accion" value="sin_trabajo" />
                      <label>¿Por qué no trabajó? *<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" placeholder="Ej. sin materia prima" /></label>
                    </FormularioAccion>
                  )}
                </details>
              )}
              {(e.registros.length > 2 || e.registros.some((r) => r.motivo)) && (
                <details><summary>Registros anteriores ({e.registros.length})</summary>
                  <ol>{e.registros.map((r) => <li key={r.registrado_en + r.accion}>{NOMBRE_ACCION[r.accion]}{r.ocurrido_en ? ` ${horaLaPaz(r.ocurrido_en)}` : ''} · anotó {r.por ?? '—'} a las {horaLaPaz(r.registrado_en)}{r.motivo ? `: «${r.motivo}»` : ''}</li>)}</ol></details>
              )}
            </li>);
        })}
      </ul>
    </section>
  );
}
