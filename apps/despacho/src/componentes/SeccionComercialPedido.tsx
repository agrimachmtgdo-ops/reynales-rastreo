import FormularioAccion from '@/componentes/FormularioAccion';
import SubirDocumentoComercial from '@/componentes/SubirDocumentoComercial';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { formatoHora } from '@/lib/tipos';
import { formatoToneladas } from '@/lib/pedidos';
import {
  ANTICIPO_DESDE, ANTICIPO_VENCE, dinero, fechaCorta, LC_PLAZO, DOCUMENTOS_MODO, MEDIOS_PAGO_COMERCIAL, SALDO_DESDE, SALDO_VENCE, textoPlazoAnticipo, nombreMedio, nombreSeguro, nombreTipoDocumento, SEGUROS, tamanoArchivo, TERMINOS_PAGO, textoPago,
  type CondicionesPedido, type DocumentoComercial,
} from '@/lib/comercial';
import { anularDocumentoComercial, guardarCondiciones, registrarDocumentoComercial } from '@/app/(panel)/pedidos/comercial';

/**
 * Flujo comercial V0 (diseño «Ficha del pedido - V0 condiciones y documentos»): condiciones comerciales y
 * documentos del pedido. No se muestra a quien no ve el precio (logística y almacén): lo decide la base de datos.
 */
export default async function SeccionComercialPedido({
  pedido, cliente, toneladas, editable, cancelado,
}: { pedido: string; cliente: string; toneladas: number; editable: boolean; cancelado: boolean }) {
  const supabase = await crearClienteServidor();
  const { data: ve, error: eVe } = await supabase.rpc('puede_ver_precio', { p_cliente: cliente });
  if (eVe || !ve) return null; // Sin la migración aplicada, o sin permiso: la ficha sigue igual que antes.
  const [{ data: cData }, { data: dData }, { data: nombres }] = await Promise.all([
    supabase.from('condiciones_pedido').select('*').eq('pedido_id', pedido).maybeSingle(),
    supabase.from('documentos_comerciales').select('id, tipo, descripcion, sha256, bytes, mime, subido_en, subido_por, anulado_en, motivo_anulacion')
      .eq('pedido_id', pedido).order('subido_en', { ascending: false }),
    supabase.from('usuarios').select('id, nombre'),
  ]);
  const c = cData as CondicionesPedido | null;
  const docs = (dData ?? []) as DocumentoComercial[];
  const nombre = new Map(((nombres ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre ?? '']));
  return <VistaComercialPedido pedido={pedido} toneladas={toneladas} puedeEditar={editable && !cancelado} condiciones={c} documentos={docs} nombres={nombre} />;
}

