import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { horaConDia, textoEvento, type EventoTurno } from '@/lib/turnos';
import { anularEvento } from '@/app/planta/acciones';
import CamposFirma from '@/app/planta/CamposFirma';

/**
 * «Lo registrado» en la revisión del turno (obs. 36 y 42): lo más nuevo arriba; la entrada se llama «Consumo de materia
 * prima»; anular queda dentro del menú «⋯» de cada registro y pide confirmación.
 */
export default function RegistrosTurno({ eventos, turnoId, anula, fecha, jefesAnula = null }: {
  eventos: EventoTurno[]; turnoId: string; anula: boolean; fecha: string; jefesAnula?: { id: string; nombre: string }[] | null;
}) {
  if (eventos.length === 0) return <p className="rv-vacio">Todavía no hay registros en este turno.</p>;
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
