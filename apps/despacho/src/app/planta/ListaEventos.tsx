import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { horaConDia, textoEvento, type EventoTurno } from '@/lib/turnos';
import { anularEvento } from './acciones';
import CamposFirma from './CamposFirma';
import type { QuienRegistro } from '@/lib/turnoCancelar';
import './cancelarTurno.css';

/** «Lo registrado» del turno, lo más nuevo arriba. Con anular cuando el turno todavía admite cambios. */
/** fecha: la del turno; un evento de otro día muestra el día («vie 4 · 04:07»). */
/** jefesAnula: con «Anular con la firma del jefe» encendido, los jefes que firman la anulación (jefe y PIN). */
export default function ListaEventos({ eventos, turnoId, anula, fecha, jefesAnula = null, quien = [] }: {
  eventos: EventoTurno[]; turnoId: string; anula: boolean; fecha: string; jefesAnula?: { id: string; nombre: string }[] | null;
  /** Quién cargó cada registro y si un envasado se cargó fuera del horario del turno. */
  quien?: QuienRegistro[];
}) {
  if (eventos.length === 0) return <p className="ayuda pl-vacio">Todavía no hay registros en este turno.</p>;
  const de = new Map(quien.map((x) => [x.evento_id, x]));
  return (
    <ul className="pl-registro">
      {[...eventos].sort((a, b) => b.registrado_en.localeCompare(a.registrado_en)).map((e) => {
        const t = textoEvento(e);
        return (
          <li key={e.id} className={`pl-evento pl-evento-${e.tipo}${e.anulado_en ? ' anulado' : ''}`}>
            <time className="pl-evento-hora" dateTime={e.registrado_en}>{horaConDia(e.registrado_en, fecha)}</time>
            <strong>{t.titulo}</strong>
            {t.detalle && <span>{t.detalle}</span>}
            {de.get(e.id)?.usuario && <span>Registró {de.get(e.id)!.usuario}</span>}
            {de.get(e.id)?.fuera_de_horario && !e.anulado_en && <span className="ct-fuera">Cargado fuera del horario del turno</span>}
            {e.anulado_en && <span className="pl-evento-anulado">Anulado: {e.motivo_anulacion}</span>}
            {anula && !e.anulado_en && !e.asiento_estimado && (
              <details className="pl-anular">
                <summary>Anular</summary>
                <FormularioAccion accion={anularEvento.bind(null, e.id, turnoId)} boton="Anular registro" claseBoton="boton secundario boton-chico" cancelar>
                  <label>Por qué se anula <Req /><input name="motivo" required maxLength={300} placeholder="Ej. Un cero de más" autoComplete="off" /></label>
                  {jefesAnula && <CamposFirma jefes={jefesAnula} />}
                </FormularioAccion>
              </details>
            )}
          </li>
        );
      })}
    </ul>
  );
}
