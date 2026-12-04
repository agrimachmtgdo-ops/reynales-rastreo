import { SEMAFORO, filasBalance, pct, textoDiferencia, textoObservacion, type Balance } from '@/lib/balance';

/** Balance por punto de control (diseño Subframe «Balance del turno - v1 escritorio»). */
export default function TarjetaBalance({ b, referencia }: { b: Balance; referencia?: string }) {
  const sem = SEMAFORO[b.semaforo];
  const obs = textoObservacion(b);
  const filas = filasBalance(b);
  const kgDif = b.diferencia_kg == null ? '—' : Math.round(Number(b.diferencia_kg)).toLocaleString('es-BO');
  return (
    <div className="bl-balance">
      <div className={`bl-resumen bl-${sem.clase}`}>
        <span className="bl-icono" aria-hidden="true">{b.semaforo === 'verde' ? '✓' : b.semaforo === 'sin_datos' || b.semaforo === 'incompleto' ? '–' : '!'}</span>
        <div className="bl-resumen-texto">
          <p className="bl-titulo"><strong>Diferencia no explicada: {textoDiferencia(b)}</strong>
            {obs && <span className="bl-obs">{obs}</span>}</p>
          <p>
            {b.semaforo === 'sin_datos' ? 'El balance aparece cuando la tableta registra consumos.'
              : `${sem.texto} de ± ${Number(b.tolerancia_pct).toLocaleString('es-BO')} %.`}
            {b.diferencia_ms_kg != null && ` En materia seca: ${Math.round(Number(b.diferencia_ms_kg)).toLocaleString('es-BO')} kg · ${pct(b.diferencia_ms_pct)}.`}
            {referencia && ` ${referencia}`}
            {b.abiertos > 0 && ` ${b.abiertos === 1 ? 'Un turno sigue abierto' : `${b.abiertos} turnos siguen abiertos`}: el balance puede cambiar.`}
          </p>
        </div>
        <div className="bl-rendimiento">
          <small>Rendimiento</small>
          <strong>{pct(b.rendimiento_pct, 1)}</strong>
          <small>{b.transferido_pct != null ? `+ ${pct(b.transferido_pct, 1)} a harina` : b.entradas.aditivos_kg > 0 ? `solo sobre soya ${pct(b.rendimiento_soya_pct, 1)}` : ' '}</small>
        </div>
      </div>

      <div className="tarjeta bl-tabla-tarjeta">
        <div className="bl-tabla-cabeza"><h2>Balance por punto de control</h2><small>{b.base_seca ? 'Pesado · Estimado · Calculado en materia seca' : 'Base húmeda: kg tal como se pesan'}</small></div>
        <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas bl-tabla">
          <thead><tr><th>Punto de control</th><th>Medición</th><th className="num">Kg</th>{b.base_seca && <><th className="num">Humedad</th><th className="num">Materia seca</th></>}</tr></thead>
          <tbody>
            {filas.map((f) => (
              <tr key={f.clave} className={f.total ? 'bl-total' : f.aviso ? 'bl-aviso' : undefined}>
                <td><strong>{f.titulo}</strong>{f.detalle && <small>{f.detalle}</small>}</td>
                <td data-etiqueta="Medición" className={f.medicion === 'Estimado' ? 'oro' : f.medicion === 'Calculado' ? 'verde' : undefined}>{f.medicion}</td>
                <td data-etiqueta="Kg" className="num">{f.kg}</td>
                {b.base_seca && <><td data-etiqueta="Humedad" className="num">{f.humedad}</td><td data-etiqueta="Materia seca" className="num">{f.ms}</td></>}
              </tr>
            ))}
            <tr className={`bl-diferencia bl-${sem.clase}`}>
              <td><strong><span className="bl-punto" aria-hidden="true" /> Diferencia no explicada</strong></td>
              <td data-etiqueta="%">{pct(b.diferencia_pct)}</td>
              <td data-etiqueta="Kg" className="num"><strong>{kgDif}</strong></td>
              {b.base_seca && <><td data-etiqueta="% en materia seca" className="num">{b.diferencia_ms_pct == null ? '—' : `${pct(b.diferencia_ms_pct)} MS`}</td>
                <td data-etiqueta="Materia seca" className="num"><strong>{b.diferencia_ms_kg == null ? '—' : Math.round(Number(b.diferencia_ms_kg)).toLocaleString('es-BO')}</strong></td></>}
            </tr>
          </tbody>
        </table></div>
      </div>

      {b.avisos.length > 0 && (
        <div className="bl-avisos">
          <strong>Datos a revisar</strong>
          <ul>{b.avisos.map((a, i) => <li key={`${a.tipo}-${i}`} className={a.tipo === 'tipo_no_marcado' ? 'bl-aviso-tipo' : undefined}>{a.texto}</li>)}</ul>
        </div>
      )}
    </div>
  );
}
