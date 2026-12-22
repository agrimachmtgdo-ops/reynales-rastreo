import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { gravedad, tipoDocumento } from '@/lib/gd/textos';
import { Chip } from '../../(panel)/erp/Controles';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { asignarObservacion, crearObservacion, resolverObservacion } from '../acciones';
import Dialogo from '../Dialogo';
import type { Contexto, Nombre } from './tipos';

/** Lo que hay que resolver, de quién es y para cuándo. */
export default function Observaciones({ c, nombre }: { c: Contexto; nombre: Nombre }) {
  const hoy = hoyLaPaz(); const abiertas = c.observaciones.filter((o) => o.estado === 'abierta'); const cerradas = c.observaciones.filter((o) => o.estado !== 'abierta');
  const id = c.expediente.id;
  const personas = <><option value="">Responsable del expediente</option>{c.personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</>;
  const doc = (x: string | null) => { const d = c.documentos.find((y) => y.id === x); return d ? `${tipoDocumento(d.tipo)} ${d.numero ?? ''}`.trim() : null; };
  return (
    <>
      {c.editable ? (
        <details className="gd-plegable"><summary>Anotar una observación</summary>
          <FormularioAccion accion={crearObservacion} boton="Guardar observación"><input type="hidden" name="expediente" value={id} />
            <div className="erp-rejilla tres">
              <label className="erp-campo ancho">Qué hay que corregir<textarea name="detalle" required minLength={5} maxLength={500} rows={2} /></label>
              <label className="erp-campo">Gravedad<select name="gravedad" defaultValue="importante"><option value="aviso">Aviso</option><option value="importante">Importante</option><option value="bloquea">Bloquea: no se puede completar así</option></select></label>
              <label className="erp-campo">A cargo de<select name="responsable_id" defaultValue="">{personas}</select></label>
              <CampoFecha nombre="vence" etiqueta="Resolver hasta" obligatorio={false} />
              {c.documentos.length ? <label className="erp-campo doble">Sobre el documento<select name="documento_id" defaultValue=""><option value="">Todo el expediente</option>{c.documentos.filter((d) => d.estado === 'activo').map((d) => <option key={d.id} value={d.id}>{doc(d.id)}</option>)}</select></label> : null}
            </div></FormularioAccion></details>) : null}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Por resolver</h2></div>
        {abiertas.length === 0 ? <p className="erp-vacio">No hay observaciones abiertas.</p> : <ul className="gd-lista">{abiertas.map((o) => {
          const g = gravedad(o.gravedad); const fuerte = o.gravedad === 'bloquea' || o.gravedad === 'critica'; const cierra = !fuerte || c.yo.valida;
          return (
            <li key={o.id}><span className="gd-texto"><Chip tono={g.tono}>{g.texto}</Chip>{o.detalle}<br /><small>{[doc(o.documento_id), nombre(o.responsable_id), `desde ${fechaBo(o.creado_en)}`].filter(Boolean).join(' · ')}{o.vence ? <span className={o.vence < hoy ? 'erp-vencido' : undefined}> · hasta {fechaBo(o.vence)}</span> : null}</small></span>
              {c.editable ? <span className="gd-fila-acciones">
                <Dialogo boton="Asignar" titulo="Asignar la observación"><FormularioAccion accion={asignarObservacion} boton="Asignar"><input type="hidden" name="id" value={o.id} /><input type="hidden" name="expediente" value={id} />
                  <div className="erp-rejilla tres"><label className="erp-campo doble">A cargo de<select name="responsable_id" required defaultValue={o.responsable_id ?? ''}><option value="" disabled>Elija</option>{c.personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label><CampoFecha nombre="vence" etiqueta="Resolver hasta" valor={o.vence} obligatorio={false} /></div></FormularioAccion></Dialogo>
                {cierra ? <Dialogo boton="Resolver" titulo="Cerrar la observación" clase="boton boton-chico"><p className="ayuda">{o.detalle}</p><FormularioAccion accion={resolverObservacion} boton="Cerrar observación"><input type="hidden" name="id" value={o.id} /><input type="hidden" name="expediente" value={id} />
                  <div className="erp-rejilla tres"><label className="erp-campo">Resultado<select name="estado" defaultValue="resuelta"><option value="resuelta">Resuelta</option><option value="descartada">No correspondía</option></select></label>
                    <label className="erp-campo doble">Qué se hizo<input name="resolucion" required minLength={5} maxLength={300} /></label></div></FormularioAccion></Dialogo> : <small>La cierra Contabilidad o Gerencia</small>}</span> : null}
            </li>);
        })}</ul>}
      </section>
      {cerradas.length ? <details className="gd-plegable"><summary>Cerradas ({cerradas.length})</summary><ul className="gd-lista">{cerradas.map((o) => (
        <li key={o.id}><span className="gd-texto">{o.detalle}<br /><small>{o.estado === 'resuelta' ? 'Resuelta' : 'Descartada'}: {o.resolucion}</small></span><small>{o.resuelta_en ? fechaHoraBo(o.resuelta_en) : null}</small></li>))}</ul></details> : null}
    </>
  );
}
