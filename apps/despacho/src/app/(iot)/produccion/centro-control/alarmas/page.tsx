import { leerCentro, leerOperaPlanta, leerParadasHoy } from '../leer';
import { ListaParadas } from '../Paradas';

export const dynamic = 'force-dynamic';

/**
 * Alarmas y paradas: todas las paradas de hoy (1 minuto o más) de las extrusoras, con su motivo y si ya pasó al turno.
 * El historial de alarmas con prioridad y reconocimiento sigue pendiente (E4).
 */
export default async function PaginaAlarmas() {
  const [{ extrusoras }, hoy, operaPlanta] = await Promise.all([leerCentro(), leerParadasHoy(), leerOperaPlanta()]);
  const nombres = Object.fromEntries(extrusoras.map((x) => [x.equipo_id, `Extrusora ${x.n}`]));
  return (
    <>
      <div className="iot-titular">
        <h1>Alarmas y paradas</h1>
        <span className="iot-s">La franja de arriba avisa al momento una falla de motor o un equipo sin conexión por más de 45 s.</span>
      </div>
      <div className="iot-fila">
        <ListaParadas paradas={hoy.paradas} motivos={hoy.motivos} puedeAsignar={operaPlanta} nombres={nombres} leidoMs={hoy.leidoMs} error={hoy.error} />
      </div>
    </>
  );
}
