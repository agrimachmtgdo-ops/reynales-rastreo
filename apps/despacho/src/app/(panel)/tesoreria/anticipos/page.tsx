import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { randomUUID } from 'node:crypto';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { ESTADO_OPERACION, LIMITES_INICIALES, fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { MEDIO_PAGO_CXP, leerCuotasSaldo, type MedioPago } from '@/lib/cxp';
import {
  ESTADO_ANTICIPO, ORIGEN_ANTICIPO, leerAnticipos, leerUnificados, montoSugerido, resumenAnticipos, textoAprobacionesAnticipo,
} from '@/lib/anticipos';
import PestanasTesoreria from '../Pestanas';
import RegistrarAnticipo, { type OpcionCuenta } from './RegistrarAnticipo';
import {
  anularAnticipoCxp, anularDevolucionAnticipoCxp, aplicarAnticipoCxp, aprobarAnticipoCxp, devolverAnticipoCxp, quitarAplicacionAnticipoCxp,
  rechazarAnticipoCxp,
} from './acciones';

export const dynamic = 'force-dynamic';

interface Cuenta { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: 'banco' | 'caja' }
interface Movimiento { id: string; tipo: 'aplicacion' | 'devolucion'; fecha: string; monto: number; detalle: string; estado: 'vigente' | 'anulado'; libro_estado: string | null; motivo: string | null }

const estadoLibro = (e: string | null) => (e ? (ESTADO_OPERACION as Record<string, string>)[e] ?? e : null);

/** ERP · E6a · Anticipos entregados y recibidos (diseño «E6 anticipos entregados y recibidos»). */
export default async function PaginaAnticipos() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const [lis, uni, cuo, ter, cen, ctas, lim, pend] = await Promise.all([
    supabase.rpc('cxp_anticipos_lista'),
    supabase.rpc('fin_anticipos'),
    supabase.rpc('cxp_cuotas_saldo', { p_fecha: hoy, p_tercero: null }),
    supabase.rpc('terceros_lista'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase').eq('activa', true).order('clase').order('banco'),
    supabase.rpc('tesoreria_limites'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (lis.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Anticipos</h1><div className="mensaje-error">{mensajeLectura('esta información', lis.error)}</div></section></>;
  }
  const anticipos = leerAnticipos(lis.data);
  // Finanzas F3: los anticipos de otros módulos se leen del libro único (fin_anticipos); si aún no está, de antes.
  const unificados = leerUnificados(uni.error ? (await supabase.rpc('anticipos_unificados')).data : uni.data);
  const resumen = resumenAnticipos(unificados, anticipos);
  const cuotas = leerCuotasSaldo(cuo.data).filter((c) => c.saldo > 0 && c.destino === 'proveedor');
  const terceros = ((ter.data ?? []) as { id: string; nombre: string; activo?: boolean }[])
    .filter((t) => t.activo !== false).map((t) => ({ id: t.id, nombre: t.nombre })).sort((a, b) => a.nombre.localeCompare(b.nombre));
  const centros = (cen.data ?? []) as { id: string; codigo: string; nombre: string }[];
  const cuentas: OpcionCuenta[] = ((ctas.data ?? []) as Cuenta[]).map((c) => ({
    id: c.id, moneda: c.moneda, clase: c.clase,
    nombre: `${c.clase === 'caja' ? 'Caja · ' : ''}${c.banco} · ${c.moneda === 'USD' ? 'USD' : 'Bs'}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`,
  }));
  const limitePropietario = Number((lim.data as { propietario?: number } | null)?.propietario ?? LIMITES_INICIALES.propietario);
  const abiertos = anticipos.filter((a) => a.estado === 'por_aprobar' || a.estado === 'entregado');
  const cerrados = anticipos.filter((a) => a.estado === 'rechazado' || a.estado === 'anulado');
  const entregados = anticipos.filter((a) => a.estado === 'entregado');
  const movs = new Map<string, Movimiento[]>(await Promise.all(entregados.map(async (a) => {
    const { data } = await supabase.rpc('cxp_anticipo_movimientos', { p_anticipo: a.anticipo_id });
    return [a.anticipo_id, ((data ?? []) as Movimiento[]).map((m) => ({ ...m, monto: Number(m.monto) }))] as const;
  })));
  const otros = unificados.filter((u) => u.origen !== 'cxp');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Anticipos</p>
          <h1>Anticipos: lo que adelantamos y lo que nos adelantaron</h1>
          <p className="ayuda">Un solo saldo por tercero, venga de Por pagar, Acopio, Estiba o Cobranzas. Aplicar un anticipo no vuelve a mover la caja.</p>
        </div>
      </div>
      <PestanasTesoreria activa="anticipos" conteos={{ revisar: pend.count ?? 0, anticipos: resumen.porAprobar }} />

      <section className="cxp-tarjetas" aria-label="Resumen de anticipos">
        {(resumen.entregados.length ? resumen.entregados : [{ moneda: 'BOB' as Moneda, saldo: 0, anticipos: 0, terceros: 0 }]).map((r) => (
          <div key={`e-${r.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Entregados por aplicar ({r.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(r.saldo, r.moneda)}</strong><span className="ayuda">{r.anticipos} saldo{r.anticipos === 1 ? '' : 's'} · {r.terceros} tercero{r.terceros === 1 ? '' : 's'}</span></div>
        ))}
        {resumen.atrasado.map((r) => (
          <div key={`a-${r.moneda}`} className="tarjeta cxp-cifra cxp-cifra-rojo"><span className="ayuda">Pasó la fecha de entrega</span><strong>{monto(r.saldo, r.moneda)}</strong><span className="ayuda">{r.anticipos} anticipo{r.anticipos === 1 ? '' : 's'} · pedir el bien o la devolución</span></div>
        ))}
        {resumen.recibidos.map((r) => (
          <div key={`r-${r.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Recibidos de clientes ({r.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(r.saldo, r.moneda)}</strong><span className="ayuda">Saldo a favor en Cobranzas</span></div>
        ))}
        <div className={`tarjeta cxp-cifra${resumen.porAprobar ? ' cxp-cifra-oro' : ''}`}><span className="ayuda">Por aprobar</span><strong>{resumen.porAprobar}</strong><span className="ayuda">Todo anticipo: 2 personas</span></div>
      </section>

      <div className="cxp-registrar">
        <div className="cxp-principal">
          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-anticipos">
            <div className="teso-tabla-cabeza">
              <h2 id="titulo-anticipos">Anticipos a proveedores · {abiertos.length}</h2>
              <span className="ayuda">Entregado − aplicado − devuelto = queda</span>
            </div>
            <ul className="anticipo-lista">
              {abiertos.map((a) => {
                const propias = cuotas.filter((c) => c.tercero_id === a.tercero_id && c.moneda === a.moneda);
                const lista = movs.get(a.anticipo_id) ?? [];
                const cuentasMoneda = cuentas.filter((c) => c.moneda === a.moneda);
                return (
                  <li key={a.anticipo_id} id={a.numero} className={a.dias_atraso ? 'anticipo-atrasado' : a.estado === 'por_aprobar' ? 'anticipo-por-aprobar' : undefined}>
                    <div className="anticipo-cabeza">
                      <div>
                        <strong>{a.tercero}</strong> <span className="teso-chip">{ESTADO_ANTICIPO[a.estado]}</span>
                        <p className={a.dias_atraso ? 'cxp-vencido' : 'ayuda'}>
                          {a.numero} · {a.finalidad}{a.entrega_esperada ? ` · entrega ${fechaCorta(a.entrega_esperada)}` : ''}
                          {a.dias_atraso ? ` · ${a.dias_atraso} día${a.dias_atraso === 1 ? '' : 's'} de atraso` : ''}
                        </p>
                        <p className="ayuda">
                          {fechaCorta(a.fecha)} · {a.cuenta} · {MEDIO_PAGO_CXP[a.medio as MedioPago] ?? a.medio}{a.centro ? ` · ${a.centro}` : ''}
                          {a.registrado_por ? ` · registró ${a.registrado_por}` : ''}
                          {a.estado === 'por_aprobar' ? ` · ${textoAprobacionesAnticipo(a)}` : ''}
                          {a.libro_numero ? ` · libro ${a.libro_numero} ${estadoLibro(a.libro_estado) ?? ''}` : ''}
                        </p>
                      </div>
                      <div className="anticipo-cifras">
                        <span className="ayuda">Entregado {monto(a.monto, a.moneda)}</span>
                        {a.estado === 'entregado' && <strong>Queda {monto(a.saldo, a.moneda)}</strong>}
                      </div>
                    </div>

                    {a.estado === 'por_aprobar' && (
                      <div className="botones">
                        {a.puedo_aprobar && (
                          <FormularioAccion accion={aprobarAnticipoCxp.bind(null, a.anticipo_id)} boton={a.aprobaciones + 1 >= a.aprobaciones_requeridas ? 'Aprobar y entregar' : 'Aprobar'} clase="teso-form-linea"
                            confirmar={`Se aprobará ${a.numero} por ${monto(a.monto, a.moneda)} a ${a.tercero}. ¿Revisó a quién se paga, la cuenta y el monto?`}><span /></FormularioAccion>
                        )}
                        {configura && (
                          <FormularioAccion accion={rechazarAnticipoCxp.bind(null, a.anticipo_id)} boton="Rechazar" claseBoton="boton secundario" clase="teso-form-linea"
                            confirmar={{ titulo: `¿Rechazar ${a.numero}?`, texto: 'No sale dinero. Queda en el historial con el motivo.', accion: 'Sí, rechazar', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        )}
                        <FormularioAccion accion={anularAnticipoCxp.bind(null, a.anticipo_id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: `¿Anular ${a.numero}?`, texto: 'Deja de esperar aprobación.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        {!a.puedo_aprobar && <span className="ayuda">{a.ya_aprobe ? 'Usted ya lo aprobó: falta otra persona.' : 'Lo aprueban administración o gerencia (no quien lo registró).'}</span>}
                      </div>
                    )}

                    {a.estado === 'entregado' && (
                      <>
                        {lista.length > 0 && (
                          <ul className="anticipo-movs">
                            {lista.map((m) => (
                              <li key={m.id} className={m.estado === 'anulado' ? 'teso-fila-anulada' : undefined}>
                                <span>{fechaCorta(m.fecha)} · {m.tipo === 'aplicacion' ? `Aplicado a ${m.detalle}` : `Devolución · ${m.detalle}${m.libro_estado ? ` · ${estadoLibro(m.libro_estado)}` : ''}`}{m.estado === 'anulado' && m.motivo ? ` · quitado: ${m.motivo}` : ''}</span>
                                <strong>{monto(m.monto, a.moneda)}</strong>
                                {m.estado === 'vigente' && m.tipo === 'aplicacion' && configura && (
                                  <FormularioAccion accion={quitarAplicacionAnticipoCxp.bind(null, m.id)} boton="Quitar" claseBoton="boton secundario" clase="teso-form-linea"
                                    confirmar={{ titulo: '¿Quitar esta aplicación?', texto: 'La cuota vuelve a deberse y el saldo vuelve al anticipo.', accion: 'Sí, quitar', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                                )}
                                {m.estado === 'vigente' && m.tipo === 'devolucion' && (
                                  <FormularioAccion accion={anularDevolucionAnticipoCxp.bind(null, m.id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                                    confirmar={{ titulo: '¿Anular esta devolución?', texto: 'El saldo vuelve al anticipo y el libro se corrige solo.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                                )}
                              </li>
                            ))}
                          </ul>
                        )}
                        {a.saldo > 0 && (
                          <div className="anticipo-acciones">
                            <details className="teso-reclasificar">
                              <summary>Aplicar a una factura</summary>
                              {propias.length ? (
                                <FormularioAccion accion={aplicarAnticipoCxp.bind(null, a.anticipo_id)} boton="Aplicar" clase="teso-form">
                                  <label>Cuota del documento
                                    <select name="cuota_id" required defaultValue="">
                                      <option value="" disabled>Elija…</option>
                                      {propias.map((c) => <option key={c.cuota_id} value={c.cuota_id}>{c.documento} · vence {fechaCorta(c.vence_el)} · queda {monto(c.saldo, c.moneda)}</option>)}
                                    </select></label>
                                  <label>Monto a aplicar<input name="monto" inputMode="decimal" required defaultValue={montoSugerido(a.saldo, propias[0]!.saldo).toLocaleString('es-BO', { minimumFractionDigits: 2 })} /></label>
                                  <p className="ayuda">No sale dinero otra vez: el anticipo ya salió. La deuda baja en lo aplicado.</p>
                                </FormularioAccion>
                              ) : <p className="ayuda">{a.tercero} no tiene documentos aprobados en {a.moneda === 'USD' ? 'USD' : 'Bs'} por pagar. Registre la factura en Por pagar y vuelva aquí.</p>}
                            </details>
                            <details className="teso-reclasificar">
                              <summary>Registrar devolución</summary>
                              <FormularioAccion accion={devolverAnticipoCxp.bind(null, a.anticipo_id, randomUUID())} boton="Registrar devolución" clase="teso-form">
                                <label>Entra a
                                  <select name="cuenta_id" required defaultValue="">
                                    <option value="" disabled>Elija…</option>
                                    {cuentasMoneda.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                                  </select></label>
                                <label>Cómo
                                  <select name="medio" defaultValue="transferencia">
                                    {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
                                  </select></label>
                                <label>Fecha<input type="date" name="fecha" required defaultValue={hoy} max={hoy} /></label>
                                <label>Monto<input name="monto" inputMode="decimal" required /></label>
                                <label>Referencia<input name="referencia" maxLength={120} /></label>
                              </FormularioAccion>
                            </details>
                          </div>
                        )}
                        {configura && a.saldo === a.monto && (
                          <FormularioAccion accion={anularAnticipoCxp.bind(null, a.anticipo_id)} boton="Anular anticipo" claseBoton="boton secundario" clase="teso-form-linea"
                            confirmar={{ titulo: `¿Anular ${a.numero}?`, texto: 'El libro se corrige solo (si ya estaba confirmado, queda una reversa).', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        )}
                      </>
                    )}
                  </li>
                );
              })}
              {!abiertos.length && <li className="ayuda">No hay anticipos a proveedores abiertos.</li>}
            </ul>
          </section>

          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-otros">
            <div className="teso-tabla-cabeza">
              <h2 id="titulo-otros">De otros módulos · {otros.length}</h2>
              <span className="ayuda">Se aplican y anulan en su módulo; aquí solo se ven.</span>
            </div>
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Origen</th><th>Tercero</th><th>Detalle</th><th className="num">Queda</th><th><span className="sr-only">Abrir</span></th></tr></thead>
                <tbody>
                  {otros.map((u, i) => (
                    <tr key={`${u.origen}-${u.tercero}-${u.moneda}-${i}`}>
                      <td data-etiqueta="Origen"><span className={`teso-chip teso-origen teso-origen-${u.origen}`}>{ORIGEN_ANTICIPO[u.origen]}</span><br /><span className="ayuda">{u.sentido === 'recibido' ? 'Nos adelantaron' : 'Adelantamos'}</span></td>
                      <td data-etiqueta="Tercero">{u.tercero}</td>
                      <td data-etiqueta="Detalle">{u.detalle}</td>
                      <td data-etiqueta="Queda" className="num">{monto(u.saldo, u.moneda)}</td>
                      <td>{u.ruta && <Link href={u.ruta}>Abrir</Link>}</td>
                    </tr>
                  ))}
                  {!otros.length && <tr><td colSpan={5} className="ayuda">Nada pendiente en Acopio, Estiba ni Cobranzas.{configura ? '' : ' El dinero de estiba lo ven administración y gerencia.'}</td></tr>}
                </tbody>
              </table>
            </div>
          </section>

          {cerrados.length > 0 && (
            <details className="tarjeta teso-tabla-tarjeta">
              <summary>Rechazados y anulados (últimos 90 días) · {cerrados.length}</summary>
              <ul className="cxp-lista">
                {cerrados.map((a) => <li key={a.anticipo_id}><div><strong>{a.numero} · {a.tercero}</strong><p className="ayuda">{ESTADO_ANTICIPO[a.estado]} · {a.motivo_cierre}</p></div><span>{monto(a.monto, a.moneda)}</span></li>)}
              </ul>
            </details>
          )}
        </div>

        <aside className="cxp-lateral" aria-label="Entregar anticipo">
          <RegistrarAnticipo terceros={terceros} centros={centros} cuentas={cuentas} hoy={hoy} limitePropietario={limitePropietario} />
          <section className="tarjeta anticipo-ejemplo">
            <h2>Así se aplica</h2>
            <p>Factura Bs 125.000 − anticipo Bs 40.000 = <strong>queda por pagar Bs 85.000</strong>.</p>
            <p className="ayuda">El anticipo ya salió del banco: al aplicarlo no sale dinero otra vez. Total desembolsado: Bs 125.000.</p>
          </section>
        </aside>
      </div>
    </div>
    </>
  );
}
