import { kgTexto } from '@/lib/turnos';
import { aditivosFuera, avisoHorometro, horasCortas, minutosTexto, type EstimadoTurno } from '@/lib/estimado';
import FormularioAccion from '@/componentes/FormularioAccion';
import { asentarEstimado, fijarHorasEfectivas } from '@/app/planta/acciones';

const pct = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
const horaLaPaz = (iso: string) => new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });
const factorTexto = (n: number) => Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

const CLASE_TEXTO: Record<string, string> = { subproducto: 'HIS-EXT', materia_prima: 'Soya', aditivo: 'Aditivos' };

/**
 * Turnos · E3a/E3b (diseño D3): producción estimada por horas de cada extrusora y materia prima por receta.
 * Al cerrar el turno, el estimado entra al silo que se está llenando y la materia prima baja del stock (E3b).
 */
export default function TarjetaEstimado({ e, turnoId, opera = false }: { e: EstimadoTurno; turnoId?: string; opera?: boolean }) {
  const a = e.asiento ?? null;
  const abierto = e.estado_turno === 'abierto';
  const ext = e.extrusoras ?? [];
  const fuera = aditivosFuera(e);
  // Auditoría de turnos · Fase A: una extrusora sin horas anotadas (fuente «horario») no asienta producción.
  const sinHoras = ext.some((x) => x.fuente === 'horario');
  return (
    <div className="tarjeta he-tarjeta">
      <div className="bl-tabla-cabeza"><h2>Producción estimada por extrusoras</h2>
        <small>Producción continua: se estima con las horas de marcha de cada extrusora y se confirma al vaciar cada silo de producto. Al cerrar el turno, el estimado entra al silo y la materia prima baja del stock.</small></div>
      {ext.length === 0 ? (
        <p className="ayuda oro">La línea no tiene extrusoras con capacidad cargadas. Cárguelas en Catálogos → Planta → Equipos (capacidad en kg/h).</p>
      ) : (
        <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas he-tabla">
          <thead><tr><th>Extrusora</th><th className="num">Turno</th><th className="num">Paradas</th><th className="num">En marcha</th>
            <th className="num">Estimado ({kgTexto(Number(ext[0]!.capacidad_kg_h))}/h × {factorTexto(Number(e.factor ?? 1))})</th></tr></thead>
          <tbody>
            {ext.map((x) => (
              <tr key={x.id}>
                <td><strong>{x.nombre}</strong>{ext.some((y) => Number(y.capacidad_kg_h) !== Number(ext[0]!.capacidad_kg_h)) ? <small>{kgTexto(Number(x.capacidad_kg_h))}/h</small> : null}</td>
                <td data-etiqueta="Turno" className="num">{horasCortas(x.turno_h)}</td>
                <td data-etiqueta="Paradas" className={`num ${Number(x.paradas_min) >= 60 ? 'rojo' : ''}`}>{Number(x.paradas_min) ? minutosTexto(x.paradas_min) : '—'}</td>
                <td data-etiqueta="En marcha" className="num"><strong>{x.fuente === 'desconocido' ? 'Sin registro histórico' : horasCortas(x.marcha_h)}</strong>
                  {x.fuente === 'desconocido' ? null : x.fuente === 'manual'
                    ? <small>anotadas · horario {horasCortas(Number(x.horario_h))}</small>
                    : x.fuente === 'horometro'
                    ? <small className={avisoHorometro(x.diferencia_min) ? 'oro' : undefined}>horómetro{avisoHorometro(x.diferencia_min) ? ` · horario ${horasCortas(Number(x.horario_h))}` : ''}</small>
                    : x.horometro ? <small>horario (sin lectura)</small> : null}</td>
                <td data-etiqueta="Estimado" className="num">{kgTexto(Number(x.kg))}</td>
              </tr>
            ))}
          </tbody>
        </table></div>
      )}
      <div className="he-total"><span>Producción estimada del turno{sinHoras ? ' (supuesta con el horario)' : ''}</span><strong>{kgTexto(Number(e.total_kg ?? 0))}</strong></div>
      {sinHoras && <p className="ayuda oro">Faltan las horas anotadas de {ext.filter((x) => x.fuente === 'horario').map((x) => x.nombre).join(', ')}: esta cifra es supuesta y no entra al stock hasta anotarlas.</p>}
      {e.marcha_desde ? <p className="ayuda">La línea corrió desde las {horaLaPaz(e.marcha_desde)} (anotado al cerrar): las horas cuentan desde ahí.</p>
        : e.abierto_tarde && e.abierto_en ? <p className="ayuda oro">El turno se abrió a las {horaLaPaz(e.abierto_en)}, pero el estimado cuenta todo el horario. Si la línea corrió menos, anote la hora de marcha al cerrar.</p> : null}
      {opera && turnoId && ext.length > 0 && e.estado_turno !== 'aprobado' && (
        <details className="he-horas" open={ext.some((x) => x.fuente === 'horario')}>
          <summary>Horas efectivas de las extrusoras</summary>
          <p className="ayuda">Anote las horas que trabajó cada extrusora en este turno. La producción se calcula con esas horas: sin las horas de cada extrusora, el turno no entra al stock.{abierto ? '' : ' En un turno cerrado se cambian solo en corrección (cargado tarde o devuelto al jefe) y cada cambio queda en el historial.'}</p>
          <FormularioAccion accion={fijarHorasEfectivas.bind(null, turnoId)} boton="Guardar horas" claseBoton="boton secundario boton-chico">
            {ext.map((x) => (
              <label key={x.id}>{x.nombre}
                <input name={`horas_${x.id}`} inputMode="decimal" autoComplete="off" maxLength={6}
                  defaultValue={x.horas_efectivas != null ? String(x.horas_efectivas).replace('.', ',') : ''}
                  placeholder="Ej. 11,5" required />
                <span className="he-reloj">
                  <input name={`arranque_${x.id}`} type="time" aria-label={`${x.nombre}: hora de arranque`} />
                  <input name={`parada_${x.id}`} type="time" aria-label={`${x.nombre}: hora de parada`} />
                </span>
                <input name={`motivo_${x.id}`} maxLength={300} aria-label={`${x.nombre}: por qué no se conocen el arranque y la parada`} placeholder="Si no conoce arranque y parada, ¿por qué?" />
              </label>
            ))}
          </FormularioAccion>
        </details>
      )}
      <p className="ayuda">{e.con_horometro ? 'Las horas salen del horómetro de cada extrusora (lectura al cerrar menos la del cierre anterior); sin lectura, del horario menos las paradas.' : ext.some((x) => x.fuente === 'manual') ? 'Las horas anotadas en el turno mandan; las extrusoras sin horas anotadas usan el horario menos las paradas.' : 'Las horas salen del horario del turno menos las paradas de cada extrusora y las de toda la línea: son supuestas hasta que se anoten las horas efectivas.'} {factorTexto(Number(e.factor ?? 1))} = factor de ajuste vigente (Catálogos → Planta → Líneas).</p>

      <h3 className="he-sub">Entradas del turno</h3>
      <div className="he-filas">
        <div><span>Mezcla de aditivos (pesada)</span><strong>{kgTexto(Number(e.aditivos_kg ?? 0))}</strong>
          <small className={fuera ? 'rojo' : undefined}>{e.aditivos_pct != null ? pct(e.aditivos_pct) : '—'}{e.aditivos_receta_pct != null ? ` · receta ${pct(e.aditivos_receta_pct)}${fuera ? ': revise el pesaje' : ' ✓'}` : ' · sin receta anotada'}</small></div>
        {Number(e.aditivos_por_receta_kg ?? 0) > 0 && (
          <div><span>Aditivos por receta (sin pesar)</span><strong>{kgTexto(Number(e.aditivos_por_receta_kg))}</strong>
            <small className="he-estimada">Bajan del {e.silo_aditivos ? `silo ${e.silo_aditivos}` : 'almacén de aditivos (elíjalo en Catálogos → Planta → Líneas)'}</small></div>
        )}
        {e.materia_prima_kg != null ? (<>
          {e.his_ext_registro ? (<>
            <div><span>HIS-EXT registrado</span><strong>{kgTexto(Number(e.his_ext_registro.registrado_kg))}</strong><small>Solo lo declarado en el turno</small></div>
            {Number(e.his_ext_registro.pendiente_kg) > 0 && <div><span>HIS-EXT por declarar</span><strong className="oro">hasta {kgTexto(Number(e.his_ext_registro.pendiente_kg))}</strong><small className="oro">No se descontó de ningún silo</small></div>}
          </>) : <div><span>HIS-EXT (primero)</span><strong>{kgTexto(Number(e.his_ext_kg ?? 0))}</strong>
            <small className="he-estimada">Estimada{Number(e.his_ext_kg) >= Number(e.his_ext_saldo_kg) && Number(e.materia_prima_kg) > 0 ? ' · agota el saldo de HIS-EXT' : ''}</small></div>}
          <div><span>Soya (el resto)</span><strong>{kgTexto(Number(e.soya_kg ?? 0))}</strong><small className="he-estimada">Estimada</small></div>
        </>) : <p className="ayuda oro">Falta el rendimiento teórico del producto de la línea (Catálogos → Planta → Líneas): sin él no se calcula la materia prima.</p>}
      </div>
      {e.materia_prima_kg != null && (
        <p className="ayuda">Materia prima = ({kgTexto(Number(e.total_kg ?? 0))} − {kgTexto(Number(e.aditivos_kg ?? 0) + Number(e.aditivos_por_receta_kg ?? 0))} de aditivos) ÷ {(Number(e.rendimiento_teorico_kg_t) / 1000).toLocaleString('es-BO', { maximumFractionDigits: 3 })} de rendimiento teórico = {kgTexto(Number(e.materia_prima_kg))}: primero HIS-EXT hasta su saldo de hoy ({kgTexto(Number(e.his_ext_saldo_kg ?? 0))}), luego soya.
          {Number(e.consumo_registrado_kg) > 0 ? ` En el turno se registraron además ${kgTexto(Number(e.consumo_registrado_kg))} de consumo a mano.` : ''}
          {Number(e.envasado_kg) > 0 ? ` Envasado del turno: ${kgTexto(Number(e.envasado_kg))}.` : ''}</p>
      )}

      <h3 className="he-sub">En el stock</h3>
      {a ? (
        <div className="he-filas">
          <div><span>{(a.silo ?? '').includes('+') ? 'Entró en cascada a' : 'Entró al silo'} {a.silo ?? ''}{a.lote ? ` · lote ${a.lote}` : ''}</span><strong>{kgTexto(Number(a.llenado_kg ?? 0))}</strong><small className="he-estimada">Estimado</small></div>
          {a.consumos.map((c, i) => (
            <div key={i}><span>Bajó de {c.silo} ({CLASE_TEXTO[c.clase] ?? c.clase})</span><strong>{kgTexto(Number(c.kg))}</strong><small className="he-estimada">Por receta</small></div>
          ))}
          {Number(a.faltante_kg) > 0 && (
            <div><span>Faltante de materia prima</span><strong className="rojo">{kgTexto(Number(a.faltante_kg))}</strong>
              <small className="rojo">No había stock en HIS-EXT ni en el silo de soya de la receta: revise el stock o el silo (Catálogos → Planta → Líneas).</small></div>
          )}
        </div>
      ) : abierto ? (
        <p className="ayuda">Al cerrar el turno, {kgTexto(Number(e.total_kg ?? 0))} (o lo que resulte con las paradas) entran a{' '}
          {e.silo_llenado ? <><strong>{e.silo_llenado.codigo}</strong> (al llenarse pasa solo al siguiente silo)</> : <strong className="rojo">ningún silo: marque los silos de producto en Catálogos → Planta → Silos</strong>} y la materia prima baja por receta.</p>
      ) : Number(e.total_kg ?? 0) > 0 ? (
        <div className="he-sin-asentar">
          <p className="ayuda oro">Este turno no se asentó en el stock{e.silo_llenado ? '' : ': la línea no tiene silos de producto'}.</p>
          {sinHoras && <p className="ayuda">Anote las horas de cada extrusora: con ellas la producción entra sola al stock.</p>}
          {opera && turnoId && e.silo_llenado && !sinHoras && (
            <FormularioAccion accion={asentarEstimado.bind(null, turnoId)} boton={`Asentar desde ${e.silo_llenado.codigo}`} claseBoton="boton secundario boton-chico">{null}</FormularioAccion>
          )}
        </div>
      ) : <p className="ayuda">Sin producción estimada: no hay nada que asentar.</p>}
    </div>
  );
}
