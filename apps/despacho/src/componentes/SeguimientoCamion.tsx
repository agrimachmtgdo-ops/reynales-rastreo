import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { anularContacto, asignarSeguimiento, cambiarSeguimientoManual, registrarContacto } from '@/app/(panel)/misiones/acciones';
import {
  FUENTES_CONTACTO, HORAS_VERIFICACION, nombreOpcion, pideAtencion, RESULTADOS_CONTACTO, SITUACION, type ContactoCamion, type SeguimientoCamion as Datos,
} from '@/lib/seguimiento';
import { fechaHoraBolivia } from '@/lib/programa';

const Verificacion = ({ porDefecto = 4 }: { porDefecto?: number }) => (
  <label>Volver a verificar en<Req />
    <select name="verificar_h" defaultValue={String(porDefecto)}>
      {HORAS_VERIFICACION.map((h) => <option key={h} value={h}>{h === 1 ? '1 hora' : `${h} horas`}</option>)}
    </select>
  </label>
);

/**
 * Seguimiento de un camión en viaje (F0-B): su situación, las cuatro horas que importan (posición, teléfono, contacto
 * humano y etapa), quién lo atiende y los contactos registrados. Un contacto no cambia la señal GPS.
 */
export default function SeguimientoCamion({
  datos, contactos, responsables, misionId, horasVerificacion, puedeEditar, esAdmin,
}: {
  datos: Datos;
  contactos: ContactoCamion[];
  responsables: { id: string; nombre: string }[];
  misionId: string;
  /** Horas propuestas para la próxima verificación (configuración). */
  horasVerificacion: number;
  puedeEditar: boolean;
  esAdmin: boolean;
}) {
  const id = datos.asignacion_id;
  const atender = pideAtencion(datos);
  const manual = datos.situacion === 'manual';
  const horas = (HORAS_VERIFICACION as readonly number[]).includes(horasVerificacion) ? horasVerificacion : 4;
  return (
    <section className={`seguimiento-camion${atender ? ' atender' : ''}`} id={`seguimiento-${id}`} aria-label="Seguimiento del camión">
      <div className="seguimiento-cabecera">
        <h4>Seguimiento</h4>
        <span className={`seguimiento-estado ${datos.situacion}`}>{SITUACION[datos.situacion].texto}</span>
        {datos.escalado && <span className="seguimiento-estado escalado">Avisado a gerencia</span>}
      </div>
      {datos.situacion !== 'en_linea' && (
        <p className="ayuda">{SITUACION[datos.situacion].ayuda}{manual && datos.manual_motivo ? ` Motivo: ${datos.manual_motivo}.` : ''}</p>
      )}
      <dl className="seguimiento-horas">
        <div><dt>Última posición GPS</dt><dd>{datos.ultima_posicion ? fechaHoraBolivia(datos.ultima_posicion) : 'Nunca'}</dd></div>
        <div><dt>Última comunicación del teléfono</dt><dd>{datos.ultima_comunicacion ? fechaHoraBolivia(datos.ultima_comunicacion) : 'Nunca'}</dd></div>
        <div><dt>Último contacto con respuesta</dt><dd>{datos.ultimo_contacto ? fechaHoraBolivia(datos.ultimo_contacto) : 'Sin registrar'}</dd></div>
        <div><dt>Último cambio de etapa</dt><dd>{datos.ultima_etapa ? fechaHoraBolivia(datos.ultima_etapa) : 'Sin registrar'}</dd></div>
        <div><dt>Responsable</dt><dd>{datos.responsable ?? 'Sin asignar'}</dd></div>
        <div className={datos.verificacion_vencida ? 'vencida' : undefined}>
          <dt>Próxima verificación</dt>
          <dd>{datos.proxima_verificacion ? `${fechaHoraBolivia(datos.proxima_verificacion)}${datos.verificacion_vencida ? ' · vencida' : ''}` : 'Sin programar'}</dd>
        </div>
      </dl>
      {contactos.length > 0 && (
        <details className="agregar" open={atender || undefined}>
          <summary>Contactos registrados ({contactos.length})</summary>
          <ul className="seguimiento-contactos">
            {contactos.map((c) => (
              <li key={c.id} className={c.anulado_en ? 'anulado' : undefined}>
                <p>
                  <strong>{fechaHoraBolivia(c.contactado_en)} · {nombreOpcion(RESULTADOS_CONTACTO, c.resultado)}</strong>
                  {c.lugar ? ` en ${c.lugar}` : ''}
                </p>
                <p className="ayuda">
                  {[nombreOpcion(FUENTES_CONTACTO, c.fuente), c.con_quien, `registró ${c.registro ?? 'un usuario'} ${fechaHoraBolivia(c.registrado_en)}`].filter(Boolean).join(' · ')}
                </p>
                {c.nota && <p>{c.nota}</p>}
                {c.anulado_en && <p className="ayuda">Anulado por {c.anulo ?? 'un usuario'} {fechaHoraBolivia(c.anulado_en)}: {c.anulado_motivo}</p>}
                {!c.anulado_en && puedeEditar && (c.es_mio || esAdmin) && (
                  <FormularioAccion accion={anularContacto.bind(null, c.id, misionId)} boton="Anular" claseBoton="boton-texto no-imprimir"
                    confirmar={{ titulo: '¿Anular este contacto?', texto: 'Queda en la historia como anulado, con su motivo.', accion: 'Sí, anular', motivo: { etiqueta: '¿Por qué se anula?', minimo: 10 } }}>
                    {null}
                  </FormularioAccion>
                )}
              </li>
            ))}
          </ul>
        </details>
      )}
      {puedeEditar && (
        <div className="seguimiento-acciones no-imprimir">
          <details className="agregar">
            <summary>Registrar un contacto</summary>
            <FormularioAccion accion={registrarContacto.bind(null, id, misionId)} boton="Guardar contacto" cancelar>
              <label>Con quién o cómo<Req />
                <select name="fuente" defaultValue="llamada_chofer">
                  {Object.entries(FUENTES_CONTACTO).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                </select>
              </label>
              <label>Resultado<Req />
                <select name="resultado" defaultValue="" required>
                  <option value="" disabled>Elija el resultado</option>
                  {Object.entries(RESULTADOS_CONTACTO).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                </select>
              </label>
              <label>Hora del contacto (vacío: ahora)<input type="datetime-local" name="contactado_en" /></label>
              <label>Nombre de la persona<input name="con_quien" maxLength={120} /></label>
              <label>Dónde dice que está<input name="lugar" maxLength={160} placeholder="Ej. Villa Montes" /></label>
              <Verificacion porDefecto={horas} />
              <label>Nota<textarea name="nota" rows={2} maxLength={500} /></label>
            </FormularioAccion>
          </details>
          <details className="agregar">
            <summary>{datos.responsable ? 'Cambiar responsable' : 'Asignar responsable'}</summary>
            <FormularioAccion accion={asignarSeguimiento.bind(null, id, misionId)} boton="Guardar responsable" cancelar>
              <label>Responsable<Req />
                <select name="responsable" defaultValue={datos.responsable_id ?? ''} required>
                  <option value="" disabled>Elija una persona</option>
                  {responsables.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}
                </select>
              </label>
              <Verificacion porDefecto={horas} />
            </FormularioAccion>
          </details>
          {manual ? (
            <FormularioAccion accion={cambiarSeguimientoManual.bind(null, id, misionId, false)} boton="Volver al seguimiento por aplicación" claseBoton="boton secundario boton-chico"
              confirmar="El camión vuelve a avisar si la aplicación no se vincula o pierde la señal. ¿Volver al seguimiento por aplicación?" accionConfirmar="Sí, volver">
              {null}
            </FormularioAccion>
          ) : (
            <details className="agregar">
              <summary>Pasar a seguimiento manual</summary>
              <p className="ayuda">Úselo si el chofer no puede usar la aplicación. Dejan de avisar las alarmas de señal y avisa la próxima verificación.</p>
              <FormularioAccion accion={cambiarSeguimientoManual.bind(null, id, misionId, true)} boton="Pasar a manual" cancelar>
                <label>Motivo<Req /><input name="motivo" required minLength={10} maxLength={300} placeholder="Ej. El teléfono del chofer no es Android" /></label>
                <Verificacion porDefecto={horas} />
              </FormularioAccion>
            </details>
          )}
        </div>
      )}
    </section>
  );
}
