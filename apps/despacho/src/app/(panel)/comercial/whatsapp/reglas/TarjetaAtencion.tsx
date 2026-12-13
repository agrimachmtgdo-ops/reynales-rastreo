import FormularioAccion from '@/componentes/FormularioAccion';
import { aperturaTexto, avisoCelularTitular, duracion, type ReglasAtencion } from '@/lib/atencionComercial';
import { horaLaPaz } from '@/lib/whatsapp';
import { guardarReglasAtencion } from '../accionesAtencion';

export type DatosReglasAtencion = ReglasAtencion & {
  alerta_min: number;
  escalar_min: number;
  turno_hoy: { titular: string | null; respaldo: string | null } | null;
  apertura_hoy: { fecha: string; faltas: string[] | null; revisado_en: string | null; alarma_abierta: boolean } | null;
  apertura_ahora: { faltas: string[] | null } | null;
};

type Persona = { id: string; nombre: string; celulares: number; ultimo_ok?: string | null };

/**
 * B7 · Reglas de atención comercial (wa_guardar_reglas_atencion): plazo de precio, textos automáticos del celular,
 * avisos de la bandeja, números de prueba, respuesta útil, relevo, solicitudes, control de apertura, seguimiento de
 * cotizaciones y aviso único. Muestra el control de apertura de hoy y el estado de los celulares por persona.
 */
