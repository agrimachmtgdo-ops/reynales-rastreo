import { PantallaPendiente } from '../Piezas';

export default function PaginaTurno() {
  return (
    <PantallaPendiente titulo="Turno e indicadores" e="E4"
      que="Resumen de cada turno por extrusora: horas en marcha, producción estimada contra envasado del ERP, energía y kWh por tonelada, paradas, disponibilidad y reporte en PDF y CSV."
      hoy="Hoy, con E1, las horas de marcha y los arranques del día se ven en Planta y en cada extrusora." />
  );
}
