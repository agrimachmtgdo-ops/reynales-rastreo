import Link from 'next/link';
import { kgN, pctN, type LineaTurno } from '@/lib/lineaContinua';

/** Cierre de una línea continua: repasa lo ya incorporado (no se vuelve a escribir) y la soya que se asentará como estimada. */
export default function IngredientesCierre({ turnoId, v, faltan }: { turnoId: string; v: LineaTurno; faltan: string[] }) {
  return (
    <div className="pl-aditivos">
      {(v.ingredientes ?? []).filter((x) => x.en_formula || Number(x.kg) > 0).map((x) => (
        <div key={x.producto_id} className="pl-aditivos-fila"><span>{x.nombre}<small> · {x.sin_uso ? `sin uso: ${x.sin_uso}` : `${pctN(x.pct_ejecutado)} de la mezcla, fórmula ${pctN(x.pct)}`}</small></span><strong>{kgN(x.kg)}</strong></div>))}
      <div className="pl-aditivos-fila"><span>{v.soya?.nombre ?? 'Soya industrial'}<small> · estimada; se recalcula con las horas que anote</small></span><strong>{kgN(v.soya?.kg, 0)}</strong></div>
      {faltan.length > 0 && <p role="alert" className="pt-alerta rojo"><strong>Falta {faltan.join(', ')}.</strong> Registre la cantidad o marque «No se usó».</p>}
      <Link href={`/planta/${turnoId}`} className="boton secundario">Revisar en el tablero</Link>
    </div>
  );
}
