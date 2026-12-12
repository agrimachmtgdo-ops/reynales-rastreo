import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import CampoTelefonoContacto from '@/componentes/CampoTelefonoContacto';
import { telefonoLegible } from '@/lib/prospectos';
import { guardarContactoCliente, guardarFacultadesContacto, quitarContactoCliente } from '@/app/(panel)/catalogos/contactos';

type Contacto = {
  id: string; nombre: string; cargo: string | null; telefono: string | null; correo: string | null; principal: boolean; origen: string;
  /** E2 · sin la migración no vienen. */
  puede_aprobar?: boolean; puede_firmar?: boolean;
};
const ORIGEN: Record<string, string> = { catalogo: 'del catálogo', prospecto: 'del prospecto', whatsapp: 'desde WhatsApp', manual: '' };

/** Contactos del cliente (W3b), al editar un cliente en Catálogos. Sin la migración W3b no se muestra. */
export default async function ContactosCliente({ clienteId, pais }: { clienteId: string; pais?: string | null }) {
  const supabase = await crearClienteServidor();
  const leer = (columnas: string) => supabase.from('clientes_contactos').select(columnas).eq('cliente_id', clienteId)
    .order('principal', { ascending: false }).order('creado_en');
  const base = 'id, nombre, cargo, telefono, correo, principal, origen';
  const [{ data, error }, { data: puede }] = await Promise.all([
    // E2 · sin la migración de facultades se lee como antes (y no se muestran las casillas).
    leer(`${base}, puede_aprobar, puede_firmar`).then((r) => (r.error ? leer(base) : r)),
    supabase.rpc('cliente_contacto_puede', { p_cliente: clienteId }),
  ]);
  if (error) return null;
  const contactos = (data ?? []) as unknown as Contacto[];
  const edita = puede === true;
  const conFacultades = contactos.length === 0 || 'puede_aprobar' in (contactos[0] ?? {});
  return (
    <section className="contactos-cliente">
      <h3>Contactos</h3>
      <p className="ayuda">Los teléfonos de WhatsApp del cliente se guardan solo aquí. Si uno de estos números escribe, la conversación se une sola a este cliente y va a su comercial. Un número puede ser contacto de un solo cliente.</p>
      {conFacultades && (
        <p className="ayuda">«Puede aprobar»: su «Acepto» por WhatsApp aprueba la proforma; si no, queda una tarea para el comercial. «Puede firmar»: puede recibir el enlace del contrato y firmarlo por el cliente.</p>
      )}
      {contactos.length === 0 ? <p className="ayuda">Sin contactos todavía.</p> : (
        <ul className="pros-contactos">
          {contactos.map((c) => (
            <li key={c.id}>
              <strong>{c.nombre}</strong>
              <span className="gris">{[c.cargo, ORIGEN[c.origen]].filter(Boolean).join(' · ')}</span>
              <span>{[c.telefono ? telefonoLegible(c.telefono) : null, c.correo].filter(Boolean).join(' · ')}</span>
              {c.principal ? <span className="pros-pildora verde">Principal</span> : <span />}
              {edita ? (
                <form action={quitarContactoCliente}>
                  <input type="hidden" name="contacto" value={c.id} />
                  <button className="pros-quitar" aria-label={`Quitar a ${c.nombre}`} title="Quitar">×</button>
                </form>
              ) : <span />}
              {conFacultades && (edita ? (
                <FormularioAccion accion={guardarFacultadesContacto} boton="Guardar" claseBoton="boton secundario boton-chico" clase="pros-form-linea contacto-facultades">
                  <input type="hidden" name="contacto" value={c.id} />
                  <label className="pros-check"><input type="checkbox" name="puede_aprobar" value="si" defaultChecked={c.puede_aprobar} /> Puede aprobar</label>
                  <label className="pros-check"><input type="checkbox" name="puede_firmar" value="si" defaultChecked={c.puede_firmar} /> Puede firmar</label>
                </FormularioAccion>
              ) : (
                <div className="contacto-facultades">
                  {c.puede_aprobar && <span className="pros-pildora azul">Puede aprobar</span>}
                  {c.puede_firmar && <span className="pros-pildora azul">Puede firmar</span>}
                  {!c.puede_aprobar && !c.puede_firmar && <span className="gris">No aprueba ni firma por el cliente</span>}
                </div>
              ))}
            </li>
          ))}
        </ul>
      )}
      {edita && (
        <details className="pros-agregar">
          <summary className="boton secundario boton-chico">+ Agregar contacto</summary>
          <FormularioAccion accion={guardarContactoCliente} boton="Guardar contacto" cancelar clase="pros-form-contacto">
            <input type="hidden" name="cliente" value={clienteId} />
            <div className="pros-renglon">
              <label className="ancho">Nombre<input name="nombre" maxLength={80} required /></label>
              <label>Cargo<input name="cargo" maxLength={60} /></label>
            </div>
            <div className="pros-renglon">
              <CampoTelefonoContacto pais={pais} />
              <label className="ancho">Correo<input name="correo" type="email" maxLength={120} /></label>
            </div>
            <label className="pros-check"><input type="checkbox" name="principal" value="si" /> Contacto principal</label>
            {conFacultades && (
              <div className="pros-renglon">
                <label className="pros-check"><input type="checkbox" name="puede_aprobar" value="si" /> Puede aprobar la proforma</label>
                <label className="pros-check"><input type="checkbox" name="puede_firmar" value="si" /> Puede firmar el contrato</label>
              </div>
            )}
          </FormularioAccion>
        </details>
      )}
    </section>
  );
}
