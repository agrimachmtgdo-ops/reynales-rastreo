import Link from 'next/link';
import {
  conSigno, cuando, diasDelRango, extremos, formatoTc, mesesConDatos, nombreMes, proximaLectura, RANGOS, variacion,
  type Bitacora, type DiaTipoCambio, type EstadoTipoCambio, type Lectura, type Rango, type RevisionTipoCambio,
} from '@/lib/tipoCambio';
import AvisoTipoCambio from '@/componentes/AvisoTipoCambio';
import FormularioAccion from '@/componentes/FormularioAccion';
import GraficoTipoCambio from '@/componentes/GraficoTipoCambio';
import { aceptarRevision, guardarTipoCambio, leerAhora } from './acciones';

const DIAS_SEMANA = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
const DIAS_LARGOS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const MESES_LARGOS = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const diaSemana = (f: string) => new Date(`${f}T12:00:00Z`).getUTCDay();
const fechaCorta = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;
const masUnDia = (f: string, n = 1) => {
  const d = new Date(`${f}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

/** Pantalla del módulo Tipo de cambio con los datos ya leídos (la página los trae de Supabase). */
export default function VistaTipoCambio({ estado, hoy, dias, revision, bitacora, lecturas, nombres, esAdmin, sp, ahora }: {
  estado: EstadoTipoCambio | null;
  hoy: string;
  dias: DiaTipoCambio[];
  revision: RevisionTipoCambio[];
  bitacora: Bitacora[];
  lecturas: Lectura[];
  nombres: Map<string, string>;
  esAdmin: boolean;
  sp: Record<string, string | undefined>;
  ahora: Date;
}) {
  const verTodo = sp.ver === 'todo';
  // Cifras.
  const varHoy = variacion(dias, hoy);
  const valorHoy = estado?.valor_hoy ?? null;
  const ultima = estado?.ultima_lectura ?? null;
  const dHoy = diaSemana(hoy);
  const diaHoy = dias.find((d) => d.fecha === hoy) ?? null;

  // Gráfico.
  const rango: Rango = RANGOS.some(([v]) => v === sp.rango) ? (sp.rango as Rango) : 'todo';
  const delGrafico = diasDelRango(dias, hoy, rango);
  const ext = extremos(delGrafico);

  // Historial del mes (incluye mañana si ya se publicó).
  const meses = mesesConDatos(dias);
  const mes = sp.mes && meses.includes(sp.mes) ? sp.mes : meses[0] ?? hoy.slice(0, 7);
  const delMes = dias.filter((d) => d.fecha.startsWith(mes)).reverse();
  const iMes = meses.indexOf(mes);
  const mesAnterior = meses[iMes + 1] ?? null;
  const mesSiguiente = iMes > 0 ? meses[iMes - 1] : null;

  // Bitácora resumida: lecturas con algo nuevo (o fallidas) + cambios manuales y correcciones del BCB.
  type Evento = { clave: string; en: string; titulo: string; detalle: string; tono?: 'error' };
  const eventos: Evento[] = [
    ...lecturas.filter((l) => !l.ok || l.dias_nuevos > 0 || l.dias_revision > 0 || verTodo).map((l) => ({
      clave: `l${l.id}`, en: l.leido_en,
      titulo: l.ok ? `Lectura del BCB: ${l.dias_nuevos === 1 ? '1 día nuevo' : `${l.dias_nuevos} días nuevos`}${l.dias_revision ? ` · ${l.dias_revision} en revisión` : ''}` : 'Lectura del BCB fallida',
      detalle: l.ok ? `Automático · vigencia ${l.fecha_vigencia ? fechaCorta(l.fecha_vigencia) : '—'} · Bs ${formatoTc(l.valor == null ? null : Number(l.valor))}` : l.mensaje ?? 'Sin detalle',
      tono: l.ok ? undefined : 'error' as const,
    })),
    ...bitacora.filter((b) => b.usuario_id || b.accion !== 'alta' || b.fuente === 'manual').map((b) => ({
      clave: `b${b.id}`, en: b.registrado_en,
      titulo: `${fechaCorta(b.fecha)}: ${b.accion === 'baja' ? `se quitó ${formatoTc(b.valor_anterior == null ? null : Number(b.valor_anterior))}` : b.valor_anterior != null ? `${formatoTc(Number(b.valor_anterior))} → ${formatoTc(b.valor_nuevo == null ? null : Number(b.valor_nuevo))}` : `= ${formatoTc(b.valor_nuevo == null ? null : Number(b.valor_nuevo))}`}`,
      detalle: [b.usuario_id ? nombres.get(b.usuario_id) ?? 'Usuario' : 'Automático', b.fuente === 'manual' ? 'carga manual' : b.accion === 'cambio' ? 'corrección del BCB' : 'BCB', b.motivo].filter(Boolean).join(' · '),
    })),
  ].sort((a, b) => b.en.localeCompare(a.en)).slice(0, verTodo ? 300 : 6);

  // Formulario: «Corregir» de un día en revisión llega con ?fecha=&valor=.
  const fechaForm = sp.fecha && /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha) && sp.fecha <= masUnDia(hoy) ? sp.fecha : hoy;
  const valorForm = sp.valor ?? (diaHoy ? formatoTc(diaHoy.bs_por_usd) : valorHoy ? formatoTc(valorHoy) : '');
  const bcbDelDia = dias.find((d) => d.fecha === fechaForm);

  const enlace = (cambios: Record<string, string | null>) => {
    const u = new URLSearchParams();
    for (const [k, v] of Object.entries({ rango: sp.rango, mes: sp.mes, ver: sp.ver, ...cambios })) if (v) u.set(k, v);
    const t = u.toString();
    return t ? `/tipo-cambio?${t}` : '/tipo-cambio';
  };

  return (
    <div className="pagina-tipo-cambio">
      <div className="cabecera-pagina">
        <div>
          <h1>Tipo de cambio</h1>
          <p className="ayuda">Tipo de cambio oficial del BCB, en bolivianos por dólar. Se lee solo a las 19:00, 22:00 y 07:00.</p>
        </div>
        <div className="botones">
          <a className="boton secundario" href="/tipo-cambio/exportar">Excel</a>
          {esAdmin && (
            <FormularioAccion accion={leerAhora} boton="Leer ahora" claseBoton="boton secundario tc-leer" clase="tc-form-leer">
              <></>
            </FormularioAccion>
          )}
        </div>
      </div>

      <div className="tc-cifras" role="status">
        <div className={`tc-cifra tc-cifra-hoy${estado && !estado.tiene_hoy ? ' tc-cifra-sin-hoy' : ''}`}>
          <span className="cifra-titulo">Hoy · {DIAS_LARGOS[dHoy]} {Number(hoy.slice(8, 10))} de {MESES_LARGOS[Number(hoy.slice(5, 7)) - 1]}</span>
          <strong>Bs {formatoTc(valorHoy)}</strong>
          <span className="cifra-detalle">
            {!estado?.tiene_hoy
              ? `Sin valor de hoy: se usa el del ${estado?.fecha_valor ? fechaCorta(estado.fecha_valor) : '—'}`
              : diaHoy?.fuente === 'manual' ? 'Cargado a mano' : `Oficial BCB${diaHoy?.fecha_corte ? ` · corte del ${DIAS_LARGOS[diaSemana(diaHoy.fecha_corte)]} ${Number(diaHoy.fecha_corte.slice(8, 10))}` : ''}`}
          </span>
        </div>
        <div className="tc-cifra">
          <span className="cifra-titulo">Variación contra el día anterior</span>
          <strong>{varHoy ? `${conSigno(varHoy.dif)} · ${conSigno(varHoy.pct, 1)} %` : '—'}</strong>
          <span className="cifra-detalle">{varHoy ? `Antes Bs ${formatoTc(varHoy.anterior)}` : 'Sin día anterior'}</span>
        </div>
        <div className="tc-cifra">
          <span className="cifra-titulo">Mañana</span>
          <strong className={estado?.manana == null ? 'tc-apagado' : undefined}>{estado?.manana != null ? `Bs ${formatoTc(estado.manana)}` : 'Aún no publicado'}</strong>
          <span className="cifra-detalle">{estado?.manana != null ? 'Ya publicado por el BCB' : 'El BCB lo publica por la noche'}</span>
        </div>
        <div className={`tc-cifra${ultima && !ultima.ok ? ' tc-cifra-error' : ''}`}>
          <span className="cifra-titulo">Última lectura</span>
          <strong className="tc-lectura">
            {ultima && (ultima.ok
              ? <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="#00963F" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9" /><path d="m8 12 3 3 5-6" /></svg>
              : <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="#c0392b" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9" /><path d="M12 7v6M12 16.5h.01" /></svg>)}
            {ultima ? `${cuando(ultima.leido_en, hoy)}${ultima.ok ? '' : ' · falló'}` : 'Ninguna'}
          </strong>
          <span className="cifra-detalle">{ultima && !ultima.ok ? ultima.mensaje : `Próxima: ${proximaLectura(ahora)}`}</span>
        </div>
      </div>

      <AvisoTipoCambio estado={estado} esAdmin={esAdmin} enModulo />

      <div className="tc-cuerpo">
        <div className="tc-principal">
          <section className="tarjeta">
            <div className="tc-titulo-tarjeta">
              <h2>Evolución desde el tipo de cambio flexible</h2>
              <nav className="segmento-estado" aria-label="Período del gráfico">
                {RANGOS.map(([v, nombre]) => (
                  <Link key={v} href={enlace({ rango: v === 'todo' ? null : v })} scroll={false} className={rango === v ? 'activo' : undefined} aria-current={rango === v ? 'true' : undefined}>{nombre}</Link>
                ))}
              </nav>
            </div>
            <GraficoTipoCambio dias={delGrafico} />
            {ext && delGrafico.length > 0 && (
              <div className="tc-pie-grafico">
                <span>Máximo {formatoTc(ext.max.bs_por_usd)} ({fechaCorta(ext.max.fecha).slice(0, 5)}) · Mínimo {formatoTc(ext.min.bs_por_usd)} ({fechaCorta(ext.min.fecha).slice(0, 5)})</span>
                <span>Puntos café: días cargados a mano</span>
              </div>
            )}
          </section>

          <section className="tarjeta">
            <div className="tc-titulo-tarjeta">
              <h2>Historial por día</h2>
              <div className="tc-meses">
                {mesAnterior ? <Link href={enlace({ mes: mesAnterior })} scroll={false} aria-label="Mes anterior" className="boton secundario">‹</Link> : <span className="boton secundario" aria-disabled="true">‹</span>}
                <span className="tc-mes">{nombreMes(mes)}</span>
                {mesSiguiente ? <Link href={enlace({ mes: mesSiguiente })} scroll={false} aria-label="Mes siguiente" className="boton secundario">›</Link> : <span className="boton secundario" aria-disabled="true">›</span>}
              </div>
            </div>
            {delMes.length === 0 ? <p>No hay días cargados en este mes.</p> : (
              <div className="tabla-desplazable">
                <table className="tabla-tarjetas tc-tabla">
                  <thead><tr><th>Vigente el día</th><th className="numero">Bs por dólar</th><th>Origen</th><th>Nota</th></tr></thead>
                  <tbody>
                    {delMes.map((d) => {
                      const nota = d.fuente === 'manual'
                        ? [d.valor_bcb != null && d.valor_bcb !== d.bs_por_usd ? `El BCB publicó ${formatoTc(d.valor_bcb)}` : null,
                          d.motivo, d.actualizado_por ? nombres.get(d.actualizado_por) : null].filter(Boolean).join(' · ')
                        : [d.fecha > hoy ? 'Vigente mañana' : null, d.fecha_corte ? `Corte del ${DIAS_LARGOS[diaSemana(d.fecha_corte)]} ${Number(d.fecha_corte.slice(8, 10))}` : null, d.motivo].filter(Boolean).join(' · ');
                      return (
                        <tr key={d.fecha} className={`${d.fuente === 'manual' ? 'tc-fila-manual' : ''}${d.fecha === hoy ? ' tc-fila-hoy' : ''}`}>
                          <td data-etiqueta="Vigente el día">{DIAS_SEMANA[diaSemana(d.fecha)]} {fechaCorta(d.fecha)}</td>
                          <td data-etiqueta="Bs por dólar" className="numero">{formatoTc(d.bs_por_usd)}</td>
                          <td data-etiqueta="Origen"><span className={`tc-origen ${d.fuente}`}>{d.fuente === 'manual' ? 'Manual' : 'BCB'}</span></td>
                          <td data-etiqueta="Nota" className="tc-nota">{nota || '—'}</td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>

        <aside className="tc-lateral">
          {esAdmin && (
            <section className="tarjeta" id="cargar">
              <h2>Cargar o corregir un día</h2>
              <p className="ayuda">Solo el administrador. El valor manual manda: la lectura del BCB no lo reemplaza.</p>
              <FormularioAccion key={`${fechaForm}-${valorForm}`} accion={guardarTipoCambio} boton="Guardar">
                <div className="tc-campos">
                  <label>Día<input type="date" name="fecha" defaultValue={fechaForm} max={masUnDia(hoy)} min="2020-01-01" required /></label>
                  <label>Bs por dólar<input name="valor" inputMode="decimal" defaultValue={valorForm} required autoComplete="off" /></label>
                </div>
                <label>Motivo (obligatorio)<input name="motivo" required minLength={3} maxLength={300} placeholder="Ej. El BCB no publicó; valor del banco" /></label>
                <p className="tc-nota-form">
                  {bcbDelDia ? `Ese día hoy vale ${formatoTc(bcbDelDia.bs_por_usd)} (${bcbDelDia.fuente === 'manual' ? 'manual' : 'BCB'}). ` : ''}
                  Las cotizaciones emitidas y los fletes ya cerrados no cambian.
                </p>
              </FormularioAccion>
            </section>
          )}

          {revision.length > 0 && (
            <section className="tarjeta tc-revision">
              <div className="tc-titulo-tarjeta">
                <h2>En revisión</h2>
                <span className="tc-chip-oro">{revision.length === 1 ? '1 día' : `${revision.length} días`}</span>
              </div>
              <p className="ayuda">Saltos de más del 3 % contra el día anterior. No se usan hasta que el administrador los confirme.</p>
              {revision.map((r) => (
                <div key={r.fecha} className="tc-revision-fila">
                  <div>
                    <strong>{DIAS_SEMANA[diaSemana(r.fecha)]} {fechaCorta(r.fecha).slice(0, 5)} · {formatoTc(r.bs_por_usd)}</strong>
                    <small>{r.variacion_pct != null ? `${conSigno(Number(r.variacion_pct), 1)} %` : ''}{r.anterior != null ? ` contra ${formatoTc(r.anterior)}` : ''}</small>
                  </div>
                  {esAdmin && (
                    <div className="tc-revision-botones">
                      <Link className="boton secundario" href={`${enlace({ fecha: r.fecha, valor: formatoTc(r.bs_por_usd) })}#cargar`}>Corregir</Link>
                      <FormularioAccion accion={aceptarRevision} boton="Aceptar" clase="tc-form-aceptar">
                        <input type="hidden" name="fecha" value={r.fecha} />
                      </FormularioAccion>
                    </div>
                  )}
                </div>
              ))}
            </section>
          )}

          <section className="tarjeta tc-bitacora">
            <h2>Bitácora</h2>
            {eventos.length === 0 ? <p className="ayuda">Todavía no hay lecturas ni cambios.</p> : (
              <ul>
                {eventos.map((e) => (
                  <li key={e.clave} className={e.tono === 'error' ? 'tc-evento-error' : undefined}>
                    <strong>{cuando(e.en, hoy)} · {e.titulo}</strong>
                    <span>{e.detalle}</span>
                  </li>
                ))}
              </ul>
            )}
            <Link href={enlace({ ver: verTodo ? null : 'todo' })} scroll={false}>{verTodo ? 'Ver solo lo último' : 'Ver todas las lecturas y cambios'}</Link>
          </section>
        </aside>
      </div>
    </div>
  );
}
