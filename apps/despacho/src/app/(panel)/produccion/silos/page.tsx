import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import CamposFirma from '@/app/planta/CamposFirma';
import { kgTexto } from '@/lib/turnos';
import { alturaTexto, ESTADO_CONTEO, estadoSilo, kgConSigno, pctConSigno, repartoAjuste, textoSemanaConteo, type ConteoSemana } from '@/lib/conteoSilos';
import { anularCierreLote, aprobarAjuste, pedirRecontar, registrarCierreLote, registrarConteos } from './acciones';
import MedidaAltura from './MedidaAltura';
import ResumenCierreLote from './ResumenCierreLote';
import type { EstimadoReal } from '@/lib/estimado';

export const dynamic = 'force-dynamic';

const fechaHora = (f: string) => new Date(f).toLocaleDateString('es-BO', { day: 'numeric', month: 'numeric', timeZone: 'America/La_Paz' });
const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: 'numeric', month: 'numeric', timeZone: 'UTC' });

/**
 * Producción → Conteo de silos (diseño Subframe «Turnos T3a - conteo de silos»): conteo físico semanal de cada silo
 * frente al saldo de sus lotes. Fuera de ±0,5 % producción aprueba el ajuste con motivo; se reparte del lote más nuevo al más antiguo.
 */
