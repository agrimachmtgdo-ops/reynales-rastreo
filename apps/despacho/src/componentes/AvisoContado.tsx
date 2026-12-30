import { textoContado, type ContadoRechazado } from '@/lib/contadoImpago';
import './salidas.css';

/** Venta al contado con el cobro rechazado: qué pasó, quién lo resuelve y, si la hay, la autorización de Gerencia. */
export default function AvisoContado({ venta, children }: { venta: ContadoRechazado | undefined; children?: React.ReactNode }) {
  if (!venta) return null;
  const t = textoContado(venta);
  return (
    <div className={`aviso-lotes${t.tono === 'impide' ? ' impide' : ''}`} role={t.tono === 'impide' ? 'alert' : 'note'}>
      <strong>{t.titulo}</strong>
      {t.lineas.map((x) => <p key={x}>{x}</p>)}
      {children}
    </div>
  );
}
