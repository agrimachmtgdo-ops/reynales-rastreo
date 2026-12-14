import { SEMAFORO, cifrasRendimiento, filasBalance, humedadFaltante, pct, textoDiferencia, textoObservacion, type Balance } from '@/lib/balance';

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/**
 * Balance por punto de control (diseño Subframe «Balance del turno - v1 escritorio»).
 * T0 («Turnos T0 - ficha del turno»): sin consumos, una sola frase y sin tabla; turno en curso, sin
 * colores de semáforo («se juzga al cerrar»); base seca sin humedad, «Incompleto» en gris, nunca rojo.
 */
export default function TarjetaBalance({ b, referencia, enCurso = false, eventos, sinTolerancia, salidaSilo, soloTabla = false }: {
  b: Balance; referencia?: string;
  /** Encargo B (obs. 38): en harina la salida del turno es el silo de producto; se agrega su fila a la tabla. */
  salidaSilo?: { kg: number; silo: string | null } | null;
  /** Encargo B (obs. 41): en «Revisar turno» el resumen va en la tarjeta «Balance del turno»; aquí solo la tabla y los avisos. */
  soloTabla?: boolean;
  /** Turnos v4: en la ficha del turno no se muestra la tolerancia del producto (vale la de Configuración); este texto la reemplaza. */
  sinTolerancia?: string;
  /** El turno sigue abierto: se muestra lo que va, sin juzgar. */
  enCurso?: boolean;
  /** Eventos registrados (para el estado sin consumo). */
  eventos?: number;
}) {
  const entradas = Number(b.entradas.total_kg);
  const salidas = Number(b.envasado_kg) + Number(b.transferido_kg);

  // Estado 1 · Todavía no se registró consumo (ni salidas): una frase, sin tabla ni avisos.
  if (entradas === 0 && salidas === 0) {
    return (
      <div className="bl-balance">
        <div className="bl-resumen bl-gris">
          <span className="bl-icono" aria-hidden="true">–</span>
          <div className="bl-resumen-texto">
            <p className="bl-titulo"><strong>Todavía no se registró consumo</strong></p>
            <p>El balance aparece cuando la línea registra el primer consumo{eventos != null ? `. ${eventos} evento${eventos === 1 ? '' : 's'} en este turno` : ''}.</p>
          </div>
        </div>
      </div>
    );
  }

  const falta = b.semaforo === 'incompleto' ? humedadFaltante(b) : null;
  const sem = enCurso ? { texto: 'En curso', clase: 'gris' } : SEMAFORO[b.semaforo];
  const obs = textoObservacion(b);
  const filas = filasBalance(b);
  if (salidaSilo && salidaSilo.kg > 0) {
    filas.push({ clave: 's-silo', titulo: `Salida · harina al silo${salidaSilo.silo ? ` ${salidaSilo.silo}` : ''}`, medicion: 'Estimado',
      detalle: 'Por horas de extrusora', kg: `− ${n0(salidaSilo.kg)}`, humedad: b.base_seca ? '—' : '', ms: b.base_seca ? '—' : '' });
  }
  // Columnas de humedad y materia seca solo si alguna fila tiene el dato (obs. 38).
  const conDato = (v: string) => v !== '' && v !== '—';
  const columnasMs = b.base_seca && filas.some((f) => conDato(f.humedad) || conDato(f.ms));
  const kgDif = b.diferencia_kg == null ? '—' : n0(Number(b.diferencia_kg));
  const juzga = !enCurso && b.semaforo !== 'incompleto' && b.semaforo !== 'sin_datos' && b.semaforo !== 'error_datos' && b.semaforo !== 'estimado';
  // T1a: el balance de un turno es informativo (el aceite y la harina en proceso pasan de un turno a otro).
  const informativo = (b.periodo ?? 'turno') === 'turno';
  const aviso = b.avisos.find((a) => a.tipo === 'error_datos' || a.tipo === 'sin_consumo');

  return (
    <div className="bl-balance">
      {!soloTabla && <div className={`bl-resumen bl-${sem.clase}`}>
        <span className="bl-icono" aria-hidden="true">{enCurso ? '…' : b.semaforo === 'verde' ? '✓' : b.semaforo === 'incompleto' ? '?' : b.semaforo === 'sin_datos' || b.semaforo === 'estimado' ? '–' : '!'}</span>
        <div className="bl-resumen-texto">
          {enCurso ? (<>
            <p className="bl-titulo"><strong>En curso: el balance se juzga al cerrar</strong>{obs && <span className="bl-obs">{obs}</span>}</p>
            <p>Hasta ahora: entró {n0(entradas)} kg · salió {n0(salidas)} kg
              {b.diferencia_kg != null ? ` · en proceso o sin registrar ${n0(Number(b.diferencia_kg))} kg` : ''}. Es normal mientras la línea trabaja.</p>
          </>) : b.semaforo === 'error_datos' ? (<>
            <p className="bl-titulo"><strong>Error de datos: {textoDiferencia(b)}</strong>{obs && <span className="bl-obs">{obs}</span>}</p>
            <p>{aviso?.texto ?? 'Salió más de lo que entró.'} Corríjalo antes de aprobar: anule el registro duplicado o registre el consumo que falta.</p>
          </>) : b.semaforo === 'estimado' ? (<>
            {/* Turnos · E2 (A4): harina estimada por receta: no se juzga por turno ni por día. */}
            <p className="bl-titulo"><strong>Estimado: entró {n0(entradas)} kg por receta · llenó el silo {n0(Number(b.llenado_kg ?? 0))} kg</strong>{obs && <span className="bl-obs">{obs}</span>}</p>
            <p>Consumo y llenado salen de las horas de extrusora y de la receta, así que no se juzga la diferencia del turno. La diferencia real se revisa en el corte quincenal, con los silos medidos.</p>
          </>) : b.semaforo === 'incompleto' ? (<>
            <p className="bl-titulo"><strong>Incompleto: falta la humedad de {falta ?? 'entrada o de salida'}</strong>{obs && <span className="bl-obs">{obs}</span>}</p>
            <p>Sin la humedad {falta === 'salida' ? 'del producto que sale' : 'de la soya que entra'} no se puede descontar el agua que se evapora en la extrusora, así que no se juzga la diferencia.
              {falta === 'salida' ? ' Registre la humedad en el turno, en la etapa de salida: cada envasado toma la medida más cercana de ese turno.' : ' Registre la humedad en la alimentación de la extrusora, o la de recepción de cada lote.'}</p>
          </>) : (<>
            <p className="bl-titulo"><strong>Diferencia no explicada: {textoDiferencia(b)}</strong>{obs && <span className="bl-obs">{obs}</span>}</p>
            <p>
              {b.semaforo === 'sin_datos' ? 'El balance aparece cuando la línea registra consumos.'
                : sinTolerancia ? `${informativo ? 'Informativo: ' : ''}${sinTolerancia}` : `${sem.texto} de ± ${Number(b.tolerancia_pct).toLocaleString('es-BO')} %${informativo ? ' (informativo: el balance que cuenta es el del día)' : ''}.`}
              {b.diferencia_ms_kg != null && ` En materia seca: ${n0(Number(b.diferencia_ms_kg))} kg · ${pct(b.diferencia_ms_pct)}.`}
              {referencia && ` ${referencia}`}
              {b.abiertos > 0 && ` ${b.abiertos === 1 ? 'Un turno sigue abierto' : `${b.abiertos} turnos siguen abiertos`}: el balance puede cambiar.`}
            </p>
          </>)}
        </div>
        <div className="bl-rendimiento">
          <small>Rendimiento</small>
          <strong>{juzga ? pct(b.rendimiento_pct, 1) : '—'}</strong>
          <small>{enCurso ? 'al cerrar' : !juzga ? ' ' : b.transferido_pct != null ? `+ ${pct(b.transferido_pct, 1)} a harina` : b.entradas.aditivos_kg > 0 ? `solo sobre soya ${pct(b.rendimiento_soya_pct, 1)}` : ' '}</small>
        </div>
      </div>}

      {!enCurso && !salidaSilo && !soloTabla && cifrasRendimiento(b) && (
        <div className="bl-rendimientos">
          {cifrasRendimiento(b)!.map((c) => (
            <div key={c.clave} className="tarjeta"><small>{c.titulo}</small><strong>{juzga || c.clave !== 'ms' ? c.valor : '—'}</strong><span>{c.detalle}</span></div>
          ))}
        </div>
      )}

      <div className="tarjeta bl-tabla-tarjeta">
        <div className="bl-tabla-cabeza"><h2>Balance por punto de control{informativo && !enCurso && <span className="bl-obs">Informativo</span>}</h2><small>{b.base_seca ? 'Pesado · Estimado · Calculado en materia seca' : 'Base húmeda: kg tal como se pesan'}</small></div>
        <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas bl-tabla">
          <thead><tr><th>Punto de control</th><th>Medición</th><th className="num">Kg</th>{columnasMs && <><th className="num">Humedad</th><th className="num">Materia seca</th></>}</tr></thead>
          <tbody>
            {filas.map((f) => (
              <tr key={f.clave} className={f.total ? 'bl-total' : f.aviso ? 'bl-aviso' : f.informativa ? 'bl-informativa' : undefined}>
                <td><strong>{f.titulo}</strong>{f.detalle && <small>{f.detalle}</small>}</td>
                <td data-etiqueta="Medición" className={f.medicion === 'Estimado' || f.medicion === 'Nominal' ? 'oro' : f.medicion === 'Calculado' ? 'verde' : undefined}>{f.medicion}</td>
                <td data-etiqueta="Kg" className="num">{f.kg}</td>
                {columnasMs && <><td data-etiqueta="Humedad" className="num">{f.humedad}</td><td data-etiqueta="Materia seca" className="num">{f.ms}</td></>}
              </tr>
            ))}
            <tr className={`bl-diferencia bl-${sem.clase}`}>
              <td><strong><span className="bl-punto" aria-hidden="true" /> {enCurso ? 'En proceso o sin registrar' : 'Diferencia no explicada'}</strong></td>
              <td />
              <td data-etiqueta="Kg" className="num"><strong>{kgDif}</strong>
                {b.diferencia_pct != null && <small>{pct(b.diferencia_pct)} de lo que entró</small>}</td>
              {columnasMs && <><td />
                <td data-etiqueta="Materia seca" className="num"><strong>{b.diferencia_ms_kg == null ? '—' : n0(Number(b.diferencia_ms_kg))}</strong>
                  {b.diferencia_ms_pct != null && <small>{pct(b.diferencia_ms_pct)} MS</small>}</td></>}
            </tr>
          </tbody>
        </table></div>
      </div>

      {b.avisos.length > 0 && !enCurso && (
        <div className="bl-avisos">
          <strong>Datos a revisar</strong>
          <ul>{b.avisos.map((a, i) => <li key={`${a.tipo}-${i}`} className={a.tipo === 'tipo_no_marcado' ? 'bl-aviso-tipo' : a.tipo === 'error_datos' || a.tipo === 'sin_consumo' ? 'bl-aviso-error' : undefined}>{a.texto}</li>)}</ul>
        </div>
      )}
    </div>
  );
}
