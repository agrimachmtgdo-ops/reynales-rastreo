import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { ESTADO_OPERACION, fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { MEDIO_PAGO_CXP, type MedioPago } from '@/lib/cxp';
import {
  ESTADO_FONDO, TIPO_DOC, cuadreRendicion, devolucionSugerida, leerFondos, leerGastosFondo, resumenFondos, type GastoFondo,
} from '@/lib/fondos';
import PestanasTesoreria from '../Pestanas';
import EntregarFondo, { type OpcionCuenta } from './EntregarFondo';
import FormGasto, { AdjuntarFoto, type OpcionConcepto } from './FormGasto';
import {
  anularFondo, aprobarFondo, aprobarRendicionFondo, enviarRendicionFondo, observarRendicionFondo, pagarReintegroFondo, quitarGastoFondo,
  rechazarFondo,
} from './acciones';

export const dynamic = 'force-dynamic';

interface Cuenta { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: 'banco' | 'caja' }

const estadoLibro = (e: string | null) => (e ? (ESTADO_OPERACION as Record<string, string>)[e] ?? e : null);
const bs = (m: Moneda) => (m === 'USD' ? 'USD' : 'Bs');

/** ERP · E6b · Fondos por rendir (diseño «E6 fondos por rendir»). */
export default async function PaginaFondos() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const [lis, ter, cen, ctas, con, pend] = await Promise.all([
    supabase.rpc('fondos_rendir_lista'),
    supabase.rpc('terceros_lista'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase').eq('activa', true).order('clase').order('banco'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, pide_centro').eq('tipo', 'egreso').eq('activo', true).is('clave_sistema', null).order('orden'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (lis.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Fondos por rendir</h1><div className="mensaje-error">{mensajeLectura('esta información', lis.error)}</div></section></>;
  }
  const fondos = leerFondos(lis.data);
  const resumen = resumenFondos(fondos);
  const atrasoDe = new Map(fondos.filter((f) => f.estado === 'entregado' && (f.dias_atraso ?? 0) > 0).map((f) => [f.tercero_id, f.numero]));
  const terceros = ((ter.data ?? []) as { id: string; nombre: string; activo?: boolean }[])
    .filter((t) => t.activo !== false).map((t) => ({ id: t.id, nombre: t.nombre, atrasado: atrasoDe.get(t.id) ?? null }))
    .sort((a, b) => a.nombre.localeCompare(b.nombre));
  const centros = (cen.data ?? []) as { id: string; codigo: string; nombre: string }[];
  const conceptos = (con.data ?? []) as OpcionConcepto[];
  const cuentas: OpcionCuenta[] = ((ctas.data ?? []) as Cuenta[]).map((c) => ({
    id: c.id, moneda: c.moneda, clase: c.clase,
    nombre: `${c.clase === 'caja' ? 'Caja · ' : ''}${c.banco} · ${bs(c.moneda)}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`,
  }));
  const abiertos = fondos.filter((f) => ['por_aprobar', 'entregado', 'en_revision'].includes(f.estado)
    || (f.estado === 'cerrado' && f.reintegro > 0 && !f.reintegro_pagado));
  const cerrados = fondos.filter((f) => !abiertos.includes(f));
  const conGastos = abiertos.filter((f) => f.estado === 'entregado' || f.estado === 'en_revision');
  const gastos = new Map<string, GastoFondo[]>(await Promise.all(conGastos.map(async (f) => {
    const { data } = await supabase.rpc('fondo_gastos', { p_fondo: f.fondo_id });
    return [f.fondo_id, leerGastosFondo(data)] as const;
  })));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Fondos por rendir</p>
          <h1>Dinero entregado a personas para gastos</h1>
          <p className="ayuda">Cada fondo tiene custodio, finalidad y plazo. La rendición reparte el gasto por concepto y centro sin volver a sacar dinero.</p>
        </div>
      </div>
      <PestanasTesoreria activa="fondos" conteos={{ revisar: pend.count ?? 0, fondos: resumen.porAprobar + resumen.enRevision }} />

      <section className="cxp-tarjetas" aria-label="Resumen de fondos">
        {(resumen.enManos.length ? resumen.enManos : [{ moneda: 'BOB' as Moneda, monto: 0, fondos: 0 }]).map((r) => (
          <div key={r.moneda} className="tarjeta cxp-cifra"><span className="ayuda">En manos de personas ({bs(r.moneda)})</span><strong>{monto(r.monto, r.moneda)}</strong><span className="ayuda">{r.fondos} fondo{r.fondos === 1 ? '' : 's'} sin cerrar</span></div>
        ))}
        <div className={`tarjeta cxp-cifra${resumen.atrasados ? ' cxp-cifra-rojo' : ''}`}><span className="ayuda">Atrasados</span><strong>{resumen.atrasados}</strong><span className="ayuda">Pasaron el plazo sin rendir: no reciben otro</span></div>
        <div className={`tarjeta cxp-cifra${resumen.porAprobar ? ' cxp-cifra-oro' : ''}`}><span className="ayuda">Por aprobar</span><strong>{resumen.porAprobar}</strong><span className="ayuda">Lo aprueba otra persona</span></div>
        <div className={`tarjeta cxp-cifra${resumen.enRevision ? ' cxp-cifra-oro' : ''}`}><span className="ayuda">Rendiciones por revisar</span><strong>{resumen.enRevision}</strong><span className="ayuda">{resumen.reintegros ? `${resumen.reintegros} reintegro${resumen.reintegros === 1 ? '' : 's'} por pagar` : 'No las revisa quien las envió'}</span></div>
      </section>

      <div className="cxp-registrar">
        <div className="cxp-principal">
          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-fondos">
            <div className="teso-tabla-cabeza">
              <h2 id="titulo-fondos">Fondos abiertos · {abiertos.length}</h2>
              <span className="ayuda">Gastos + devolución = entregado</span>
            </div>
            <ul className="anticipo-lista">
              {abiertos.map((f) => {
                const lista = gastos.get(f.fondo_id) ?? [];
                const cuadre = cuadreRendicion(f.monto, f.gastado, f.estado === 'en_revision' ? f.devolucion : devolucionSugerida(f.monto, f.gastado));
                const cuentasMoneda = cuentas.filter((c) => c.moneda === f.moneda);
                return (
                  <li key={f.fondo_id} id={f.numero} className={f.dias_atraso ? 'anticipo-atrasado' : f.estado === 'por_aprobar' || f.estado === 'en_revision' ? 'anticipo-por-aprobar' : undefined}>
                    <div className="anticipo-cabeza">
                      <div>
                        <strong>{f.numero} · {f.custodio}</strong> <span className="teso-chip">{f.dias_atraso ? 'Atrasado' : ESTADO_FONDO[f.estado]}</span>
                        <p className={f.dias_atraso ? 'cxp-vencido' : 'ayuda'}>
                          {f.finalidad} · entregado {fechaCorta(f.fecha)} · rinde hasta {fechaCorta(f.rinde_hasta)}
                          {f.dias_atraso ? ` · ${f.dias_atraso} día${f.dias_atraso === 1 ? '' : 's'} de atraso · no se entrega otro fondo hasta rendir` : ''}
                        </p>
                        <p className="ayuda">
                          {f.cuenta} · {MEDIO_PAGO_CXP[f.medio as MedioPago] ?? f.medio}{f.centro ? ` · ${f.centro}` : ''}
                          {f.registrado_por ? ` · registró ${f.registrado_por}` : ''}
                          {f.estado === 'por_aprobar' ? ` · ${f.aprobaciones} de ${f.aprobaciones_requeridas} aprobaci${f.aprobaciones_requeridas === 1 ? 'ón' : 'ones'}` : ''}
                          {f.libro_numero ? ` · libro ${f.libro_numero} ${estadoLibro(f.libro_estado) ?? ''}` : ''}
                        </p>
                        {f.observacion && f.estado === 'entregado' && <p className="mensaje-error">Observada: {f.observacion}</p>}
                      </div>
                      <div className="anticipo-cifras">
                        <strong>{monto(f.monto, f.moneda)}</strong>
                        {(f.estado === 'entregado' || f.estado === 'en_revision') && <span className="ayuda">Gastos {monto(f.gastado, f.moneda)}</span>}
                      </div>
                    </div>

                    {f.estado === 'por_aprobar' && (
                      <div className="botones">
                        {f.puedo_aprobar && (
                          <FormularioAccion accion={aprobarFondo.bind(null, f.fondo_id)} boton={f.aprobaciones + 1 >= f.aprobaciones_requeridas ? 'Aprobar y entregar' : 'Aprobar'} clase="teso-form-linea"
                            confirmar={`Se aprobará ${f.numero} por ${monto(f.monto, f.moneda)} a ${f.custodio}. ¿Revisó el custodio, el plazo y el monto?`}><span /></FormularioAccion>
                        )}
                        {configura && (
                          <FormularioAccion accion={rechazarFondo.bind(null, f.fondo_id)} boton="Rechazar" claseBoton="boton secundario" clase="teso-form-linea"
                            confirmar={{ titulo: `¿Rechazar ${f.numero}?`, texto: 'No sale dinero. Queda en el historial con el motivo.', accion: 'Sí, rechazar', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        )}
                        <FormularioAccion accion={anularFondo.bind(null, f.fondo_id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: `¿Anular ${f.numero}?`, texto: 'Deja de esperar aprobación.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        {!f.puedo_aprobar && <span className="ayuda">Lo aprueban administración o gerencia (no quien lo registró).</span>}
                      </div>
                    )}

                    {(f.estado === 'entregado' || f.estado === 'en_revision') && (
                      <>
                        {lista.length > 0 && (
                          <ul className="anticipo-movs">
                            {lista.map((g) => (
                              <li key={g.id} className={g.foto_ruta ? undefined : 'fondo-observado'}>
                                <span>
                                  {fechaCorta(g.fecha)} · {g.comprobante}
                                  <br /><span className="ayuda">{g.concepto}{g.centro ? ` · ${g.centro}` : ''} · {TIPO_DOC[g.tipo_doc]}{g.foto_ruta ? ' · foto adjunta' : ' · observado: falta la foto'}</span>
                                </span>
                                <strong>{monto(g.monto, f.moneda)}</strong>
                                {f.estado === 'entregado' && !g.foto_ruta && <AdjuntarFoto modo="fondo" hoy={hoy} gasto={{ ...g, fondo_id: f.fondo_id }} />}
                                {f.estado === 'entregado' && (
                                  <FormularioAccion accion={quitarGastoFondo.bind(null, g.id)} boton="Quitar" claseBoton="boton secundario" clase="teso-form-linea"
                                    confirmar={`¿Quitar «${g.comprobante}» de la rendición?`}><span /></FormularioAccion>
                                )}
                              </li>
                            ))}
                          </ul>
                        )}
                        <div className="fondo-cuadre">
                          <span>Gastos {monto(f.gastado, f.moneda)} + devolución {monto(f.estado === 'en_revision' ? f.devolucion : devolucionSugerida(f.monto, f.gastado), f.moneda)}</span>
                          <strong>{monto(f.monto, f.moneda)}</strong>
                          {cuadre.reintegro > 0 && <span className="cxp-vencido">Gastó de más: reintegro de {monto(cuadre.reintegro, f.moneda)} (se aprueba con la rendición y se paga aparte).</span>}
                          <span className="ayuda">Egreso neto de tesorería: {monto(f.gastado, f.moneda)}.</span>
                        </div>
                      </>
                    )}

                    {f.estado === 'entregado' && (
                      <div className="anticipo-acciones">
                        <details className="teso-reclasificar">
                          <summary>Agregar comprobante</summary>
                          <FormGasto modo="fondo" destinoId={f.fondo_id} moneda={f.moneda} conceptos={conceptos} centros={centros} hoy={hoy} desde={f.fecha} />
                        </details>
                        <details className="teso-reclasificar">
                          <summary>Enviar rendición a revisión</summary>
                          <FormularioAccion accion={enviarRendicionFondo.bind(null, f.fondo_id)} boton="Enviar a revisión" clase="teso-form">
                            <label>Devolución (lo que no gastó)<input name="devolucion_monto" inputMode="decimal" defaultValue={devolucionSugerida(f.monto, f.gastado).toLocaleString('es-BO', { minimumFractionDigits: 2 })} /></label>
                            <label>Entra a
                              <select name="devolucion_cuenta_id" defaultValue="">
                                <option value="">Sin devolución</option>
                                {cuentasMoneda.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                              </select></label>
                            <label>Cómo
                              <select name="devolucion_medio" defaultValue="efectivo">
                                {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
                              </select></label>
                            <label>Fecha de la devolución<input type="date" name="devolucion_fecha" defaultValue={hoy} max={hoy} /></label>
                            <p className="ayuda">{f.sin_foto ? `Hay ${f.sin_foto} comprobante${f.sin_foto === 1 ? '' : 's'} sin foto: adjúntela${f.sin_foto === 1 ? '' : 's'} antes de enviar. ` : ''}La revisa otra persona; al aprobarla, el fondo se cierra.</p>
                          </FormularioAccion>
                        </details>
                        {configura && lista.length === 0 && (
                          <FormularioAccion accion={anularFondo.bind(null, f.fondo_id)} boton="Anular fondo" claseBoton="boton secundario" clase="teso-form-linea"
                            confirmar={{ titulo: `¿Anular ${f.numero}?`, texto: 'El libro se corrige solo (si ya estaba confirmado, queda una reversa).', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                        )}
                      </div>
                    )}

                    {f.estado === 'en_revision' && (
                      <div className="botones">
                        {f.puedo_revisar ? (
                          <>
                            <FormularioAccion accion={aprobarRendicionFondo.bind(null, f.fondo_id)} boton="Aprobar rendición" clase="teso-form-linea"
                              confirmar={`Se cerrará ${f.numero}: gastos ${monto(f.gastado, f.moneda)}${f.devolucion ? ` y devolución ${monto(f.devolucion, f.moneda)}` : ''}${f.reintegro ? `; reintegro ${monto(f.reintegro, f.moneda)}` : ''}. ¿Revisó cada comprobante?`}><span /></FormularioAccion>
                            <FormularioAccion accion={observarRendicionFondo.bind(null, f.fondo_id)} boton="Observar" claseBoton="boton secundario" clase="teso-form-linea"
                              confirmar={{ titulo: `¿Observar la rendición de ${f.numero}?`, texto: 'Vuelve al custodio con su nota para corregirla.', accion: 'Sí, observar', motivo: { etiqueta: 'Qué hay que corregir (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                          </>
                        ) : <span className="ayuda">Envió {f.enviado_por ?? 'usted'}: la revisa otra persona.</span>}
                      </div>
                    )}

                    {f.estado === 'cerrado' && f.reintegro > 0 && !f.reintegro_pagado && (
                      <details className="teso-reclasificar" open>
                        <summary>Pagar reintegro de {monto(f.reintegro, f.moneda)}</summary>
                        <FormularioAccion accion={pagarReintegroFondo.bind(null, f.fondo_id)} boton="Pagar reintegro" clase="teso-form">
                          <label>Sale de
                            <select name="cuenta_id" required defaultValue="">
                              <option value="" disabled>Elija…</option>
                              {cuentasMoneda.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                            </select></label>
                          <label>Cómo
                            <select name="medio" defaultValue="efectivo">
                              {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
                            </select></label>
                          <label>Fecha<input type="date" name="fecha" required defaultValue={hoy} max={hoy} /></label>
                          <label>Referencia<input name="referencia" maxLength={120} /></label>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                );
              })}
              {!abiertos.length && <li className="ayuda">No hay fondos por rendir abiertos.</li>}
            </ul>
          </section>

          {cerrados.length > 0 && (
            <details className="tarjeta teso-tabla-tarjeta">
              <summary>Rendidos, rechazados y anulados (últimos 90 días) · {cerrados.length}</summary>
              <ul className="cxp-lista">
                {cerrados.map((f) => (
                  <li key={f.fondo_id} id={f.numero}>
                    <div><strong>{f.numero} · {f.custodio}</strong><p className="ayuda">{ESTADO_FONDO[f.estado]} · {f.finalidad}{f.motivo_cierre ? ` · ${f.motivo_cierre}` : ''}{f.estado === 'cerrado' ? ` · gastos ${monto(f.gastado, f.moneda)}${f.devolucion ? ` · devolvió ${monto(f.devolucion, f.moneda)}` : ''}${f.reintegro ? ` · reintegro ${monto(f.reintegro, f.moneda)}` : ''}` : ''}</p></div>
                    <span>{monto(f.monto, f.moneda)}</span>
                  </li>
                ))}
              </ul>
            </details>
          )}
        </div>

        <aside className="cxp-lateral" aria-label="Entregar fondo">
          <EntregarFondo terceros={terceros} centros={centros} cuentas={cuentas} hoy={hoy} />
          <section className="tarjeta anticipo-ejemplo">
            <h2>Así se rinde</h2>
            <p>Fondo Bs 5.000 = repuestos 2.500 + combustible 800 + transporte 400 + <strong>devolución 1.300</strong>.</p>
            <p className="ayuda">Egreso neto de tesorería: Bs 3.700. Cada comprobante lleva su foto, concepto y centro. Si gastó de más, la diferencia es un reintegro que se paga aparte.</p>
          </section>
        </aside>
      </div>
    </div>
    </>
  );
}
