import { fechaHoraBo } from '@/lib/fechas';
import { CATEGORIA_HORAS, estadoComprobacion, horasEntre, type OrigenTurno } from '@/lib/origenProduccion';
import { kgTexto } from '@/lib/turnos';

const sello = (clase: string) => `rv-sello${clase ? ` ${clase}` : ''}`;
const num = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 2 });

/** De dónde sale la producción del turno: qué es calculado, qué tiene control físico y qué cierres rechazó la base. */
export default function TarjetaOrigen({ o }: { o: OrigenTurno }) {
  const estado = estadoComprobacion(o.silos);
  const rechazados = o.rechazados ?? [];
  const estimadas = (o.horas ?? []).filter((h) => h.categoria === 'estimada' && Number(h.horas) > 0);
  return (
    <div className="rv-tarjeta">
      <div className="rv-tarjeta-cabeza"><h3>Producción calculada y comprobada</h3><span className={sello(estado.clase)}>{estado.texto}</span></div>
      <p className="ayuda"><strong>{kgTexto(Number(o.calculada_kg ?? 0))}</strong> calculados con horas × capacidad × factor. Es una estimación: se comprueba con un conteo del silo antes y después, y con los sacos pesados.</p>
      {(o.silos ?? []).length > 0 && (
        <div className="rv-tabla-envoltura"><table className="rv-tabla">
          <thead><tr><th>Silo</th><th className="num">Calculado</th><th>Control físico posterior</th></tr></thead>
          <tbody>{o.silos!.map((s) => (
            <tr key={s.silo}><td><strong>{s.silo}</strong></td><td data-etiqueta="Calculado" className="num">{kgTexto(Number(s.kg))}</td>
              <td data-etiqueta="Control físico">{(() => { const c = s.control ?? s.posterior; return c ? `${c.tipo === 'cierre' ? 'Cierre en cero' : 'Conteo'} del ${fechaHoraBo(c.fecha)}` : 'Ninguno todavía'; })()}{!s.control && s.falta ? <small>{s.falta}</small> : null}</td></tr>
          ))}</tbody>
        </table></div>
      )}
      {estimadas.length > 0 && (
        <p className="ayuda oro">Horas estimadas de {estimadas.map((h) => `${h.nombre}${h.motivo ? ` («${h.motivo}»)` : ''}`).join(' y ')}: falta su arranque y su parada.{o.exige_reloj ? ' Con ellas así, el turno no se aprueba.' : ''}</p>
      )}
      {rechazados.length > 0 && (
        <details className="rv-ayuda">
          <summary>{rechazados.length === 1 ? '1 cierre rechazado' : `${rechazados.length} cierres rechazados`}</summary>
          <div className="rv-tabla-envoltura"><table className="rv-tabla">
            <thead><tr><th>Fecha y hora</th><th>Lo que se escribió</th><th>Por qué se rechazó</th></tr></thead>
            <tbody>{rechazados.map((r, i) => (
              <tr key={i}>
                <td>{fechaHoraBo(r.fecha)}<small>{r.jefe ? `Jefe elegido: ${r.jefe}` : r.usuario}</small></td>
                <td data-etiqueta="Se escribió">{r.horas.length ? r.horas.map((h) => {
                  const entre = horasEntre(h.arranque, h.parada);
                  return <div key={h.equipo_id}>{h.nombre}: {h.horas ? `${h.horas} h` : 'sin horas'}{h.arranque && h.parada ? <small>de {h.arranque} a {h.parada}{entre != null ? `, ${num(entre)} h` : ''}</small> : <small>sin arranque ni parada</small>}</div>;
                }) : 'Sin horas de extrusoras'}</td>
                <td data-etiqueta="Motivo">{r.mensaje}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </details>
      )}
    </div>
  );
}
