import { ETAPAS, ETIQUETA_ETAPA, esInternacional, type Etapa } from '@reynales/shared';
import IconoSeguimiento from './IconoSeguimiento';

/** «1 dic · 16:02» en la zona del destino. */
export function fechaHoraCorta(iso: string, zona: string): string {
  const d = new Date(iso);
  const fecha = new Intl.DateTimeFormat('es-BO', { day: 'numeric', month: 'short', timeZone: zona }).format(d).replace('.', '');
  const hora = new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: zona }).format(d);
  return `${fecha} · ${hora}`;
}

const NOMBRE_CLIENTE: Partial<Record<Etapa, string>> = { cargado: 'Cargado en fábrica' };

/**
 * Avance del envío para el cliente: horizontal en pantallas anchas y vertical en el celular (CSS).
 * Lista ordenada accesible; la etapa actual lleva aria-current.
 */
export default function EtapasCliente({
  etapa, destinoPais, horas, zona, llegadaEstimada,
}: {
  etapa: Etapa;
  destinoPais: string | null | undefined;
  horas: Partial<Record<Etapa, string>>;
  zona: string;
  /** Texto corto de la llegada estimada (p. ej. «3 dic»), para el paso Entregado pendiente. */
  llegadaEstimada?: string | null;
}) {
  if (etapa === 'cancelado') return <p className="alerta">Envío cancelado.</p>;
  const lista: Etapa[] = esInternacional(destinoPais)
    ? ['programado', 'cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado']
    : ['programado', 'cargado', 'en_ruta', 'entregado'];
  const orden = (e: Etapa) => ETAPAS.indexOf(e);
  const actual = Math.max(0, lista.includes(etapa) ? lista.indexOf(etapa) : lista.filter((p) => orden(p) < orden(etapa)).length - 1);

  return (
    <ol className="etapas-sgc" aria-label="Avance del envío">
      {lista.map((p, i) => {
        const estado = i < actual || (i === actual && etapa === 'entregado') ? 'hecha' : i === actual ? 'actual' : 'pendiente';
        const hora = horas[p];
        const detalle = hora
          ? fechaHoraCorta(hora, zona)
          : p === 'entregado' && llegadaEstimada ? `Est. ${llegadaEstimada}` : estado === 'pendiente' ? 'Pendiente' : '';
        return (
          <li key={p} className={estado} aria-current={estado === 'actual' ? 'step' : undefined}>
            <span className="marca-sgc" aria-hidden="true">
              {estado === 'hecha' ? <IconoSeguimiento nombre="check" /> : estado === 'actual' ? <IconoSeguimiento nombre={p === 'programado' ? 'reloj' : 'camion'} /> : i + 1}
            </span>
            <span className="texto-sgc">
              <span className="nombre-sgc">{NOMBRE_CLIENTE[p] ?? ETIQUETA_ETAPA[p]}</span>
              {detalle && <span className="hora-sgc">{detalle}</span>}
            </span>
            <span className="visualmente-oculto">{estado === 'hecha' ? ' (completada)' : estado === 'actual' ? ' (etapa actual)' : ' (pendiente)'}</span>
          </li>
        );
      })}
    </ol>
  );
}
