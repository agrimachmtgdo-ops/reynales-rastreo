import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { ENLACE, HECHO, kilos } from '@/lib/gd/textos';
import { desvincular, enlazar } from '../acciones';
import Dialogo from '../Dialogo';
import type { Contexto } from './tipos';

type Hecho = { hecho: string; ocurrido_en: string | null; fecha: string | null; kg: number | null; referencia_id: string };
type Opcion = { id: string; texto: string; detalle: string | null };

/** Pedidos y misiones enlazados, y los hechos físicos con su propia fecha: ninguno se toma como «la» fecha de salida. */
export default async function Operacion({ c }: { c: Contexto }) {
  const supabase = await crearClienteServidor(); const id = c.expediente.id;
  const pedir = (tipo: string) => (c.editable && c.expediente.cliente_id ? supabase.rpc('gd_enlazables', { p_expediente: id, p_tipo: tipo }) : Promise.resolve({ data: [] }));
  const [{ data: hechos }, { data: pedidos }, { data: misiones }] = await Promise.all([supabase.rpc('gd_hechos', { p_expediente: id }), pedir('pedido'), pedir('mision')]);
  const enlaces = c.enlaces.filter((x) => x.activo && !x.factura_id && x.tipo !== 'documento_corporativo');
  const agregar = (tipo: string, texto: string, lista: Opcion[]) => (lista.length ? (
    <details className="gd-plegable"><summary>{texto}</summary>
      <FormularioAccion accion={enlazar} boton="Enlazar"><input type="hidden" name="expediente" value={id} /><input type="hidden" name="tipo" value={tipo} />
        <label className="erp-campo">{ENLACE[tipo]}<select name="destino" required defaultValue=""><option value="" disabled>Elija</option>{lista.map((x) => <option key={x.id} value={x.id}>{x.texto}{x.detalle ? ` · ${x.detalle}` : ''}</option>)}</select></label>
      </FormularioAccion></details>) : null);
  return (
    <div className="gd-dos">
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Enlazado con el ERP</h2></div>
        {enlaces.length ? <ul className="gd-lista">{enlaces.map((x) => (
          <li key={x.id}><span className="gd-texto"><strong>{ENLACE[x.tipo]}</strong> {x.texto}</span>
            {c.editable ? <Dialogo boton="Quitar" titulo={`Quitar ${x.texto ?? 'el enlace'}`}><FormularioAccion accion={desvincular} boton="Quitar"><input type="hidden" name="id" value={x.id} /><input type="hidden" name="expediente" value={id} /><label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}</li>))}</ul>
          : <p className="erp-vacio">Sin pedido ni misión enlazados. El expediente funciona igual.</p>}
        {c.editable && !c.expediente.cliente_id ? <p className="erp-vacio">Defina el cliente para elegir sus pedidos y misiones.</p> : null}
        {agregar('pedido', 'Enlazar un pedido', (pedidos ?? []) as Opcion[])}{agregar('mision', 'Enlazar una misión', (misiones ?? []) as Opcion[])}
      </section>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Hechos registrados</h2></div>
        {(hechos as Hecho[] | null)?.length ? <ul className="gd-lista">{(hechos as Hecho[]).map((h) => (
          <li key={`${h.hecho}${h.referencia_id}`}><span className="gd-texto"><strong>{HECHO[h.hecho] ?? h.hecho}</strong>{h.kg ? ` · ${kilos(h.kg)}` : ''}</span><small>{h.ocurrido_en ? fechaHoraBo(h.ocurrido_en) : fechaBo(h.fecha)}</small></li>))}</ul>
          : <p className="erp-vacio">Aparecerán al enlazar la misión o registrar la factura.</p>}
        <p className="ayuda" style={{ padding: '0 12px 10px' }}>Cada hecho conserva su fecha. El GPS no confirma la salida física.</p>
      </section>
    </div>
  );
}
