import Link from 'next/link';
import { fechaHoraBo } from '@/lib/fechas';
import { CLASE_MOVIMIENTO, TEXTO_CALIDAD, atrasoHoras, diferenciaBalance, grupoCalidad, nombreEstado, type EstadoSilo, type SiloExistencia } from '@/lib/existenciasSilos';
import { kilos } from './TarjetaSilo';

const signo = (n: number) => (Math.round(n) === 0 ? '0 kg' : `${n > 0 ? '+' : '−'}${kilos(Math.abs(n))}`);

/** Balance del silo desde su último control físico, sus lotes y sus movimientos vigentes, cada uno a la hora en que ocurrió. */
export default function DetalleSilo({ silo: s, estado: e, cerrar }: { silo: SiloExistencia; estado: EstadoSilo; cerrar: string }) {
  const b = s.balance, dif = diferenciaBalance(s);
  const filas: [string, string][] = [
    ['Saldo inicial', kilos(Number(b.inicial_kg))], ['Producción ingresada', signo(Number(b.produccion_kg))], ['Transferencias recibidas', signo(Number(b.recibidas_kg))],
    ['Envasados', signo(-Number(b.envasados_kg))], ['Transferencias realizadas', signo(-Number(b.realizadas_kg))], ['Ajustes autorizados', signo(Number(b.ajustes_kg))],
  ];
  return (
    <section className="mz-tarjeta" id="movimientos" aria-labelledby="ex-mov">
      <div className="mz-cabeza"><h2 id="ex-mov">Movimientos de {s.codigo}</h2><Link href={cerrar}>Cerrar detalle</Link></div>
      <div className="ex-detalle">
        <div>
          <h3>Balance</h3>
          <p className="mz-gris">{b.desde ? `Desde el último control físico, el ${fechaHoraBo(b.desde)}.` : 'Desde el primer registro: este silo nunca se contó.'}</p>
          <dl className="ex-balance">{filas.map(([t, v]) => <div key={t}><dt>{t}</dt><dd>{v}</dd></div>)}
            <div className="ex-total"><dt>Saldo registrado</dt><dd>{kilos(Number(s.saldo_kg ?? 0))}</dd></div></dl>
          <p className={dif === 0 ? 'mz-gris' : 'ex-alerta'}>{dif === 0 ? 'Los movimientos y el saldo de los lotes coinciden. Eso no comprueba que la harina esté en el silo.' : `Los movimientos no coinciden con el saldo de los lotes: ${kilos(Math.abs(dif))} de diferencia.`}</p>
          {s.turno_pendiente && <p className="mz-gris">Atención: {s.turno_pendiente.texto}.</p>}
        </div>
        <div>
          <h3>Lotes con saldo</h3>
          {!s.lotes ? <p className="mz-gris">Se muestran solo con los datos actuales.</p> : s.lotes.length === 0 ? <p className="mz-gris">{e.existencia === 'vacio_comprobado' ? 'Ninguno: el silo se comprobó vacío.' : 'Ninguno en libros. Eso no prueba que el silo esté vacío.'}</p> : (
            <ul className="ex-lotes">{s.lotes.map((l) => (
              <li key={l.id}><Link href={`/lotes/${l.id}`}>{l.codigo}</Link><strong>{kilos(Number(l.saldo_kg))}</strong>
                <span className={`mz-sello ${TEXTO_CALIDAD[grupoCalidad(l.estado)].clase}`}>{nombreEstado(l.estado)}</span>
                {Number(l.sin_control_kg) > 0 && <small className="ex-alerta">{kilos(Number(l.sin_control_kg))} entraron después del análisis</small>}</li>))}</ul>)}
        </div>
      </div>
      <h3>Últimos movimientos</h3>
      {s.detalle.length === 0 ? <p className="mz-gris">Sin movimientos registrados.</p> : (
        <ol className="ex-movimientos">{s.detalle.map((m, i) => { const h = atrasoHoras(m); return (
          <li key={`${m.en}-${i}`}><time dateTime={m.en}>{fechaHoraBo(m.en)}</time>
            <span>{m.turno_id ? <Link href={`/produccion/turnos/${m.turno_id}`}>{CLASE_MOVIMIENTO[m.clase]}</Link> : CLASE_MOVIMIENTO[m.clase]}{h ? <small>Se cargó {h} horas después</small> : null}</span>
            <strong>{signo(Number(m.kg))}</strong></li>); })}</ol>)}
      <p className="mz-gris">Cada movimiento figura a la hora en que ocurrió. Lo anulado y lo recalculado no se muestra. Hasta 40 movimientos.</p>
    </section>
  );
}