export default function TarjetaAtencion({
  r, edita, equipo, personas,
}: {
  r: DatosReglasAtencion;
  edita: boolean;
  equipo: { id: string; nombre: string }[];
  personas: Persona[] | null;
}) {
  const apertura = aperturaTexto(r.apertura_hoy, r.apertura_ahora);
  const titular = r.turno_hoy?.titular ?? null;
  const avisoTitular = avisoCelularTitular(personas, titular);
  const nombre = (id: string | null) => (id ? equipo.find((m) => m.id === id)?.nombre ?? '—' : '—');
  const relevo = [...r.relevo_a, '', '', '', '', ''].slice(0, 5);
  const siNo = (name: keyof ReglasAtencion, valor: boolean, texto: string, ayuda: string) => (
    <label className="ac-regla">
      <span><strong>{texto}</strong><small>{ayuda}</small></span>
      <select name={name} defaultValue={valor ? 'si' : 'no'} disabled={!edita}>
        <option value="si">Encendido</option>
        <option value="no">Apagado</option>
      </select>
    </label>
  );
  const campos = (
    <>
      <div className="ac-reglas-grilla">
        <div>
          <h3>Plazos</h3>
          <label className="ac-regla">
            <span><strong>Plazo para enviar el precio</strong><small>Minutos de atención desde la consulta (sin contar la pausa por un dato pedido). Hoy: {duracion(r.plazo_precio_min)}.</small></span>
            <input type="number" name="plazo_precio_min" min={15} max={1440} defaultValue={r.plazo_precio_min} disabled={!edita} />
          </label>
          <label className="ac-regla">
            <span><strong>Relevo a los (min)</strong><small>Después del aviso ({r.alerta_min} min) y antes de la escalada ({r.escalar_min} min). 0 = sin relevo.</small></span>
            <input type="number" name="relevo_min" min={0} max={r.escalar_min - 1} defaultValue={r.relevo_min} disabled={!edita} />
          </label>
          <label className="ac-regla">
            <span><strong>Seguimiento de cotizaciones</strong><small>Días hábiles después de emitir una cotización para la tarea de seguimiento. 0 = apagado.</small></span>
            <input type="number" name="seguimiento_dias" min={0} max={30} defaultValue={r.seguimiento_dias} disabled={!edita} />
          </label>
          <label className="ac-regla">
            <span><strong>Revisar la apertura</strong><small>Minutos antes de abrir el turno (0 a 120).</small></span>
            <input type="number" name="apertura_antes_min" min={0} max={120} defaultValue={r.apertura_antes_min} disabled={!edita} />
          </label>
        </div>
        <div>
          <h3>Personas de relevo (en orden)</h3>
          <p className="wa-ayuda">Si quien atiende no responde, a los {r.relevo_min || '—'} min pasa a la primera disponible (presente y con turno). Hasta 5 personas de comercial o gerencia.</p>
          {relevo.map((id, i) => (
            <label key={i} className="ac-regla corta">
              <span>{i + 1}.</span>
              <select name="relevo_a" defaultValue={id} disabled={!edita}>
                <option value="">—</option>
                {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              </select>
            </label>
          ))}
          {r.relevo_a.length === 0 && <p className="wa-nota-rojo">La lista de relevo está vacía: el control de apertura avisará cada día hasta cargarla.</p>}
        </div>
        <div>
          <h3>Interruptores</h3>
          {siNo('solicitudes_activo', r.solicitudes_activo, 'Solicitudes comerciales', 'Crea una solicitud por consulta de precio, pedido o información, con su plazo.')}
          {siNo('atencion_util', r.atencion_util, 'Respuesta útil', 'Un «ok» o un mensaje automático no cuentan como respuesta.')}
          {siNo('push_bandeja', r.push_bandeja, 'Avisos de la bandeja al celular', 'Aviso, relevo, escalada y precio vencido también suenan en el celular.')}
          {siNo('aviso_unico', r.aviso_unico, 'Un solo aviso por espera', 'Cada persona recibe una vez cada nivel de aviso de la misma espera.')}
          {siNo('apertura_control', r.apertura_control, 'Control de apertura', 'Antes de abrir revisa titular, relevo y avisos en el celular; si falta algo, suena una alarma.')}
        </div>
      </div>
      <div className="ac-reglas-grilla dos">
        <label className="ac-regla columna">
          <span><strong>Textos automáticos del celular</strong><small>Uno por línea (al menos 15 letras). Un mensaje que empieza así no cuenta como respuesta y se marca «automático del celular».</small></span>
          <textarea name="textos_automaticos" rows={4} defaultValue={r.textos_automaticos.join('\n')} disabled={!edita} />
        </label>
        <label className="ac-regla columna">
          <span><strong>Números de prueba</strong><small>Uno por línea, con el código del país (8 a 15 dígitos). No suman en ninguna cifra.</small></span>
          <textarea name="numeros_prueba" rows={4} inputMode="tel" defaultValue={r.numeros_prueba.join('\n')} disabled={!edita} />
        </label>
      </div>
    </>
  );
  return (
    <section className="tarjeta ac-reglas" id="atencion-comercial">
      <h2>Atención comercial</h2>
      <div className={`ac-apertura ${apertura.tono}`} role="status">
        <strong>Control de apertura de hoy: {apertura.titulo}</strong>
        <small>
          {apertura.fuente === 'revisado' && r.apertura_hoy?.revisado_en ? `Revisado a las ${horaLaPaz(r.apertura_hoy.revisado_en)}` : 'Todavía no se revisó hoy: así está ahora'}
          {` · titular ${nombre(titular)}`}{r.turno_hoy?.respaldo ? ` · respaldo ${nombre(r.turno_hoy.respaldo)}` : ''}
          {!r.apertura_control ? ' · el control está apagado' : ''}
        </small>
        {apertura.faltas.length > 0 && <ul>{apertura.faltas.map((f) => <li key={f}>{f}</li>)}</ul>}
      </div>
      {personas && (
        <div className="ac-celulares">
          <h3>Avisos en el celular, por persona</h3>
          {avisoTitular && <p className="wa-nota-rojo">{avisoTitular}</p>}
          <ul>
            {personas.map((p) => (
              <li key={p.id}>
                <span>{p.nombre}{p.id === titular ? ' · de turno hoy' : ''}</span>
                <span className={p.celulares ? 'wa-texto-verde' : 'wa-texto-rojo'}>{p.celulares ? `${p.celulares} celular${p.celulares === 1 ? '' : 'es'} con avisos` : 'Sin avisos en el celular'}</span>
              </li>
            ))}
          </ul>
        </div>
      )}
      {edita
        ? <FormularioAccion accion={guardarReglasAtencion} boton="Guardar atención comercial" clase="ac-form-reglas">{campos}</FormularioAccion>
        : <div className="ac-form-reglas">{campos}<p className="wa-ayuda">Solo lectura: las cambian administración y gerencia.</p></div>}
    </section>
  );
}