/** Parte visible de la sección (separada de la consulta para poder revisarla con datos de ejemplo). */
export function VistaComercialPedido({
  pedido, toneladas, puedeEditar, condiciones: c, documentos: docs, nombres: nombre,
}: {
  pedido: string; toneladas: number; puedeEditar: boolean; condiciones: CondicionesPedido | null;
  documentos: DocumentoComercial[]; nombres: Map<string, string>;
}) {
  const vigentes = docs.filter((d) => !d.anulado_en);
  const anulados = docs.filter((d) => d.anulado_en);
  const valor = c ? Number(c.precio_t) * toneladas : 0;
  const pago = c ? textoPago(c) : null;
  const tol = c?.tolerancia_pct != null ? Number(c.tolerancia_pct) : null;

  return (
    <section className="tarjeta seccion-comercial" aria-labelledby="titulo-comercial">
      <div className="rejilla-comercial">
        <div className="bloque-comercial">
          <div className="cabecera-comercial">
            <h2 id="titulo-comercial">Condiciones comerciales</h2>
            <span className="chip-privado">Solo administración, gerencia y comercial</span>
          </div>
          {c ? (
            <>
              <div className="cifras-comercial">
                <div><span>Precio</span><strong>{dinero(Number(c.precio_t), c.moneda, 2)}</strong><small>Por tonelada</small></div>
                <div><span>Valor del pedido</span><strong>{dinero(valor, c.moneda)}</strong>
                  <small>{c.moneda === 'USD' && c.tipo_cambio ? `${dinero(valor * Number(c.tipo_cambio), 'BOB')} a ${Number(c.tipo_cambio).toLocaleString('es-BO', { minimumFractionDigits: 2 })}` : formatoToneladas(toneladas)}</small></div>
                <div><span>Forma de pago</span><strong>{pago?.principal}</strong><small>{pago?.detalle ?? nombreMedio(c.medio_pago)}</small></div>
                <div><span>Tolerancia</span><strong>{tol != null ? `± ${tol.toLocaleString('es-BO')} %` : 'Sin indicar'}</strong>
                  <small>{tol != null ? `${formatoToneladas(toneladas * (1 - tol / 100))} a ${formatoToneladas(toneladas * (1 + tol / 100))}` : 'Cantidad exacta'}</small></div>
              </div>
              <dl className="lista-datos datos-comercial">
                <div><dt>Medio de pago</dt><dd>{nombreMedio(c.medio_pago)}</dd></div>
                <div><dt>Seguro</dt><dd>{nombreSeguro(c.seguro)}</dd></div>
                {c.terminos_pago === 'anticipo_y_saldo' && c.anticipo_vence && <div><dt>Anticipo</dt><dd>Se paga {textoPlazoAnticipo(c)}{c.anticipo_medio ? ` · ${nombreMedio(c.anticipo_medio)}` : ''}</dd></div>}
                {c.terminos_pago === 'anticipo_y_saldo' && c.saldo_medio && <div><dt>Medio del saldo</dt><dd>{nombreMedio(c.saldo_medio)}</dd></div>}
                {c.terminos_pago === 'carta_credito' && c.lc_banco_emisor && <div><dt>Carta de crédito</dt><dd>
                  {c.lc_plazo === 'dias' ? `A ${c.lc_dias} días` : 'A la vista'} · emite {c.lc_banco_emisor}{c.lc_banco_confirmador ? ` · confirma ${c.lc_banco_confirmador}` : ''}
                  {c.lc_apertura_hasta ? ` · abrir hasta el ${fechaCorta(c.lc_apertura_hasta)}` : ''}</dd></div>}
                {c.documentos_modo && <div><dt>Documentos</dt><dd>{DOCUMENTOS_MODO.find((m) => m.id === c.documentos_modo)?.nombre}</dd></div>}
                {c.nota && <div><dt>Nota</dt><dd>{c.nota}</dd></div>}
              </dl>
              <p className="meta-registro">Actualizado el {formatoHora(c.actualizado_en)}</p>
            </>
          ) : (
            <p className="ayuda">{puedeEditar ? 'Todavía no se anotaron el precio ni las condiciones de pago de este pedido.' : 'Sin condiciones comerciales anotadas.'}</p>
          )}
          {puedeEditar && (
            <details className="ayuda-plegable editar-comercial" open={!c}>
              <summary>{c ? 'Cambiar condiciones' : 'Anotar condiciones'}</summary>
              <FormularioAccion accion={guardarCondiciones.bind(null, pedido)} boton="Guardar condiciones" clase="form-comercial">
                <div className="rejilla rejilla-3">
                  <label>Precio por tonelada<Req />
                    <input name="precio_t" inputMode="decimal" required defaultValue={c ? String(c.precio_t).replace('.', ',') : ''} placeholder="Ej. 395" autoComplete="off" />
                  </label>
                  <label>Moneda
                    <select name="moneda" defaultValue={c?.moneda ?? 'USD'}><option value="USD">USD</option><option value="BOB">Bs</option></select>
                  </label>
                  <label>Tipo de cambio (Bs por USD)
                    <input name="tipo_cambio" inputMode="decimal" defaultValue={c?.tipo_cambio ? String(c.tipo_cambio).replace('.', ',') : ''} placeholder="Vacío = el del día" autoComplete="off" />
                  </label>
                  <label>Términos de pago<Req />
                    <select name="terminos_pago" required defaultValue={c?.terminos_pago ?? 'anticipado'}>
                      {TERMINOS_PAGO.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                    </select>
                  </label>
                  <label>Anticipo (%)
                    <input name="anticipo_pct" inputMode="decimal" defaultValue={c?.terminos_pago === 'anticipo_y_saldo' ? String(c.anticipo_pct ?? '') : ''} placeholder="Solo con anticipo y saldo" autoComplete="off" />
                  </label>
                  <label>¿Cuándo paga el saldo?
                    <select name="saldo_vence" defaultValue={c?.saldo_vence ?? ''}>
                      <option value="">Según los días (como antes)</option>
                      {SALDO_VENCE.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
                    </select>
                  </label>
                  <label>Saldo a (días)
                    <input name="saldo_dias" inputMode="numeric" defaultValue={c?.saldo_dias != null ? String(c.saldo_dias) : ''} placeholder="Con «A días» o «Según los días»" autoComplete="off" />
                  </label>
                  <label>Días desde
                    <select name="saldo_desde" defaultValue={c?.saldo_desde ?? ''}>
                      <option value="">Sin indicar</option>
                      {SALDO_DESDE.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                  </label>
                  <label>Fecha fija del saldo
                    <input name="saldo_fecha" type="date" defaultValue={c?.saldo_fecha ?? ''} />
                  </label>
                  <label>Anticipo: hasta cuándo
                    <select name="anticipo_vence" defaultValue={c?.anticipo_vence ?? ''}>
                      <option value="">Sin indicar (como antes)</option>
                      {ANTICIPO_VENCE.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
                    </select>
                  </label>
                  <label>Plazo del anticipo (días hábiles)
                    <input name="anticipo_plazo_dias" inputMode="numeric" defaultValue={c?.anticipo_plazo_dias != null ? String(c.anticipo_plazo_dias) : ''} placeholder="Con «A días hábiles»" autoComplete="off" />
                  </label>
                  <label>Plazo contado desde
                    <select name="anticipo_desde" defaultValue={c?.anticipo_desde ?? 'firma_contrato'}>
                      {ANTICIPO_DESDE.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                  </label>
                  <label>Anticipo hasta el (fecha fija)
                    <input name="anticipo_fecha" type="date" defaultValue={c?.anticipo_fecha ?? ''} />
                  </label>
                  <label>Medio del anticipo
                    <select name="anticipo_medio" defaultValue={c?.anticipo_medio ?? ''}>
                      <option value="">Igual al medio de pago</option>
                      {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                  <label>Medio del saldo
                    <select name="saldo_medio" defaultValue={c?.saldo_medio ?? ''}>
                      <option value="">Igual al medio de pago</option>
                      {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                  <label>Carta de crédito: plazo
                    <select name="lc_plazo" defaultValue={c?.lc_plazo ?? ''}>
                      <option value="">Solo con carta de crédito</option>
                      {LC_PLAZO.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
                    </select>
                  </label>
                  <label>Carta de crédito: días
                    <input name="lc_dias" inputMode="numeric" defaultValue={c?.lc_dias != null ? String(c.lc_dias) : ''} placeholder="Con «A días»" autoComplete="off" />
                  </label>
                  <label>Banco emisor
                    <input name="lc_banco_emisor" maxLength={120} defaultValue={c?.lc_banco_emisor ?? ''} placeholder="Solo con carta de crédito" autoComplete="off" />
                  </label>
                  <label>Banco confirmador
                    <input name="lc_banco_confirmador" maxLength={120} defaultValue={c?.lc_banco_confirmador ?? ''} placeholder="Opcional" autoComplete="off" />
                  </label>
                  <label>Abrir la carta hasta el
                    <input name="lc_apertura_hasta" type="date" defaultValue={c?.lc_apertura_hasta ?? ''} />
                  </label>
                  <label>Cómo recibe los documentos
                    <select name="documentos_modo" defaultValue={c?.documentos_modo ?? ''}>
                      <option value="">Sin indicar</option>
                      {DOCUMENTOS_MODO.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                  <label>Medio de pago<Req />
                    <select name="medio_pago" required defaultValue={c?.medio_pago ?? 'transferencia'}>
                      {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                  <label>Seguro
                    <select name="seguro" defaultValue={c?.seguro ?? 'comprador'}>
                      {SEGUROS.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}
                    </select>
                  </label>
                  <label>Tolerancia de cantidad (± %)
                    <input name="tolerancia_pct" inputMode="decimal" defaultValue={c?.tolerancia_pct != null ? String(c.tolerancia_pct).replace('.', ',') : ''} placeholder="Ej. 5" autoComplete="off" />
                  </label>
                </div>
                <label>Nota (no sale en documentos)
                  <input name="nota" maxLength={500} defaultValue={c?.nota ?? ''} placeholder="Ej. precio acordado por teléfono con el gerente del cliente" />
                </label>
                {c && <p className="ayuda">Cada cambio guarda el valor anterior en el historial.</p>}
              </FormularioAccion>
            </details>
          )}
        </div>

        <div className="bloque-comercial bloque-documentos">
          <div className="cabecera-comercial">
            <h2>Documentos</h2>
            {puedeEditar && <SubirDocumentoComercial pedido={pedido} registrar={registrarDocumentoComercial} />}
          </div>
          {vigentes.length === 0 && <p className="ayuda">Sin documentos. Suba la proforma aprobada, el contrato, la orden de compra o la aceptación del cliente.</p>}
          <ul className="lista-documentos-comerciales">
            {vigentes.map((d) => (
              <li key={d.id}>
                <a href={`/pedidos/documento/${d.id}`} target="_blank" rel="noopener noreferrer">
                  <strong>{nombreTipoDocumento(d.tipo)}{d.descripcion ? ` · ${d.descripcion}` : ''}</strong>
                  <small>{d.mime === 'application/pdf' ? 'PDF' : 'Foto'} · {tamanoArchivo(d.bytes)} · {formatoHora(d.subido_en)}{d.subido_por && nombre.get(d.subido_por) ? ` · ${nombre.get(d.subido_por)}` : ''}</small>
                  <small className="huella" title={`SHA-256 ${d.sha256}`}>Huella {d.sha256.slice(0, 12)}…</small>
                </a>
                {puedeEditar && (
                  <details className="anular-documento">
                    <summary>Anular</summary>
                    <FormularioAccion accion={anularDocumentoComercial.bind(null, pedido, d.id)} boton="Anular documento" claseBoton="boton peligro" confirmar="El documento queda anulado en el historial. ¿Continuar?">
                      <label>Motivo<Req /><input name="motivo" required maxLength={300} placeholder="Ej. se subió la orden equivocada" /></label>
                    </FormularioAccion>
                  </details>
                )}
              </li>
            ))}
          </ul>
          {anulados.length > 0 && (
            <details className="historial-prioridad">
              <summary>Anulados ({anulados.length})</summary>
              <ul>
                {anulados.map((d) => (
                  <li key={d.id}>
                    <span>{nombreTipoDocumento(d.tipo)}{d.descripcion ? ` · ${d.descripcion}` : ''}</span>
                    <span>{d.anulado_en ? formatoHora(d.anulado_en) : ''}</span>
                    <span>{d.motivo_anulacion ?? ''}</span>
                  </li>
                ))}
              </ul>
            </details>
          )}
          <p className="ayuda nota-privada">Logística y almacén no ven esta sección ni el precio.</p>
        </div>
      </div>
    </section>
  );
}
