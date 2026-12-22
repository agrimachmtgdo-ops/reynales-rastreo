import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaCorta, monto, textoAprobaciones, type Moneda } from '@/lib/tesoreria';
import {
  PRIORIDAD, TIPO_DOCUMENTO_CXP, TRAMOS, antiguedadPorTercero, leerCuotasSaldo, leerRetenciones, resumenDeuda, type Prioridad, type TipoDocumentoCxp,
} from '@/lib/cxp';
import PestanasTesoreria from '../Pestanas';
import {
  anularDocumentoCxp, aprobarDocumentoCxp, disputaDocumentoCxp, guardarRetencionCxp, observarDocumentoCxp, prioridadCuotaCxp, reprogramarCuotaCxp,
} from './acciones';

export const dynamic = 'force-dynamic';

interface PorAprobar {
  documento_id: string; numero: string; tercero: string; tipo: TipoDocumentoCxp; numero_proveedor: string | null; fecha: string; moneda: Moneda;
  monto: number; equivalente_bs: number; concepto: string; centro: string | null; registrado_por: string | null; registrado_en: string;
  aprobaciones_requeridas: number; aprobaciones: number; requiere_propietario: boolean; ya_aprobe: boolean; puedo_aprobar: boolean;
  requiere_bancarizar: boolean; respaldo_ruta: string | null;
}
interface Observado { id: string; numero: string; observacion: string; monto: number; moneda: Moneda; numero_proveedor: string | null; terceros: { nombre: string } | null }