export default async function PaginaConteoSilos() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: jef }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('conteo_silos', {}),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const cabecera = (c?: ConteoSemana) => (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Conteo de silos</span></p>
        <h1>Conteo de silos{c ? <> · {textoSemanaConteo(c.semana).split(' · ')[0]}</> : null}</h1>
        <p className="rp-bajada">Cada lunes, en el primer turno, se mide cada silo y se compara con el saldo de sus lotes. Dentro de ±{c ? Number(c.tolerancia_pct).toLocaleString('es-BO') : '0,5'} % queda al día; fuera, producción aprueba el ajuste con un motivo. Los silos con tabla de altura se miden en metros y la medida se puede solo anotar: la diferencia real se corrige en el cierre de lote, cuando el silo queda vacío.</p>
      </div>
      <div className="es-acciones-cabecera">
        {/* Harina: envasar de un silo de producto sin turno de producción abierto. */}
        {permisos.operaPlanta && <Link href="/planta/envasar-silo" className="boton secundario">Envasar desde silo</Link>}
        {c && <span className={`rp-pildora ${c.contados >= c.total ? 'verde' : 'oro'} cs-progreso`}>{c.contados} de {c.total} silos contados</span>}
      </div>
    </div>
  );
  if (error) {
    const falta = error.code === 'PGRST202' || error.code === '42883';
    return <section className="rp-pagina">{cabecera()}<div className="mensaje-error">{falta ? 'Falta aplicar en Supabase la migración del conteo de silos (20270501000100_conteo_silos_t3a.sql).' : error.message}</div></section>;
  }
  const c = data as ConteoSemana;
  // Turnos · E3b: silos de producto (harina integral): estimado al llenar frente a envasado real.
  const { data: sp } = await supabase.from('silos').select('id, codigo').not('linea_id', 'is', null).eq('activo', true).order('codigo');
  const silosProducto = await Promise.all(((sp ?? []) as { id: string; codigo: string }[]).map(async (x) => {
    const ult = c.silos.find((y) => y.id === x.id)?.ultimo_cierre ?? null;
    const [{ data: ahora }, cierre] = await Promise.all([
      supabase.rpc('estimado_real_silo', { p_silo: x.id }),
      ult ? supabase.rpc('estimado_real_silo', { p_silo: x.id, p_cierre: ult.id }) : Promise.resolve({ data: null }),
    ]);
    return { ...x, ahora: ahora as EstimadoReal | null, cierre: cierre.data as EstimadoReal | null, fechaCierre: ult?.hasta ?? null };
  }));
  const estReal = Object.fromEntries(silosProducto.filter((x) => x.ahora).map((x) => [x.id, x.ahora!]));
  const jefes = (jef ?? []) as { id: string; nombre: string }[];
  const sinContar = c.silos.filter((s) => ['sin_contar', 'recontar'].includes(estadoSilo(s)));
  const porAprobar = c.silos.filter((s) => s.conteo?.estado === 'por_aprobar');
  const editable = (s: (typeof c.silos)[number]) => permisos.operaPlanta && s.conteo?.estado !== 'aprobado';

  return (
    <section className="rp-pagina">
      {cabecera(c)}
      {sinContar.length > 0 && (
        <div className="cs-aviso">
          <strong>{sinContar.length === 1 ? 'Falta contar 1 silo' : `Faltan contar ${sinContar.length} silos`} esta semana</strong>
          <span>{sinContar.map((s) => `${s.codigo}${s.conteo?.estado === 'recontar' ? ' (recontar)' : ''}`).join(', ')}. {textoSemanaConteo(c.semana)}.</span>
        </div>
      )}
      <div className="cs-reja">
        <div className="tarjeta cs-tarjeta">
          <div className="bl-tabla-cabeza"><h2>Silos</h2><small>Escriba los kg medidos de cada silo y firme con el PIN del jefe de turno. Puede guardar unos ahora y otros después.</small></div>
          {c.silos.length === 0 ? <p className="vacio-catalogo">No hay silos activos. Créelos en Catálogos → Planta.</p> : (
            <FormularioAccion accion={registrarConteos} boton="Registrar conteo con PIN" clase="cs-formulario">
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas cs-tabla">
                <thead><tr><th>Silo</th><th className="num">Sistema</th><th className="num">Contado</th><th className="num">Diferencia</th><th>Estado</th></tr></thead>
                <tbody>
                  {c.silos.map((s) => {
                    const est = estadoSilo(s);
                    const co = s.conteo;
                    return (
                      <tr key={s.id} className={est === 'por_aprobar' ? 'cs-fila-ajuste' : undefined}>
                        <td><strong>{s.codigo}</strong><small>{[s.nombre, s.producto].filter(Boolean).join(' · ') || s.tipo}{s.lotes.length ? ` · ${s.lotes.length} ${s.lotes.length === 1 ? 'lote' : 'lotes'}` : ' · sin lotes'}</small></td>
                        <td data-etiqueta="Sistema" className="num">{kgTexto(Number(co?.kg_sistema ?? s.saldo_kg))}{co && Number(co.kg_sistema) !== Number(s.saldo_kg) ? <small>Hoy {kgTexto(Number(s.saldo_kg))}</small> : null}</td>
                        <td data-etiqueta="Contado" className="num">
                          {editable(s) ? (
                            <>
                              <input type="hidden" name="silo" value={s.id} />
                              {s.tabla?.length ? <MedidaAltura siloId={s.id} codigo={s.codigo} tabla={s.tabla} sistemaKg={Number(s.saldo_kg)}
                                alturaAntes={co && co.estado !== 'recontar' ? co.altura_m : null} anotarAntes={co?.altura_m != null ? !!co.solo_anotar : true} /> : null}
                              <label><span className="solo-lector">Kg contados de {s.codigo}</span>
                                <input name={`kg_${s.id}`} inputMode="decimal" autoComplete="off" className="cs-kg"
                                  placeholder={co && co.estado !== 'recontar' ? Math.round(Number(co.kg_contado)).toLocaleString('es-BO') : s.tabla?.length ? 'o kg' : 'kg'} />
                              </label>
                              {co && co.estado !== 'recontar' && <small>Contado {kgTexto(Number(co.kg_contado))}{co.altura_m != null ? ` · ${alturaTexto(co.altura_m)}` : ''}</small>}
                            </>
                          ) : co ? <>{kgTexto(Number(co.kg_contado))}{co.altura_m != null ? <small>{alturaTexto(co.altura_m)}</small> : null}</> : '—'}
                        </td>
                        <td data-etiqueta="Diferencia" className={`num ${est === 'por_aprobar' ? 'rojo' : ''}`}>
                          {co && co.estado !== 'recontar' ? <>{pctConSigno(co.diferencia_pct)}<small>{kgConSigno(co.diferencia_kg)}</small></> : '—'}
                        </td>
                        <td data-etiqueta="Estado"><span className={`rp-pildora ${ESTADO_CONTEO[est].clase}`}>{ESTADO_CONTEO[est].texto}</span>
                          {co?.recontar_nota && co.estado === 'recontar' ? <small>{co.recontar_nota}</small> : null}
                          {co?.estado === 'aprobado' && co.motivo ? <small>{co.motivo}{co.aprobado_por ? ` · ${co.aprobado_por}` : ''}</small> : null}
                          {co && co.estado !== 'aprobado' && co.jefe ? <small>Firmó {co.jefe}</small> : null}
                          {co?.solo_anotar && co.estado === 'ok' && Math.abs(Number(co.diferencia_pct ?? 0)) > Number(c.tolerancia_pct) ? <small>Solo anotado (aproximado): se corrige en el cierre de lote</small> : null}
                          {s.ultimo_cierre ? <small>Último cierre de lote {fechaHora(s.ultimo_cierre.hasta)} · {kgConSigno(s.ultimo_cierre.diferencia_kg)}</small> : null}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table></div>
              {permisos.operaPlanta && c.silos.some(editable) ? (
                <div className="cs-firma">
                  <CamposFirma jefes={jefes} />
                  <label>Nota <small>(opcional)</small><input name="nota" maxLength={300} placeholder="Ej. medido con sonda" /></label>
                </div>
              ) : <p className="ayuda">Solo la planta, producción o el administrador registran el conteo.</p>}
            </FormularioAccion>
          )}
        </div>

        <aside className="cs-lateral">
          {porAprobar.map((s) => {
            const co = s.conteo!;
            const reparto = repartoAjuste(s.lotes, Number(co.diferencia_kg));
            return (
              <div key={s.id} className="tarjeta cs-ajuste">
                <h2>Ajuste por aprobar · {s.codigo}</h2>
                <p className="cs-ajuste-cifra"><strong className="rojo">{kgConSigno(co.diferencia_kg)}</strong> <span>({pctConSigno(co.diferencia_pct)})</span></p>
                <p className="ayuda">Contó {co.jefe ?? co.contado_por ?? '—'}{co.nota ? ` · ${co.nota}` : ''}. Se reparte del lote más nuevo al más antiguo:</p>
                {reparto.length ? (
                  <ul className="cs-reparto">
                    {reparto.map((r) => <li key={r.id}><span>{r.codigo}</span><strong>{kgConSigno(r.kg)}</strong></li>)}
                  </ul>
                ) : <p className="ayuda oro">El silo no tiene lotes con saldo: {Number(co.diferencia_kg) > 0 ? 'registre la entrada como recepción o pida recontar.' : 'pida recontar.'}</p>}
                {permisos.apruebaTurnos ? (
                  <>
                    <FormularioAccion accion={aprobarAjuste.bind(null, co.id)} boton="Aprobar ajuste" confirmar={`¿Aprobar el ajuste de ${kgConSigno(co.diferencia_kg)} en ${s.codigo}? Cambia el saldo de los lotes.`}>
                      <label>Motivo<input name="motivo" required minLength={3} maxLength={300} placeholder="Ej. humedad perdida en el secado" /></label>
                    </FormularioAccion>
                    <FormularioAccion accion={pedirRecontar.bind(null, co.id)} boton="Pedir recontar" claseBoton="boton secundario">
                      <label>Nota para la planta <small>(opcional)</small><input name="nota_recontar" maxLength={300} /></label>
                    </FormularioAccion>
                  </>
                ) : <p className="ayuda">Producción o el administrador aprueban el ajuste.</p>}
              </div>
            );
          })}
          {silosProducto.some((x) => x.ahora) && (
            <div className="tarjeta st-harina">
              <h2>Harina: estimado frente a real</h2>
              <p className="ayuda">Cada silo de producto recibe lo estimado por horas de extrusora y baja con lo envasado. Al vaciarlo, el cierre de lote da la producción real del llenado y el factor de capacidad que resultaría (se aprueba en el <Link href="/produccion/balance/corte">corte quincenal</Link>).</p>
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                <thead><tr><th>Silo</th><th className="num">Estimado</th><th className="num">Envasado</th><th className="num">Último cierre: estimado → real</th><th className="num">Factor resultante</th></tr></thead>
                <tbody>
                  {silosProducto.filter((x) => x.ahora).map((x) => (
                    <tr key={x.id}>
                      <td><strong>{x.codigo}</strong><small>{x.ahora!.llenados ? `${x.ahora!.llenados} turno${x.ahora!.llenados === 1 ? '' : 's'} desde el último cierre` : 'sin llenados desde el último cierre'}</small></td>
                      <td data-etiqueta="Estimado" className="num">{kgTexto(Number(x.ahora!.estimado_kg))}</td>
                      <td data-etiqueta="Envasado" className="num">{kgTexto(Number(x.ahora!.real_kg))}</td>
                      <td data-etiqueta="Último cierre" className="num">{x.cierre ? <>{kgTexto(Number(x.cierre.estimado_kg))} → {kgTexto(Number(x.cierre.real_kg))}{' '}
                        <span className={Number(x.cierre.diferencia_kg) < 0 ? 'rojo' : undefined}>({kgConSigno(Number(x.cierre.diferencia_kg))}{x.cierre.diferencia_pct != null ? ` · ${pctConSigno(Number(x.cierre.diferencia_pct))}` : ''})</span>
                        <small>{fechaHora(x.fechaCierre!)}</small></> : '—'}</td>
                      <td data-etiqueta="Factor" className="num">{x.cierre?.factor_propuesto != null ? Number(x.cierre.factor_propuesto).toLocaleString('es-BO', { minimumFractionDigits: 2 }) : '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table></div>
            </div>
          )}
          {permisos.apruebaTurnos && c.silos.some((s) => s.desde_cierre) && (
            <div className="tarjeta st-cierre">
              <h2>Cierre de lote</h2>
              <p className="ayuda">Cuando un silo queda vacío, la diferencia con el sistema es exacta: es la merma no registrada desde el último cierre. Al confirmar, los lotes del silo quedan en 0 con un ajuste y el motivo; sale en el balance oficial de la semana.</p>
              <FormularioAccion accion={registrarCierreLote} boton="Confirmar cierre de lote" confirmar="¿Confirmar que el silo quedó vacío? Sus lotes quedarán en 0.">
                <label>Silo vacío
                  <select name="silo" id="cierre-silo" required defaultValue={c.silos.find((s) => Number(s.saldo_kg) > 0)?.id ?? c.silos[0]?.id}>
                    {c.silos.filter((s) => s.desde_cierre).map((s) => <option key={s.id} value={s.id}>{s.codigo}{s.nombre ? ` · ${s.nombre}` : ''} · {kgTexto(Number(s.saldo_kg))} en sistema</option>)}
                  </select>
                </label>
                <ResumenCierreLote silos={c.silos.filter((s) => s.desde_cierre).map((s) => ({ id: s.id, codigo: s.codigo, resumen: s.desde_cierre!, estimado: estReal[s.id] ?? null }))} />
                <label>Motivo o nota<input name="motivo" required minLength={3} maxLength={300} placeholder="Ej. silo vaciado para limpieza" /></label>
              </FormularioAccion>
              {permisos.esAdmin && c.silos.filter((s) => s.ultimo_cierre).map((s) => (
                <details key={s.id} className="st-anular">
                  <summary>Anular el cierre de {s.codigo} del {fechaHora(s.ultimo_cierre!.hasta)} ({kgConSigno(s.ultimo_cierre!.diferencia_kg)})</summary>
                  <FormularioAccion accion={anularCierreLote.bind(null, s.ultimo_cierre!.id)} boton="Anular cierre de lote" claseBoton="boton secundario"
                    confirmar={`¿Anular el cierre de lote de ${s.codigo}? Los lotes recuperan su saldo.`}>
                    <label>Motivo<input name="motivo_anular" required minLength={3} maxLength={300} placeholder="Ej. el silo no estaba vacío" /></label>
                  </FormularioAccion>
                </details>
              ))}
            </div>
          )}
          <div className="tarjeta cs-balance">
            <h2>En el balance de la semana</h2>
            <div className="cs-balance-fila"><span>Ajuste de inventario</span><strong className={Number(c.ajuste_kg) < 0 ? 'rojo' : undefined}>{kgConSigno(c.ajuste_kg)}</strong></div>
            {Number(c.cierres ?? 0) > 0 && <div className="cs-balance-fila"><span>de ellos, por cierre de lote ({c.cierres})</span><strong className={Number(c.cierre_kg) < 0 ? 'rojo' : undefined}>{kgConSigno(c.cierre_kg)}</strong></div>}
            <div className="cs-balance-fila"><span>Silos contados</span><strong>{c.contados} de {c.total}</strong></div>
            <div className="cs-balance-fila"><span>Ajustes por aprobar</span><strong className={c.por_aprobar ? 'oro' : undefined}>{c.por_aprobar}</strong></div>
            <p className="ayuda">Semana del {fechaCorta(c.semana)} al {fechaCorta(c.hasta)}. El ajuste sale como línea propia en el balance oficial de la semana.</p>
            {permisos.veBalance && <Link className="boton secundario boton-chico" href="/produccion/balance?vista=semana">Ver balance de la semana</Link>}
          </div>
        </aside>
      </div>
    </section>
  );
}
