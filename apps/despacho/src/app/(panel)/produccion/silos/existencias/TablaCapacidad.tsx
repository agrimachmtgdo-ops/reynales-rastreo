import Link from 'next/link';
import { ENSAYOS_MINIMOS } from '@/lib/capacidadSilos';
import { fechaHoraBo } from '@/lib/fechas';
import { estadoSilo, ultimaMedicion, type ResumenSilos, type SiloExistencia } from '@/lib/existenciasSilos';
import { kilos } from './TarjetaSilo';

const pct = (n: number) => `${Math.round(n)} %`;

/** Capacidad de cada silo, dato por dato. La nominal y la comprobada nunca se mezclan, y el total neto ya descuenta el exceso. */
export default function TablaCapacidad({ silos, ahora, resumen: r }: { silos: SiloExistencia[]; ahora: string; resumen: ResumenSilos }) {
  const nominal = silos.reduce((t, s) => t + Number(s.capacidad_nominal_kg ?? 0), 0);
  return (
    <section className="mz-tarjeta" aria-labelledby="ex-cap">
      <div className="mz-cabeza"><h2 id="ex-cap">Capacidad y espacio</h2><Link href="/produccion/silos/capacidad">Medir capacidad</Link></div>
      {r.sin_medir_capacidad.length > 0 && <p className="ex-alerta"><strong>Capacidad provisional en {r.sin_medir_capacidad.length === silos.length ? 'todos los silos' : r.sin_medir_capacidad.join(', ')}.</strong> No hay medición física suficiente: el espacio es teórico y no debe comprometerse como seguro.</p>}
      <div className="mz-tabla ex-capacidad"><table>
        <thead><tr><th>Silo</th><th className="num">Saldo ERP</th><th className="num">Capacidad nominal</th><th className="num">Comprobada en planta</th><th className="num">Ocupación</th><th className="num">Espacio libre</th><th className="num">Exceso</th><th>Última medición</th><th>Confiabilidad</th></tr></thead>
        <tbody>{silos.map((s) => {
          const e = estadoSilo(s, silos, ahora), en = ultimaMedicion(s);
          return (<tr key={s.id}><th scope="row">{s.codigo}</th>
            <td className="num" data-t="Saldo ERP">{e.existencia === 'sin_informacion' ? 'Sin dato' : <strong>{kilos(Number(s.saldo_kg))}</strong>}</td>
            <td className="num" data-t="Capacidad nominal">{s.capacidad_nominal_kg ? kilos(Number(s.capacidad_nominal_kg)) : 'Sin cargar'}</td>
            <td className="num" data-t="Comprobada en planta">{s.capacidad_tipo === 'comprobada' ? kilos(Number(s.capacidad_kg)) : <>Sin comprobar<small>{s.ensayos ?? 0} de {ENSAYOS_MINIMOS} ensayos</small></>}</td>
            <td className="num" data-t="Ocupación">{e.ocupacion_pct == null ? 'Sin dato' : pct(e.ocupacion_pct)}</td>
            <td className="num" data-t="Espacio libre">{e.libre_kg == null ? 'Sin dato' : kilos(e.libre_kg)}</td>
            <td className="num" data-t="Exceso">{e.exceso_kg > 0 ? <strong className="ex-alerta">{kilos(e.exceso_kg)}</strong> : '0 kg'}</td>
            <td data-t="Última medición">{en ? fechaHoraBo(en) : 'Sin medición física'}{!en && s.control && <small>Declarado vacío el {fechaHoraBo(s.control.en)}</small>}</td>
            <td data-t="Confiabilidad"><strong>{e.confianza.nivel}</strong><small>{e.confianza.motivo}</small></td></tr>);
        })}</tbody>
        <tfoot><tr><th scope="row">Total</th><td className="num" data-t="Saldo ERP"><strong>{kilos(r.registrada_kg)}</strong></td><td className="num" data-t="Capacidad nominal">{kilos(nominal)}</td>
          <td className="num" data-t="Comprobada en planta">{r.sin_medir_capacidad.length ? 'Incompleta' : kilos(r.capacidad_kg)}</td><td className="num" data-t="Ocupación">{r.capacidad_kg > 0 ? pct((r.registrada_kg / r.capacidad_kg) * 100) : 'Sin dato'}</td>
          <td className="num" data-t="Espacio libre">{kilos(r.libre_estimada_kg)}</td><td className="num" data-t="Exceso">{kilos(r.por_ubicar_kg)}</td><td colSpan={2} data-t="Libre neta para programar"><strong>{r.libre_neta_kg < 0 ? 'Ninguna' : kilos(r.libre_neta_kg)}</strong><small>Libre neta para programar</small></td></tr></tfoot>
      </table></div>
      <p className="mz-gris">El espacio se calcula con la capacidad comprobada y, si falta, con la nominal. El exceso está pendiente de ubicación: ocupa lugar en algún silo, por eso se resta para obtener la libre neta.</p>
    </section>
  );
}
