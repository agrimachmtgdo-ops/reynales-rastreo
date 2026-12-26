import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { horaConDia, textoEvento, type EventoTurno } from '@/lib/turnos';
import { anularEvento } from '@/app/planta/acciones';
import CamposFirma from '@/app/planta/CamposFirma';
import type { QuienRegistro } from '@/lib/turnoCancelar';
import '@/app/planta/cancelarTurno.css';

/**
 * «Lo registrado» en la revisión del turno (obs. 36 y 42): lo más nuevo arriba; la entrada se llama «Consumo de materia
 * prima»; anular queda dentro del menú «⋯» de cada registro y pide confirmación.
 */
export default function RegistrosTurno({ eventos, turnoId, anula, fecha, jefesAnula = null, quien = [] }: {
  eventos: EventoTurno[]; turnoId: string; anula: boolean; fecha: string; jefesAnula?: { id: string; nombre: string }[] | null;
  /** Quién cargó cada registro y si un envasado se cargó fuera del horario del turno. */
  quien?: QuienRegistro[];
}) {
  if (eventos.length === 0) return <p className="rv-vacio">Todavía no hay registros en este turno.</p>;
  const de = new Map(quien.map((x) => [x.evento_id, x]));
  return (
    <ul className="rv-registros">
      {[...eventos].sort((a, b) => b.registrado_en.localeCompare(a.registrado_en)).map((e) => {
        const t = textoEvento(e);
        const titulo = t.titulo.replace('Consumo de subproducto', 'Consumo de materia prima').replace('Consumo de soya', 'Consumo de materia prima (soya)');
        return (
          <li key={e.id} className={`rv-registro${e.anulado_en ? ' anulado' : ''}`}>
            <time dateTime={e.registrado_en}>{horaConDia(e.registrado_en, fecha)}</time>
            <div className="rv-registro-texto">
              <strong>{titulo}</strong>
              {t.detalle && <span>{t.detalle}</span>}
              {de.get(e.id)?.usuario && <span>Registró {de.get(e.id)!.usuario}</span>}
              {de.get(e.id)?.fuera_de_horario && !e.anulado_en && <span className="ct-fuera">Cargado fuera del horario del turno</span>}
              {e.anulado_en && <span className="rv-anulado">Anulado: {e.motivo_anulacion}</span>}
            </div>
            {anula && !e.anulado_en && !e.asiento_estimado && (
              <details className="rv-menu">
                <summary aria-label="Más acciones del registro">⋯</summary>
                <div className="rv-menu-caja">
                  <FormularioAccion accion={anularEvento.bind(null, e.id, turnoId)} boton="Anular registro" claseBoton="boton secundario boton-chico" cancelar
                    confirmar="Se anulará este registro: queda tachado con el motivo y cambia el balance del turno. ¿Anular?">
                    <label>Por qué se anula <Req /><input name="motivo" required maxLength={300} placeholder="Ej. Un cero de más" autoComplete="off" /></label>
                    {jefesAnula && <CamposFirma jefes={jefesAnula} />}
                  </FormularioAccion>
                </div>
              </details>
            )}
          </li>
        );
      })}
    </ul>
  );
}
