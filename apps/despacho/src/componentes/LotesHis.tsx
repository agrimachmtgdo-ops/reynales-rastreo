import { dictamenHis, type LoteHis } from '@/lib/dictamenHis';
import { fechaHoraBo } from '@/lib/fechas';
import { kg1 } from '@/lib/revisionHise';
import './lotesHis.css';

/** Lotes de HIS-EXT con sus kilos y quién los liberó: el sistema al crearlos o una persona de Calidad. */
export default function LotesHis({ lotes, titulo }: { lotes: LoteHis[]; titulo: string }) {
  if (!lotes.length) return null;
  return (
    <div className="lh">
      <h4>{titulo}</h4>
      <ul>{lotes.map((l) => {
        const d = dictamenHis(l);
        return <li key={l.lote}><span><strong>{l.lote}</strong>{l.silo ? ` · ${l.silo}` : ''}</span><strong className="lh-kg">{(l.kg ?? l.saldo_kg ?? null) == null ? null : kg1(Number(l.kg ?? l.saldo_kg))}</strong>
          <small className={d.clase}>{d.texto}{(l.dictamen === 'calidad' || l.dictamen === 'persona') && l.en ? `: ${l.por ?? 'Calidad'}, ${fechaHoraBo(l.en)}` : ''}</small>
          {l.ingreso_en && <small>En el silo desde el {fechaHoraBo(l.ingreso_en)}{l.respaldos?.length ? ', con respaldo' : ''}</small>}</li>;
      })}</ul>
    </div>
  );
}
