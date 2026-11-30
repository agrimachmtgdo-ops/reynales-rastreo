import { TEXTO_ESTADO, type EstadoServicio as Estado } from '@/lib/evaluacion';

/** Colores de cada estado (el texto y el ícono van siempre, para leerlo sin color o impreso en blanco y negro). */
export const COLOR_ESTADO: Record<Estado, string> = { cumple: '#00963F', atencion: '#E2A900', no_cumple: '#B3261E', pocos_datos: '#8a8a8a' };

function Icono({ estado }: { estado: Estado }) {
  const comun = { width: 14, height: 14, viewBox: '0 0 16 16', 'aria-hidden': true, fill: 'none', stroke: 'currentColor', strokeWidth: 2.2, strokeLinecap: 'round' as const, strokeLinejoin: 'round' as const };
  switch (estado) {
    case 'cumple': return <svg {...comun}><path d="M3 8.5l3.2 3L13 4.5" /></svg>;
    case 'atencion': return <svg {...comun}><path d="M8 3.5v6" /><circle cx="8" cy="12.5" r="0.6" fill="currentColor" /></svg>;
    case 'no_cumple': return <svg {...comun}><path d="M4 4l8 8M12 4l-8 8" /></svg>;
    default: return <svg {...comun}><circle cx="4" cy="8" r="0.8" fill="currentColor" /><circle cx="8" cy="8" r="0.8" fill="currentColor" /><circle cx="12" cy="8" r="0.8" fill="currentColor" /></svg>;
  }
}

/** Etiqueta de estado: ícono + texto. */
export default function EstadoServicio({ estado }: { estado: Estado }) {
  return (
    <span className={`estado-servicio estado-${estado}`}>
      <Icono estado={estado} />
      {TEXTO_ESTADO[estado]}
    </span>
  );
}

/** Marca junto a un indicador: ✓ en meta, ! debajo (con texto oculto para lectores de pantalla). */
export function MarcaIndicador({ cumple }: { cumple: boolean | null }) {
  if (cumple === null) return null;
  return (
    <span className={cumple ? 'marca-indicador ok' : 'marca-indicador bajo'} title={cumple ? 'En meta' : 'Debajo de la meta'}>
      <Icono estado={cumple ? 'cumple' : 'atencion'} />
      <span className="solo-lector">{cumple ? 'En meta' : 'Debajo de la meta'}</span>
    </span>
  );
}
