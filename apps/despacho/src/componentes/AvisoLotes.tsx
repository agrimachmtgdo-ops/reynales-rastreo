import Link from 'next/link';
import { textoObjecion, type ObjecionLote } from '@/lib/calidadSalidas';
import './salidas.css';

/** Qué lote objeta Calidad, en qué estado está y qué falta. En rojo si impide; en ámbar si solo advierte. */
export default function AvisoLotes({ titulo, objeciones, excepcion }: { titulo: string; objeciones: ObjecionLote[]; excepcion?: string }) {
  if (objeciones.length === 0) return null;
  const impide = objeciones.some((o) => o.impide);
  const pedible = excepcion && objeciones.some((o) => o.admite_excepcion && !o.excepcion);
  return (
    <div className={`aviso-lotes${impide ? ' impide' : ''}`} role={impide ? 'alert' : 'note'}>
      <strong>{titulo}</strong>
      <ul>{objeciones.map((o) => <li key={o.codigo}>{textoObjecion(o)}</li>)}</ul>
      {pedible && <p><Link href={excepcion}>Pedir una excepción a Gerencia</Link></p>}
    </div>
  );
}