/** ERP · E5a · A quién debemos y aprobaciones (diseño «CxP - E5 a quién debemos y aprobaciones»). */
export default async function PaginaPorPagar() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const [cuo, apr, obs, ret, pend] = await Promise.all([
    supabase.rpc('cxp_cuotas_saldo', { p_fecha: hoy, p_tercero: null }),
    supabase.rpc('cxp_por_aprobar'),
    supabase.from('cxp_documentos').select('id, numero, observacion, monto, moneda, numero_proveedor, terceros(nombre)').eq('estado', 'observado').order('observado_en'),
    supabase.from('configuracion').select('valor').eq('clave', 'cxp_retenciones').maybeSingle(),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (cuo.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Por pagar</h1><div className="mensaje-error">{mensajeLectura('esta información', cuo.error)}</div></section></>;
  }
  const cuotas = leerCuotasSaldo(cuo.data);
  const porAprobar = ((apr.data ?? []) as PorAprobar[]).map((p) => ({ ...p, monto: Number(p.monto), equivalente_bs: Number(p.equivalente_bs) }));
  const observados = (obs.data ?? []) as unknown as Observado[];
  const resumen = resumenDeuda(cuotas, hoy);
  const antiguedad = antiguedadPorTercero(cuotas, hoy);
  const retenciones = leerRetenciones(ret.data?.valor);
  const equivalentePorAprobar = porAprobar.reduce((s, p) => s + p.equivalente_bs, 0);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería</p>
          <h1>Por pagar</h1>
          <p className="ayuda">A quién debemos, cuándo vence y qué espera aprobación. El maní y la estiba siguen en sus módulos.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href="/tesoreria/pagar/pagos">Propuesta de pagos</Link><Link className="boton" href="/tesoreria/pagar/nuevo">Registrar documento</Link></div>
      </div>
      <PestanasTesoreria activa="pagar" conteos={{ revisar: pend.count ?? 0, pagar: porAprobar.length }} />

      <section className="cxp-tarjetas" aria-label="Resumen de lo que debemos">
        {(resumen.length ? resumen : [{ moneda: 'BOB' as Moneda, debemos: 0, vencido: 0, proximos7: 0, enDisputa: 0, cuotas: 0 }]).map((r) => (
          <div key={r.moneda} className="cxp-grupo-tarjetas">
            <div className="tarjeta cxp-cifra"><span className="ayuda">Debemos ({r.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(r.debemos, r.moneda)}</strong><span className="ayuda">{r.cuotas} cuota{r.cuotas === 1 ? '' : 's'}{r.enDisputa ? ` · ${monto(r.enDisputa, r.moneda)} en disputa` : ''}</span></div>
            <div className={`tarjeta cxp-cifra${r.vencido > 0 ? ' cxp-cifra-rojo' : ''}`}><span className="ayuda">Vencido</span><strong>{monto(r.vencido, r.moneda)}</strong></div>
            <div className="tarjeta cxp-cifra"><span className="ayuda">Próximos 7 días</span><strong>{monto(r.proximos7, r.moneda)}</strong></div>
          </div>
        ))}
        <div className={`tarjeta cxp-cifra${porAprobar.length ? ' cxp-cifra-oro' : ''}`}><span className="ayuda">Por aprobar</span><strong>{porAprobar.length}</strong><span className="ayuda">≈ {monto(equivalentePorAprobar, 'BOB')}</span></div>
      </section>

      {observados.length > 0 && (
        <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-observados">
          <h2 id="titulo-observados">Observados · {observados.length}</h2>
          <p className="ayuda">Volvieron con una observación. Corríjalos y se envían otra vez a aprobación.</p>
          <ul className="cxp-lista">
            {observados.map((o) => (
              <li key={o.id}>
                <div><strong>{o.numero}</strong> · {o.terceros?.nombre ?? '—'}{o.numero_proveedor ? ` · n.º ${o.numero_proveedor}` : ''} · {monto(Number(o.monto), o.moneda)}
                  <p className="ayuda">{o.observacion}</p></div>
                <Link className="boton secundario boton-chico" href={`/tesoreria/pagar/nuevo?corregir=${o.id}`}>Corregir</Link>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-por-aprobar">
        <div className="teso-tabla-cabeza">
          <div>
            <h2 id="titulo-por-aprobar">Por aprobar · {porAprobar.length}</h2>
            <p className="ayuda">Aprueban administración o gerencia; quien lo registró no lo aprueba. Desde Bs 20.000, dos personas; desde Bs 100.000, una es el propietario.</p>
          </div>
        </div>
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas teso-tabla">
            <thead><tr><th>Documento</th><th>A quién</th><th>Concepto</th><th className="num">Monto</th><th>Aprobación</th><th><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>
              {porAprobar.map((p) => (
                <tr key={p.documento_id}>
                  <td data-etiqueta="Documento"><strong>{p.numero}</strong><br /><span className="ayuda">{TIPO_DOCUMENTO_CXP[p.tipo]}{p.numero_proveedor ? ` ${p.numero_proveedor}` : ''} · {fechaCorta(p.fecha)}</span>
                    {p.respaldo_ruta && <><br /><a href={`/tesoreria/pagar/respaldo/${p.documento_id}`} target="_blank" rel="noopener">Ver respaldo</a></>}</td>
                  <td data-etiqueta="A quién">{p.tercero}<br /><span className="ayuda">Registró {p.registrado_por ?? '—'}</span></td>
                  <td data-etiqueta="Concepto">{p.concepto}{p.centro ? <><br /><span className="ayuda">{p.centro}</span></> : null}</td>
                  <td data-etiqueta="Monto" className="num">{monto(p.monto, p.moneda)}{p.moneda === 'USD' && <><br /><span className="ayuda">≈ {monto(p.equivalente_bs, 'BOB')}</span></>}
                    {p.requiere_bancarizar && <><br /><span className="teso-chip teso-chip-oro">Pagar por banco</span></>}</td>
                  <td data-etiqueta="Aprobación"><span className="teso-chip teso-chip-oro">{textoAprobaciones(p.aprobaciones, p.aprobaciones_requeridas, p.requiere_propietario)}</span>
                    {p.ya_aprobe && <><br /><span className="ayuda">Usted ya aprobó: falta otra persona</span></>}</td>
                  <td className="teso-acciones">
                    <div className="teso-botones-fila">
                      {p.puedo_aprobar && (
                        <FormularioAccion accion={aprobarDocumentoCxp.bind(null, p.documento_id)} boton="Aprobar" clase="teso-form-linea"
                          confirmar={`Se aprobará ${p.numero} por ${monto(p.monto, p.moneda)} a ${p.tercero}. ¿Revisó el respaldo, el monto y a quién se paga?`}><span /></FormularioAccion>
                      )}
                      {configura && (
                        <FormularioAccion accion={observarDocumentoCxp.bind(null, p.documento_id)} boton="Observar" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: `¿Observar ${p.numero}?`, texto: 'Vuelve a quien lo registró para corregirlo. Las aprobaciones dadas se pierden.', accion: 'Sí, observar', motivo: { etiqueta: 'Qué hay que corregir (al menos 10 letras)', minimo: 10 } }}>
                          <span />
                        </FormularioAccion>
                      )}
                      <FormularioAccion accion={anularDocumentoCxp.bind(null, p.documento_id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                        confirmar={{ titulo: `¿Anular ${p.numero}?`, texto: 'No será deuda. Queda en el historial con el motivo.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                        <span />
                      </FormularioAccion>
                      {!p.puedo_aprobar && !p.ya_aprobe && <span className="ayuda">Espera a administración o gerencia</span>}
                    </div>
                  </td>
                </tr>
              ))}
              {!porAprobar.length && <tr><td colSpan={6} className="ayuda">{hayLecturasFallidas() ? 'No se pudo comprobar.' : 'Nada espera aprobación.'}</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-antiguedad">
        <h2 id="titulo-antiguedad">Antigüedad de lo que debemos</h2>
        <p className="ayuda">Por la fecha programada de cada cuota, hoy {fechaCorta(hoy)}. Solo documentos aprobados. La retención se debe a Impuestos Nacionales.</p>
        <div className="tabla-desplazable">
          <table className="teso-tabla cxp-antiguedad">
            <thead><tr><th>A quién</th>{TRAMOS.filter((t) => t.id !== 'sin_fecha').map((t) => <th key={t.id} className="num">{t.nombre}</th>)}<th className="num">Total</th></tr></thead>
            <tbody>
              {antiguedad.map((a) => (
                <tr key={a.clave}>
                  <td>{a.tercero}{a.enDisputa > 0 && <> <span className="teso-chip teso-chip-rojo">Disputa {monto(a.enDisputa, a.moneda)}</span></>}</td>
                  {TRAMOS.filter((t) => t.id !== 'sin_fecha').map((t) => (
                    <td key={t.id} className={`num${t.alerta && a.tramos[t.id] > 0 ? ' cxp-vencido' : ''}`}>{a.tramos[t.id] ? monto(a.tramos[t.id], a.moneda) : '—'}</td>
                  ))}
                  <td className="num"><strong>{monto(a.total, a.moneda)}</strong></td>
                </tr>
              ))}
              {!antiguedad.length && <tr><td colSpan={10} className="ayuda">No debemos nada registrado aquí.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-cuotas">
        <h2 id="titulo-cuotas">Cuotas por pagar · {cuotas.length}</h2>
        <p className="ayuda">Cambiar la fecha no borra el vencimiento del contrato. Una deuda en disputa sigue aquí, pero no entra en la propuesta de pagos.</p>
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas teso-tabla">
            <thead><tr><th>Vence</th><th>A quién</th><th>Documento</th><th className="num">Saldo</th><th>Prioridad</th><th><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>
              {cuotas.map((c) => (
                <tr key={c.cuota_id}>
                  <td data-etiqueta="Vence"><span className={c.vence_el < hoy ? 'cxp-vencido' : undefined}>{fechaCorta(c.vence_el)}</span>
                    {c.reprogramada && <><br /><span className="ayuda">Contrato: {fechaCorta(c.vence_contractual)}</span></>}</td>
                  <td data-etiqueta="A quién">{c.tercero}{c.en_disputa && <> <span className="teso-chip teso-chip-rojo">Disputa</span></>}</td>
                  <td data-etiqueta="Documento">{c.documento}<br /><span className="ayuda">{c.concepto}{c.centro ? ` · ${c.centro}` : ''}</span></td>
                  <td data-etiqueta="Saldo" className="num">{monto(c.saldo, c.moneda)}{c.requiere_bancarizar && <><br /><span className="teso-chip teso-chip-oro">Por banco</span></>}</td>
                  <td data-etiqueta="Prioridad">{PRIORIDAD[c.prioridad]}</td>
                  <td className="teso-acciones">
                    <details className="teso-reclasificar">
                      <summary>Cambiar</summary>
                      <FormularioAccion accion={reprogramarCuotaCxp.bind(null, c.cuota_id)} boton="Cambiar fecha" clase="teso-form">
                        <label>Nueva fecha<input type="date" name="fecha" required defaultValue={c.vence_el} /></label>
                        <label>Motivo (al menos 10 letras)<input name="motivo" required minLength={10} /></label>
                      </FormularioAccion>
                      <FormularioAccion accion={prioridadCuotaCxp.bind(null, c.cuota_id)} boton="Guardar prioridad" clase="teso-form">
                        <label>Prioridad
                          <select name="prioridad" defaultValue={c.prioridad}>
                            {(Object.keys(PRIORIDAD) as Prioridad[]).map((p) => <option key={p} value={p}>{PRIORIDAD[p]}</option>)}
                          </select></label>
                      </FormularioAccion>
                      <FormularioAccion accion={disputaDocumentoCxp.bind(null, c.documento_id, !c.en_disputa)} boton={c.en_disputa ? 'Cerrar disputa' : 'Marcar en disputa'}
                        claseBoton="boton secundario" clase="teso-form-linea"
                        confirmar={{ titulo: c.en_disputa ? `¿Cerrar la disputa de ${c.documento}?` : `¿Marcar ${c.documento} en disputa?`, texto: c.en_disputa ? 'Vuelve a la propuesta de pagos.' : 'Sigue visible como deuda, pero no se propone para pagar.', accion: c.en_disputa ? 'Sí, cerrar' : 'Sí, marcar', motivo: { etiqueta: 'Causa (al menos 10 letras)', minimo: 10 } }}>
                        <span />
                      </FormularioAccion>
                      {configura && (
                        <FormularioAccion accion={anularDocumentoCxp.bind(null, c.documento_id)} boton="Anular documento" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: `¿Anular ${c.documento}?`, texto: 'Deja de ser deuda (todas sus cuotas). Queda en el historial con el motivo.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                          <span />
                        </FormularioAccion>
                      )}
                    </details>
                  </td>
                </tr>
              ))}
              {!cuotas.length && <tr><td colSpan={6} className="ayuda">Sin cuotas por pagar.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-retenciones">
        <h2 id="titulo-retenciones">Retenciones</h2>
        <p className="ayuda">Una retención solo se puede usar cuando el contador la validó. {configura ? 'Anote aquí la validación y las tasas.' : 'La anotan administración o gerencia.'}</p>
        <div className="cxp-retenciones">
          {(['bienes', 'servicios'] as const).map((k) => (
            <div key={k} className="cxp-retencion">
              <h3>{k === 'bienes' ? 'Compra de bienes sin factura' : 'Servicios sin factura'}</h3>
              <p><span className={`teso-chip${retenciones[k].validada ? '' : ' teso-chip-oro'}`}>{retenciones[k].validada ? 'Validada' : 'Sin validar'}</span>{' '}
                IUE {retenciones[k].iue} % + IT {retenciones[k].it} %{retenciones[k].nota ? ` · ${retenciones[k].nota}` : ''}</p>
              {configura && (
                <details className="teso-reclasificar">
                  <summary>Cambiar</summary>
                  <FormularioAccion accion={guardarRetencionCxp.bind(null, k)} boton="Guardar" clase="teso-form">
                    <label>IUE (%)<input name="iue" inputMode="decimal" required defaultValue={String(retenciones[k].iue).replace('.', ',')} /></label>
                    <label>IT (%)<input name="it" inputMode="decimal" required defaultValue={String(retenciones[k].it).replace('.', ',')} /></label>
                    <label className="cxp-check"><input type="checkbox" name="validada" defaultChecked={retenciones[k].validada} /> El contador la validó</label>
                    <label>Quién la validó y cuándo<input name="nota" defaultValue={retenciones[k].nota ?? ''} maxLength={200} /></label>
                  </FormularioAccion>
                </details>
              )}
            </div>
          ))}
        </div>
      </section>
    </div>
    </>
  );
}
