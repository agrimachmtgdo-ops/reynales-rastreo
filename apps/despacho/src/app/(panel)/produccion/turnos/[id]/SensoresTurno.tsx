import { AMBIENTES } from '@/lib/costoLote';
import { fechaHoraBo } from '@/lib/fechas';

export type Cobertura = {
  abierto: boolean; horas_turno: number; kg: number; t_h_linea: number | null;
  motores: {
    equipo: string; dispositivo: string; ambiente: string; ultimo_dato: string | null; sin_senal: boolean; horas_medidas: number; cobertura: number | null; horas_marcha: number; horas_paradas: number | null;
    horas_declaradas: number | null; origen_declaradas: string | null; correccion: string | null;
  }[];
};
const h = (n: number | null) => (n === null ? '—' : `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} h`);

/** F8 · Qué midieron los sensores durante el turno. El tiempo sin señal no es parada: es tiempo que nadie midió. */
export default function SensoresTurno({ c }: { c: Cobertura }) {
  if (c.motores.length === 0) return null;
  return (
    <div className="rv-tarjeta">
      <div className="rv-tarjeta-cabeza"><h3>Sensores del turno</h3><span className="rv-nota">Turno de {h(c.horas_turno)}{c.t_h_linea !== null && Number(c.kg) > 0 ? ` · línea: ${Number(c.t_h_linea).toLocaleString('es-BO')} t/h` : ''}</span></div>
      <div className="tabla-ancha"><table className="cc-tabla">
        <thead><tr><th>Motor</th><th>Medido</th><th>Marcha</th><th>Parada</th><th>Declarado</th></tr></thead>
        <tbody>{c.motores.map((m) => (
          <tr key={m.dispositivo}>
            <td>{m.equipo}<br /><small>{m.ambiente === 'productivo' ? m.dispositivo : `${m.dispositivo} · ${(AMBIENTES[m.ambiente] ?? m.ambiente).toLowerCase()}`}</small></td>
            <td>{h(m.horas_medidas)} <small>({Number(m.cobertura ?? 0).toLocaleString('es-BO')} %)</small><br /><small>{m.sin_senal ? 'Sin señal' : m.ultimo_dato ? 'Último dato' : 'Sin datos'}{m.ultimo_dato ? ` ${m.sin_senal ? 'desde ' : ''}${fechaHoraBo(m.ultimo_dato)}` : ''}</small></td>
            <td>{h(m.horas_marcha)}</td><td>{m.horas_paradas === null ? 'No se adjudica' : h(m.horas_paradas)}</td><td>{h(m.horas_declaradas)}{m.origen_declaradas === 'manual' ? <><br /><small>a mano{m.correccion ? `: ${m.correccion}` : ''}</small></> : null}</td>
          </tr>
        ))}</tbody>
      </table></div>
      <p className="rv-nota">El tiempo sin señal no cuenta como parada. Un motor de prueba o por verificar no describe a la extrusora productiva.</p>
    </div>
  );
}
