import Link from 'next/link';
import { notFound } from 'next/navigation';
import FormularioAccion from '@/componentes/FormularioAccion';
import SubirDocumentoComercial from '@/componentes/SubirDocumentoComercial';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombresComerciales } from '@/lib/pedidosServidor';
import { formatoHora } from '@/lib/tipos';
import { formatoFecha, formatoToneladas } from '@/lib/pedidos';
import { dinero, nombreMedio, nombreSeguro, nombreTipoDocumento, tamanoArchivo, textoPago, TIPOS_DOCUMENTO_COMERCIAL, type DocumentoComercial } from '@/lib/comercial';
import { codigoCotizacion, ESTADOS_COTIZACION, estadoVisible, hoyLaPaz, MOTIVOS_PERDIDA, precioNeto, type Cotizacion, type Descuento } from '@/lib/cotizaciones';
import {
  aprobarCotizacion, autorizarCotizacion, emitirCotizacion, generarPedidoCotizacion, nuevaVersionCotizacion, perderCotizacion, registrarDocumentoCotizacion,
} from '../acciones';

export const dynamic = 'force-dynamic';

const TIPOS_CONSTANCIA = TIPOS_DOCUMENTO_COMERCIAL.filter((t) => ['aceptacion', 'proforma', 'contrato', 'orden_compra', 'otro'].includes(t.id));

