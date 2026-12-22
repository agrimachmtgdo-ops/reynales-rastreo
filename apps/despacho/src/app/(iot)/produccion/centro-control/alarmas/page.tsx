import AvisoLectura from '@/componentes/AvisoLectura';
import { leerCentro, leerParadasHoy } from '../leer';
import { ListaParadas } from '../Paradas';

export const dynamic = 'force-dynamic';

/**
 * Alarmas y paradas: las paradas de hoy que marcó el ESP32 (1 minuto o más) contra las que el jefe anotó en el turno.
 * El historial de alarmas con prioridad y reconocimiento sigue pendiente (E4).
 */
export default async function PaginaAlarmas() {
  const [{ extrusoras }, hoy] = await Promise.all([leerCentro(), leerParadasHoy()]);
  const nombres = Object.fromEntries(extrusoras.map((x) => [x.equipo_id, `Extrusora ${x.n}`]));
  return (
    <>
      <AvisoLectura />
      <div className="iot-titular">
        <h1>Alarmas y paradas</h1>
        <span className="iot-s">La franja de arriba avisa al momento una falla de motor o un equipo sin conexión por más de 45 s.</span>
      </div>
      <div className="iot-fila">
        <ListaParadas filas={hoy.filas} totales={hoy.totales} nombres={nombres} error={hoy.error} cortes={hoy.cortes} leidoMs={hoy.leidoMs} />
      </div>
    </>
  );
}
