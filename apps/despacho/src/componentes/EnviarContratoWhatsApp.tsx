'use client';
import { useState } from 'react';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';
import type { ContactoWhatsApp } from './EnviarProformaWhatsApp';

/**
 * W5b · «Enviar el contrato para firmar»: el contacto elegido recibe por WhatsApp el PDF y el botón «Revisar y firmar»
 * (enlace personal de un solo uso, 7 días). Enviar de nuevo reemplaza el enlace anterior.
 */
export default function EnviarContratoWhatsApp({ accion, contactos, cliente, numero, archivo, reenvio }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  contactos: ContactoWhatsApp[];
  cliente: string;
  numero: string;
  archivo: string;
  reenvio: boolean;
}) {
  const [elegido, setElegido] = useState(contactos[0]?.contacto_id ?? '');
  const c = contactos.find((x) => x.contacto_id === elegido) ?? contactos[0];

  if (contactos.length === 0) {
    return (
      <p className="ayuda">
        {cliente} no tiene contactos con WhatsApp. Agréguelos en <a href="/catalogos?pestana=clientes">Catálogos → Clientes</a>: el enlace solo se envía al número registrado del contacto.
      </p>
    );
  }
  const avisoPlantilla = c && !c.ventana_abierta
    ? `Pasaron más de 24 h desde el último mensaje de ${c.nombre}: se enviará la plantilla aprobada por Meta (tiene un costo pequeño).`
    : '';
  const avisoReenvio = reenvio ? ' El enlace que se envió antes deja de servir.' : '';
  return (
    <FormularioAccion accion={accion} boton={c ? `${reenvio ? 'Reenviar' : 'Enviar'} a ${c.nombre}` : 'Enviar'} claseBoton="boton boton-whatsapp"
      confirmar={avisoPlantilla || avisoReenvio ? `${avisoPlantilla}${avisoReenvio} ¿Enviar?`.trim() : undefined}>
      <fieldset className="contactos-wa-proforma">
        <legend>Quién firma por {cliente}</legend>
        {contactos.map((k) => (
          <label key={k.contacto_id} className={`contacto-wa-proforma${k.contacto_id === elegido ? ' elegido' : ''}`}>
            <input type="radio" name="contacto" value={k.contacto_id} checked={k.contacto_id === elegido} onChange={() => setElegido(k.contacto_id)} required />
            <span className="datos-contacto-wa">
              <strong>{k.nombre}{k.cargo ? ` · ${k.cargo}` : ''}</strong>
              <small>+{k.telefono}{k.principal ? ' · principal' : ''}</small>
            </span>
            <span className={`chip-ventana-wa ${k.ventana_abierta ? 'abierta' : 'plantilla'}`}>{k.ventana_abierta ? '24 h abierta' : 'Plantilla'}</span>
          </label>
        ))}
        <small className="ayuda">El contrato sale con este nombre y cargo en «Firma como». Para otra persona, agréguela primero como contacto del cliente.</small>
      </fieldset>
      <div className="vista-wa-proforma" aria-label="Lo que recibe el cliente">
        <span className="rotulo-vista-wa">Lo que recibe el cliente</span>
        <div className="fondo-chat-wa">
          <div className="burbuja-wa">
            <div className="adjunto-wa"><b>PDF</b><span>{archivo}</span></div>
            <p>Estimado(a) {c?.nombre}: le enviamos el contrato N.º {numero} de Industrias Reynales, ya firmado por nuestra parte.</p>
            <p>Para firmarlo desde su celular, pulse «Revisar y firmar» (enlace personal de un solo uso, vence en 7 días).</p>
          </div>
          <span className="boton-chat-wa">Revisar y firmar</span>
        </div>
      </div>
      <small className="ayuda">Dentro de las 24 h va como mensaje normal, sin costo. Fuera de ellas se usa la plantilla «contrato_reynales» aprobada por Meta.</small>
    </FormularioAccion>
  );
}
