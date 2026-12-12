'use client';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';
import { ListaContactosWa, useElegido, type ContactoDestino } from './destinatarioWa';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';

export type ContactoWhatsApp = ContactoDestino;

export const CLAVE_PROFORMA_WA = 'proforma';
export const FORM_PROFORMA_WA = 'form-enviar-proforma';

/** Quien viene marcado en la proforma: quien pidió la cotización. La principal no se marca sola. */
export const marcadoProforma = (contactos: ContactoWhatsApp[]) => contactos.find((k) => k.pidio) ?? null;

/**
 * W4b + Corrección 1 · «Enviar proforma por WhatsApp»: viene marcada la persona que pidió la cotización
 * (si no se sabe, nadie y el botón dice «Elija a quién enviar»), cada contacto con su ventana de 24 h,
 * y la vista previa del mensaje que recibe la persona marcada.
 */
export default function EnviarProformaWhatsApp({ accion, contactos, cliente, codigo, resumen, entrega = '', archivo, hojas }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  contactos: ContactoWhatsApp[];
  cliente: string;
  codigo: string;
  /** «USD 1.000,00, válida hasta el 08/12/2026», como en el mensaje real. */
  resumen: string;
  /** D3 + E9 · Detalle de la proforma, una línea por dato (productos, entrega, puerto de embarque, plazo). */
  entrega?: string;
  archivo: string;
  hojas: number;
}) {
  const marcado = marcadoProforma(contactos);
  const elegido = useElegido(CLAVE_PROFORMA_WA, marcado ? { id: marcado.contacto_id, nombre: marcado.nombre } : null);
  const c = contactos.find((x) => x.contacto_id === elegido?.id) ?? null;

  if (contactos.length === 0) {
    return (
      <p className="ayuda">
        {cliente} no tiene contactos con WhatsApp. Agréguelos en <a href="/catalogos?pestana=clientes">Catálogos → Clientes</a> (solo se envía a contactos del cliente).
      </p>
    );
  }
  return (
    <FormularioAccion accion={accion} id={FORM_PROFORMA_WA} boton={c ? `Enviar a ${c.nombre}` : 'Elija a quién enviar'} botonApagado={!c}
      claseBoton="boton boton-whatsapp boton-ancho"
      confirmar={c && !c.ventana_abierta ? `Pasaron más de 24 h desde el último mensaje de ${c.nombre}: se enviará la plantilla aprobada por Meta (tiene un costo pequeño). ¿Enviar?` : undefined}>
      <p className="ayuda">Viene marcada la persona que pidió esta cotización. La principal no se marca sola.</p>
      <ListaContactosWa clave={CLAVE_PROFORMA_WA} contactos={contactos} marcado={marcado} motivo="Pidió esta cotización"
        leyenda={`A quién (contactos de ${cliente})`}
        avisarSinAprobar
        ayuda="Solo contactos del cliente con WhatsApp. Para otro número, agréguelo primero como contacto (Catálogos → Clientes)." />
      {c && (
        <div className="vista-wa-proforma" aria-label={`Lo que recibe ${c.nombre}`}>
          <span className="rotulo-vista-wa">Lo que recibe {c.nombre.split(' ')[0]}</span>
          <div className="fondo-chat-wa">
            <div className="burbuja-wa">
              <div className="adjunto-wa"><b>PDF</b><span>{archivo} · {hojas} {hojas === 1 ? 'página' : 'páginas'}</span></div>
              <p>Estimado(a) {c.nombre}:<br />Le enviamos la proforma N.º {codigo} de <NombreEmpresa /> por {resumen}.</p>
              {entrega && <p className="detalle-wa">{entrega}</p>}
              <p>Si está de acuerdo, pulse «Acepto la proforma». Si tiene dudas, pulse «Tengo una consulta».</p>
            </div>
            <span className="boton-chat-wa">Acepto la proforma</span>
            <span className="boton-chat-wa">Tengo una consulta</span>
          </div>
          <small className="ayuda">El saludo cambia con la persona marcada.{c.ventana_abierta ? '' : ' Fuera de las 24 h va la plantilla «proforma_reynales» aprobada por Meta, con el mismo PDF y los mismos botones (costo pequeño); el detalle va en una línea si la plantilla tiene la variable {{5}}.'}</small>
        </div>
      )}
    </FormularioAccion>
  );
}
