import { PantallaPendiente } from '../Piezas';

export default function PaginaAlarmas() {
  return (
    <PantallaPendiente titulo="Alarmas y paradas" e="E4"
      que="Lista de alarmas por prioridad (▲ alta, ◆ media, ■ baja, ⊘ sin conexión) con su reconocimiento, y cada parada con el motivo que propone el sistema y que confirma el operador."
      hoy="Hoy, con E1, la franja de arriba avisa al momento una falla de motor (entrada de falla del ESP32) o un equipo sin conexión por más de 45 s." />
  );
}
