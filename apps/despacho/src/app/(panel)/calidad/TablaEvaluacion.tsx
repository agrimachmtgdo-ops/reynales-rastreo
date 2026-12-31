import { textoLimite, textoValor } from '@/lib/calidad';
import { TEXTO_DICTAMEN_PARAMETRO, type FilaEvaluacion } from '@/lib/calidadOperativa';
import { fechaHoraBo } from '@/lib/fechas';

/** Resultado vigente de cada parámetro frente a su límite, con unidad y sin redondear antes de comparar. */
export default function TablaEvaluacion({ filas }: { filas: FilaEvaluacion[] }) {
  if (!filas.length) return <p className="cal-nada">El producto no tiene parámetros en su plantilla.</p>;
  return (
    <div className="tabla-desplazable">
      <table className="tabla-valores">
        <thead><tr><th>Parámetro</th><th>Dónde</th><th className="num">Resultado</th><th>Límite</th><th>Dictamen</th><th>Muestra</th></tr></thead>
        <tbody>{filas.map((f) => {
          const d = TEXTO_DICTAMEN_PARAMETRO[f.dictamen]; const p = { tipo: typeof f.valor === 'boolean' || f.aceptado !== null ? 'si_no' as const : 'numero' as const, unidad: f.unidad };
          return (
            <tr key={`${f.parametro_id}:${f.etapa ?? ''}`} className={f.dictamen === 'rechazo' ? 'fuera' : f.dictamen === 'evaluacion' ? 'fuera-evaluacion' : undefined}>
              <td>{f.nombre}{f.etapa ? ` · ${f.etapa}` : ''}{f.obligatorio && ' *'}</td><td>{f.momento === 'planta' ? 'Planta' : 'Externo'}</td><td className="num">{textoValor(p, f.valor)}</td><td>{textoLimite({ ...f, tipo: p.tipo })}</td>
              <td><span className={`etiqueta-estado ${d.clase}`}>{f.dictamen === 'sin_dato' && !f.obligatorio ? 'No exigido' : d.texto}</span></td><td>{f.tomada_en ? fechaHoraBo(f.tomada_en) : '—'}</td>
            </tr>);
        })}</tbody>
      </table>
      <p className="ayuda-campo">* Obligatorio según la plantilla autorizada del producto.</p>
    </div>
  );
}