/** Ficha de una cotización: datos fijos, precio neto, documentos, versiones y las acciones de su estado. */
export default async function PaginaCotizacion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data }, { data: desc }, { data: docs }, { data: permisos }, comerciales] = await Promise.all([
    supabase.from('cotizaciones').select('*, cliente:clientes(razon_social), producto:productos(nombre, partida_arancelaria), lugar:ubicaciones(nombre)').eq('id', id).maybeSingle(),
    supabase.from('cotizacion_descuentos').select('concepto, tipo, valor').eq('cotizacion_id', id).order('orden'),
    supabase.from('documentos_comerciales').select('id, tipo, descripcion, sha256, bytes, mime, subido_en, subido_por, anulado_en, motivo_anulacion')
      .eq('cotizacion_id', id).order('subido_en', { ascending: false }),
    consultarPermisos(supabase),
    nombresComerciales(),
  ]);
  const c = data as (Cotizacion & { cliente: { razon_social: string } | null; producto: { nombre: string; partida_arancelaria: string | null } | null; lugar: { nombre: string } | null }) | null;
  if (!c) notFound();
  const { data: versiones } = c.numero != null
    ? await supabase.from('cotizaciones').select('id, version, estado, emitida_en, creado_en').eq('anio', c.anio!).eq('numero', c.numero).order('version')
    : { data: [] };
  const fichaId = (c as Cotizacion & { ficha_id?: string | null }).ficha_id;
  const consultaFicha = supabase.from('fichas_especificacion').select('codigo, version');
  const { data: ficha } = fichaId ? await consultaFicha.eq('id', fichaId).maybeSingle() : await consultaFicha.eq('producto_id', c.producto_id).eq('vigente', true).maybeSingle();

  const hoy = hoyLaPaz();
  const e = estadoVisible(c, hoy);
  const descuentos = ((desc ?? []) as Descuento[]).map((x) => ({ ...x, valor: Number(x.valor) }));
  const base = Number(c.precio_base);
  const neto = precioNeto(base, descuentos);
  const ton = Number(c.toneladas);
  const total = neto * ton;
  const pago = textoPago(c);
  const tol = c.tolerancia_pct != null ? Number(c.tolerancia_pct) : null;
  const codigo = codigoCotizacion(c, false);
  const documentos = ((docs ?? []) as DocumentoComercial[]).filter((d) => !d.anulado_en);
  const puede = permisos.cargaPedidos; // la base de datos confirma que sea el comercial del cliente o el administrador
  const tieneConstancia = documentos.some((d) => ['aceptacion', 'proforma', 'contrato'].includes(d.tipo));
  const tieneSiguiente = (versiones ?? []).some((v: { version: number }) => v.version > c.version);

  return (
    <div className="pagina-cotizacion">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>{codigo ? `Proforma ${codigo}` : 'Cotización en borrador'}{c.version > 1 && <span className="version-cot"> v{c.version}</span>}
            {' '}<span className={`etiqueta cot-${e}`}>{ESTADOS_COTIZACION[e]}</span></h1>
          <p className="ayuda">{c.cliente?.razon_social} · {c.producto?.nombre} · {formatoToneladas(ton)}{c.contacto ? ` · Contacto: ${c.contacto}` : ''}</p>
        </div>
        <div className="botones">
          {e === 'borrador' && puede && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/editar`}>Editar borrador</Link>}
          <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/proforma`}>{c.emitida_en ? 'Proforma (PDF)' : 'Vista previa de la proforma'}</Link>
          {['enviada', 'aprobada'].includes(e) && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/contrato`}>Contrato (PDF)</Link>}
          {c.pedido_id && <Link className="boton" href={`/pedidos/${c.pedido_id}`}>Ver pedido</Link>}
        </div>
      </div>

      {e === 'reemplazada' && (
        <p className="aviso-cotizacion">Esta versión fue reemplazada. {(versiones ?? []).length > 0 && <Link href={`/pedidos/cotizaciones/${(versiones as { id: string }[]).at(-1)!.id}`}>Ver la versión vigente</Link>}</p>
      )}
      {e === 'pendiente_aprobacion' && (
        <p className="aviso-cotizacion">El precio neto ({dinero(neto, c.moneda, 2)}) queda bajo el piso ({c.precio_piso != null ? dinero(Number(c.precio_piso), 'USD', 2) : '—'}). Gerencia o el administrador deben autorizarla antes de enviarla al cliente.</p>
      )}
      {c.nota_autorizacion && <p className="aviso-cotizacion">{c.autorizada_en ? 'Autorizada' : 'Devuelta'} por gerencia: {c.nota_autorizacion}</p>}

      <div className="rejilla-cotizacion">
        <div className="columna-cotizacion">
          <section className="tarjeta seccion-comercial">
            <div className="cifras-comercial">
              <div><span>Precio neto</span><strong>{dinero(neto, c.moneda, 2)}</strong><small>Por tonelada{descuentos.length ? ` · base ${dinero(base, c.moneda, 2)}` : ''}</small></div>
              <div><span>Total de la oferta</span><strong>{dinero(total, c.moneda)}</strong>
                <small>{c.moneda === 'USD' && c.tipo_cambio ? `${dinero(total * Number(c.tipo_cambio), 'BOB')} a ${Number(c.tipo_cambio).toLocaleString('es-BO', { minimumFractionDigits: 2 })}` : formatoToneladas(ton)}</small></div>
              <div><span>Forma de pago</span><strong>{pago.principal}</strong><small>{pago.detalle ?? nombreMedio(c.medio_pago)}</small></div>
              <div><span>Tolerancia</span><strong>{tol != null ? `± ${tol.toLocaleString('es-BO')} %` : 'Sin indicar'}</strong>
                <small>{tol != null ? `${formatoToneladas(ton * (1 - tol / 100))} a ${formatoToneladas(ton * (1 + tol / 100))}` : 'Cantidad exacta'}</small></div>
            </div>
            {descuentos.length > 0 && (
              <dl className="desglose-precio en-ficha">
                <div><dt>Precio base</dt><dd>{dinero(base, c.moneda, 2)} /t</dd></div>
                {descuentos.map((x, i) => <div key={i} className="linea-descuento"><dt>{x.concepto}</dt><dd>− {x.tipo === 'pct' ? `${x.valor.toLocaleString('es-BO')} %` : `${dinero(x.valor, c.moneda, 2)} /t`}</dd></div>)}
                <div className="linea-neto"><dt>Precio neto</dt><dd>{dinero(neto, c.moneda, 2)} /t</dd></div>
              </dl>
            )}
            <dl className="lista-datos datos-comercial">
              <div><dt>Producto</dt><dd>{c.producto?.nombre}{c.presentacion ? ` · ${c.presentacion}` : ''}{c.producto?.partida_arancelaria ? ` · NANDINA ${c.producto.partida_arancelaria}` : ''}</dd></div>
              <div><dt>Entrega</dt><dd>{c.incoterm} {c.lugar?.nombre} · {c.despacho_desde ? `${formatoFecha(c.despacho_desde)} al ` : 'hasta el '}{formatoFecha(c.despacho_hasta)}</dd></div>
              <div><dt>Medio de pago</dt><dd>{nombreMedio(c.medio_pago)}</dd></div>
              <div><dt>Seguro</dt><dd>{nombreSeguro(c.seguro)}</dd></div>
              <div><dt>Recargo por retraso</dt><dd>{c.recargo_pct_semana != null ? `${Number(c.recargo_pct_semana).toLocaleString('es-BO')} % por semana, tope ${Number(c.recargo_tope_pct ?? 0).toLocaleString('es-BO')} %` : '—'}</dd></div>
              <div><dt>Validez</dt><dd>{c.vence_el ? `Vence el ${formatoFecha(c.vence_el)}` : `${c.validez_dias} ${c.validez_dias === 1 ? 'día hábil' : 'días hábiles'} desde que se emita`}</dd></div>
              <div><dt>Comercial</dt><dd>{c.comercial_id ? comerciales.get(c.comercial_id) ?? '—' : '—'}</dd></div>
              {c.proximo_seguimiento && <div><dt>Próximo seguimiento</dt><dd>{formatoHora(c.proximo_seguimiento)}</dd></div>}
              {c.nota_interna && <div><dt>Nota interna</dt><dd>{c.nota_interna}</dd></div>}
              {c.emitida_en && <div><dt>Emitida</dt><dd>{formatoHora(c.emitida_en)}</dd></div>}
              {c.aprobada_en && <div><dt>Aprobada</dt><dd>{formatoHora(c.aprobada_en)} · {c.aprobacion_tipo === 'telefono' ? `por teléfono: ${c.aprobacion_nota}` : 'con constancia'}</dd></div>}
              {c.perdida_motivo && <div><dt>Perdida</dt><dd>{MOTIVOS_PERDIDA.find((m) => m.id === c.perdida_motivo)?.nombre}{c.perdida_detalle ? ` · ${c.perdida_detalle}` : ''}</dd></div>}
            </dl>
          </section>

          <section className="tarjeta bloque-documentos" id="documentos">
            <div className="cabecera-comercial">
              <h2>Documentos</h2>
              {puede && ['borrador', 'pendiente_aprobacion', 'enviada', 'vencida', 'aprobada'].includes(e) && (
                <SubirDocumentoComercial pedido={id} carpeta={`cotizaciones/${id}`} tipos={TIPOS_CONSTANCIA} registrar={registrarDocumentoCotizacion} />
              )}
            </div>
            {ficha ? <p className="ayuda">Ficha técnica {(ficha as { codigo: string }).codigo} v{(ficha as { version: number }).version} (va como anexo de la proforma).</p>
              : <p className="ayuda">El producto no tiene ficha técnica: la proforma sale sin anexo.</p>}
            {e === 'aprobada' && !documentos.some((d) => d.tipo === 'contrato') && (
              <p className="ayuda">Falta el contrato firmado: <Link href={`/pedidos/cotizaciones/${id}/contrato`}>genérelo</Link>, hágalo firmar y súbalo aquí como «Contrato».</p>
            )}
            {documentos.length === 0 && <p className="ayuda">Sin documentos. Suba aquí la constancia del cliente: proforma firmada, correo o captura de WhatsApp.</p>}
            <ul className="lista-documentos-comerciales">
              {documentos.map((d) => (
                <li key={d.id}>
                  <a href={`/pedidos/documento/${d.id}`} target="_blank" rel="noopener noreferrer">
                    <strong>{nombreTipoDocumento(d.tipo)}{d.descripcion ? ` · ${d.descripcion}` : ''}</strong>
                    <small>{d.mime === 'application/pdf' ? 'PDF' : 'Foto'} · {tamanoArchivo(d.bytes)} · {formatoHora(d.subido_en)}</small>
                    <small className="huella" title={`SHA-256 ${d.sha256}`}>Huella {d.sha256.slice(0, 12)}…</small>
                  </a>
                </li>
              ))}
            </ul>
          </section>
        </div>

        <aside className="columna-acciones-cot">
          {puede && e === 'borrador' && (
            <section className="tarjeta acciones-cot">
              <h2>Emitir</h2>
              <p className="ayuda">Recibe su número, congela el tipo de cambio del día y empieza a correr la validez. Si el precio queda bajo el piso, pasa a gerencia.</p>
              <FormularioAccion accion={emitirCotizacion.bind(null, id)} boton="Emitir proforma" confirmar="Al emitir, los datos quedan fijos. ¿Emitir?">{null}</FormularioAccion>
            </section>
          )}
          {e === 'pendiente_aprobacion' && permisos.autorizaPrecios && (
            <section className="tarjeta acciones-cot">
              <h2>Autorizar precio</h2>
              <FormularioAccion accion={autorizarCotizacion.bind(null, id, true)} boton="Autorizar y emitir">
                <label>Nota (opcional)<input name="nota" maxLength={300} placeholder="Ej. cliente de volumen; se acepta por esta vez" /></label>
              </FormularioAccion>
              <details className="ayuda-plegable">
                <summary>Devolver al comercial</summary>
                <FormularioAccion accion={autorizarCotizacion.bind(null, id, false)} boton="Devolver" claseBoton="boton secundario">
                  <label>Motivo<Req /><input name="nota" required maxLength={300} placeholder="Ej. subir a USD 380" /></label>
                </FormularioAccion>
              </details>
            </section>
          )}
          {e === 'pendiente_aprobacion' && !permisos.autorizaPrecios && (
            <section className="tarjeta acciones-cot"><h2>Espera a gerencia</h2><p className="ayuda">Gerencia o el administrador deben autorizar el precio. Mientras tanto no tiene número.</p></section>
          )}
          {puede && e === 'enviada' && (
            <section className="tarjeta acciones-cot">
              <h2>El cliente aprobó</h2>
              <p className="ayuda">Vence el {formatoFecha(c.vence_el)}. Para aprobarla hace falta una constancia.</p>
              <FormularioAccion accion={aprobarCotizacion.bind(null, id)} boton="Marcar aprobada">
                <fieldset className="opciones-constancia">
                  <legend>Constancia<Req /></legend>
                  <label className="opcion-radio"><input type="radio" name="tipo" value="documento" defaultChecked={tieneConstancia} required />
                    Documento subido {tieneConstancia ? '(ya está en Documentos)' : '(súbalo primero en Documentos)'}</label>
                  <label className="opcion-radio"><input type="radio" name="tipo" value="telefono" defaultChecked={!tieneConstancia} />Aprobó por teléfono</label>
                </fieldset>
                <label>Quién aprobó, cuándo y por qué medio
                  <input name="nota" maxLength={300} placeholder="Ej. Juana Quispe por teléfono el 05/12 a las 10:30" />
                </label>
              </FormularioAccion>
            </section>
          )}
          {puede && e === 'aprobada' && !c.pedido_id && (
            <section className="tarjeta acciones-cot acciones-destacadas">
              <h2>Generar el pedido</h2>
              <p className="ayuda">Crea el pedido con el cliente, producto, toneladas, entrega y precio neto de esta proforma, y le pasa los documentos.</p>
              <FormularioAccion accion={generarPedidoCotizacion.bind(null, id)} boton="+ Generar pedido" confirmar="Se crea el pedido con estos datos. ¿Continuar?">{null}</FormularioAccion>
            </section>
          )}
          {puede && ['enviada', 'vencida', 'perdida'].includes(e) && !tieneSiguiente && (
            <section className="tarjeta acciones-cot">
              <h2>Nueva versión</h2>
              <p className="ayuda">Copia esta proforma como borrador con el mismo número{e === 'vencida' ? ', para reactivarla con la fecha y el tipo de cambio de hoy' : ''}. Al emitirla, esta queda reemplazada.</p>
              <FormularioAccion accion={nuevaVersionCotizacion.bind(null, id)} boton={`Crear versión ${c.version + 1}`} claseBoton="boton secundario">{null}</FormularioAccion>
            </section>
          )}
          {puede && ['borrador', 'pendiente_aprobacion', 'enviada', 'vencida'].includes(e) && (
            <details className="tarjeta acciones-cot ayuda-plegable">
              <summary>Marcar perdida</summary>
              <FormularioAccion accion={perderCotizacion.bind(null, id)} boton="Marcar perdida" claseBoton="boton peligro">
                <label>Motivo<Req />
                  <select name="motivo" required defaultValue={e === 'vencida' ? 'vencida' : ''}>
                    <option value="">Elija…</option>
                    {MOTIVOS_PERDIDA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                  </select>
                </label>
                <label>Detalle<input name="detalle" maxLength={300} placeholder="Ej. competidor a USD 415" /></label>
              </FormularioAccion>
            </details>
          )}
          {(versiones ?? []).length > 1 && (
            <section className="tarjeta acciones-cot">
              <h2>Versiones</h2>
              <ul className="lista-versiones">
                {(versiones as { id: string; version: number; estado: Cotizacion['estado']; emitida_en: string | null; creado_en: string }[]).map((v) => (
                  <li key={v.id} className={v.id === id ? 'actual' : undefined}>
                    <Link href={`/pedidos/cotizaciones/${v.id}`}>v{v.version}</Link>
                    <span className={`etiqueta cot-${estadoVisible({ estado: v.estado, vence_el: v.id === id ? c.vence_el : null }, hoy)}`}>{ESTADOS_COTIZACION[v.estado]}</span>
                    <small>{formatoHora(v.emitida_en ?? v.creado_en)}</small>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </aside>
      </div>
    </div>
  );
}
