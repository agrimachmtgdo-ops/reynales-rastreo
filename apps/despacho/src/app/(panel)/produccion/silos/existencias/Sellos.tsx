import IconoTrazo from '@/componentes/IconoTrazo';
import type { Icono, Sello } from '@/lib/existenciasSilos';

const TRAZO: Record<Icono, string> = {
  duda: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.3-1 .8-1 1.7M12 16.5h.01', nada: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM8 12h8', bien: 'M5 12.5l4.5 4.5L19 7.5',
  aprox: 'M4 10c2.5-3 5-3 8 0s5.500 3 8 0M4 16c2.500-3 5-3 8 0s5.500 3 8 0', alto: 'M12 19V6M6 11l6-6 6 6M5 21h14', alerta: 'M12 4l9 16H3zM12 10v4M12 17h.01',
  balanza: 'M12 4v16M7 20h10M5 7h14M5 7l-2.500 6h5zM19 7l-2.500 6h5z', entra: 'M12 3v11M7 10l5 5 5-5M4 20h16', sale: 'M12 15V4M7 8l5-5 5 5M4 20h16',
};

/** Estados de un silo: color, ícono y texto juntos. */
export default function Sellos({ lista }: { lista: Sello[] }) {
  return <p className="ex-sellos">{lista.map((x) => <span key={x.texto} className={`mz-sello ${x.clase}`}><IconoTrazo d={TRAZO[x.icono]} tamano={14} />{x.texto}</span>)}</p>;
}
