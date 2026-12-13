import FormularioAccion from '@/componentes/FormularioAccion';
import { ESTADO_TEXTO, INTENCION_TEXTO, MOTIVOS_PERDIDA, estaAbierta, plazosSolicitud, type Solicitud } from '@/lib/atencionComercial';
import { cotizarDesdeWhatsapp } from './acciones';
import { solicitudCerrar, solicitudNueva, solicitudPasar, solicitudPedirDato, solicitudPrecioEnviado } from './accionesAtencion';

type Miembro = { id: string; nombre: string; ausente?: boolean };
type Cotizacion = { id: string; codigo: string };

/**
 * B2 · Panel «Solicitudes» de la conversación: abiertas y cerradas, con estado, plazos y quién la atiende.
 * Si la atiende otra persona, avisa «La atiende X» y ofrece «Tomarla» (con la versión: una sola persona activa).
 */
export default function PanelSolicitudes({
  conversacion, solicitudes, yo, equipo, cotizaciones, manana,
}: {
  conversacion: string;
  solicitudes: Solicitud[];
  yo: string;
  equipo: Miembro[];
  cotizaciones: Cotizacion[];
  /** Fecha mínima para postergar (AAAA-MM-DD, mañana en La Paz). */
  manana: string;
}) {
  const nombre = (id: string | null) => (id ? equipo.find((m) => m.id === id)?.nombre ?? 'otra persona' : 'nadie');
  const abiertas = solicitudes.filter((s) => estaAbierta(s.estado));
  const cerradas = solicitudes.filter((s) => !estaAbierta(s.estado));
  const ajena = abiertas.find((s) => s.responsable_id && s.responsable_id !== yo);
  return (
    <section className="ac-solicitudes" aria-label="Solicitudes">
      <details open={abiertas.length > 0}>
        <summary>
          <strong>Solicitudes</strong>
          <span>{abiertas.length ? `${abiertas.length} abierta${abiertas.length === 1 ? '' : 's'}` : 'Ninguna abierta'}{cerradas.length ? ` · ${cerradas.length} cerrada${cerradas.length === 1 ? '' : 's'}` : ''}</span>
        </summary>
        {ajena && (
          <div className="ac-atiende" role="status">
            <span><strong>La atiende {nombre(ajena.responsable_id).split(' ')[0]}.</strong> Si va a responder usted, tómela primero: así queda una sola persona a cargo.</span>
            <FormularioAccion accion={solicitudPasar} boton="Tomarla" clase="ac-form-linea">
              <input type="hidden" name="solicitud" value={ajena.id} />
              <input type="hidden" name="version" value={ajena.version} />
              <input type="hidden" name="usuario" value="yo" />
            </FormularioAccion>
          </div>
        )}
        {abiertas.map((s) => (
          <article key={s.id} className={`ac-solicitud ${s.estado}`}>
            <header>
              <strong>{INTENCION_TEXTO[s.intencion]}{s.datos?.producto ? ` · ${s.datos.producto}` : ''}</strong>
              <span className={`ac-estado ${s.estado}`}>{ESTADO_TEXTO[s.estado]}</span>
            </header>
            <p className="ac-solicitud-linea">
              {[`Atiende ${nombre(s.responsable_id)}`, ...plazosSolicitud(s), s.insistencias ? `insistió ${s.insistencias} ${s.insistencias === 1 ? 'vez' : 'veces'}` : null].filter(Boolean).join(' · ')}
            </p>
            {s.estado === 'esperando_dato' && s.dato_pedido && <p className="wa-ayuda">Se pidió: {s.dato_pedido}. El plazo sigue cuando el cliente responda.</p>}
            <div className="ac-botones">
              {s.intencion === 'precio' && (
                <details className="ac-accion">
                  <summary className="boton">Precio enviado</summary>
                  <FormularioAccion accion={solicitudPrecioEnviado} boton="Confirmar precio enviado" clase="ac-form" cancelar>
                    <input type="hidden" name="solicitud" value={s.id} />
                    <label>Cotización enviada
                      <select name="cotizacion" defaultValue="">
                        <option value="">Sin cotización (precio por mensaje)</option>
                        {cotizaciones.map((c) => <option key={c.id} value={c.id}>{c.codigo}</option>)}
                      </select>
                    </label>
                    <label>Nota<input name="nota" maxLength={300} placeholder="Opcional" /></label>
                  </FormularioAccion>
                </details>
              )}
              {s.intencion === 'precio' && (
                <FormularioAccion accion={cotizarDesdeWhatsapp} boton="Cotizar" claseBoton="boton secundario" clase="ac-form-boton">
                  <input type="hidden" name="conversacion" value={conversacion} />
                </FormularioAccion>
              )}
              {s.estado === 'abierta' && (
                <details className="ac-accion">
                  <summary className="boton secundario">Pedir dato</summary>
                  <FormularioAccion accion={solicitudPedirDato} boton="Guardar y pausar el plazo" clase="ac-form" cancelar>
                    <input type="hidden" name="solicitud" value={s.id} />
                    <label>Qué dato le pidió al cliente<input name="dato" maxLength={300} placeholder="Ej.: destino y toneladas" /></label>
                    <p className="wa-ayuda">El plazo del precio se pausa y sigue cuando el cliente vuelva a escribir. Escríbale el pedido por WhatsApp como siempre.</p>
                  </FormularioAccion>
                </details>
              )}
              <details className="ac-accion">
                <summary className="boton secundario">Postergar</summary>
                <FormularioAccion accion={solicitudCerrar} boton="Postergar" clase="ac-form" cancelar>
                  <input type="hidden" name="solicitud" value={s.id} />
                  <input type="hidden" name="estado" value="postergada" />
                  <label>Retomar el<input type="date" name="fecha" min={manana} /></label>
                  <label>Motivo<input name="motivo" maxLength={300} placeholder="Ej.: compra en febrero" /></label>
                </FormularioAccion>
              </details>
              <details className="ac-accion">
                <summary className="boton secundario">Perdida</summary>
                <FormularioAccion accion={solicitudCerrar} boton="Cerrar como perdida" clase="ac-form" cancelar>
                  <input type="hidden" name="solicitud" value={s.id} />
                  <input type="hidden" name="estado" value="perdida" />
                  <label>Motivo
                    <select name="motivo" defaultValue="">
                      <option value="" disabled>Elegir…</option>
                      {MOTIVOS_PERDIDA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                  <label>Detalle (obligatorio si es «Otro»)<input name="nota" maxLength={500} /></label>
                </FormularioAccion>
              </details>
              <details className="ac-accion">
                <summary className="boton secundario">Pasar a suplente</summary>
                <FormularioAccion accion={solicitudPasar} boton="Pasar" clase="ac-form" cancelar>
                  <input type="hidden" name="solicitud" value={s.id} />
                  <input type="hidden" name="version" value={s.version} />
                  <label>A quién
                    <select name="usuario" defaultValue="">
                      <option value="" disabled>Elegir…</option>
                      {equipo.filter((m) => m.id !== s.responsable_id).map((m) => <option key={m.id} value={m.id}>{m.nombre}{m.ausente ? ' (ausente)' : ''}</option>)}
                    </select>
                  </label>
                  <p className="wa-ayuda">La conversación pasa con la solicitud. El plazo no se reinicia.</p>
                </FormularioAccion>
              </details>
              <details className="ac-accion">
                <summary className="boton-texto">Otro cierre</summary>
                <FormularioAccion accion={solicitudCerrar} boton="Cerrar" clase="ac-form" cancelar>
                  <input type="hidden" name="solicitud" value={s.id} />
                  <fieldset className="ac-opciones">
                    <legend>Cómo se cierra</legend>
                    <label><input type="radio" name="estado" value="pedido" defaultChecked /> El cliente hizo el pedido</label>
                    <label><input type="radio" name="estado" value="descartada" /> Descartada (no era una consulta comercial)</label>
                  </fieldset>
                  <label>Nota (obligatoria si se descarta)<input name="nota" maxLength={500} /></label>
                </FormularioAccion>
              </details>
            </div>
          </article>
        ))}
        <details className="ac-accion ac-nueva">
          <summary className="boton secundario">Nueva solicitud</summary>
          <FormularioAccion accion={solicitudNueva} boton="Crear solicitud" clase="ac-form" cancelar>
            <input type="hidden" name="conversacion" value={conversacion} />
            <fieldset className="ac-opciones">
              <legend>Qué pide el cliente</legend>
              <label><input type="radio" name="intencion" value="precio" defaultChecked /> Precio</label>
              <label><input type="radio" name="intencion" value="pedido" /> Pedido</label>
              <label><input type="radio" name="intencion" value="informacion" /> Información</label>
            </fieldset>
            <label>Nota<input name="nota" maxLength={300} placeholder="Opcional" /></label>
            <p className="wa-ayuda">Si la conversación espera respuesta, el plazo cuenta desde el mensaje del cliente.</p>
          </FormularioAccion>
        </details>
        {cerradas.length > 0 && (
          <ul className="ac-cerradas">
            {cerradas.map((s) => (
              <li key={s.id}>
                <strong>{INTENCION_TEXTO[s.intencion]}{s.datos?.producto ? ` · ${s.datos.producto}` : ''}</strong>
                <span className={`ac-estado ${s.estado}`}>{ESTADO_TEXTO[s.estado]}</span>
                <small>
                  {[s.motivo_cierre && s.motivo_cierre !== 'pedido' ? (MOTIVOS_PERDIDA.find((m) => m.id === s.motivo_cierre)?.nombre ?? s.motivo_cierre) : null,
                    s.nota_cierre, s.fecha_postergada ? `retomar el ${s.fecha_postergada.split('-').reverse().join('/')}` : null,
                    `atendió ${nombre(s.responsable_id)}`].filter(Boolean).join(' · ')}
                </small>
                {s.estado === 'postergada' && (
                  <details className="ac-accion">
                    <summary className="boton-texto">Cerrar</summary>
                    <FormularioAccion accion={solicitudCerrar} boton="Cerrar como perdida" clase="ac-form" cancelar>
                      <input type="hidden" name="solicitud" value={s.id} />
                      <input type="hidden" name="estado" value="perdida" />
                      <label>Motivo
                        <select name="motivo" defaultValue="">
                          <option value="" disabled>Elegir…</option>
                          {MOTIVOS_PERDIDA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                        </select>
                      </label>
                      <label>Detalle (obligatorio si es «Otro»)<input name="nota" maxLength={500} /></label>
                    </FormularioAccion>
                  </details>
                )}
              </li>
            ))}
          </ul>
        )}
      </details>
    </section>
  );
}
