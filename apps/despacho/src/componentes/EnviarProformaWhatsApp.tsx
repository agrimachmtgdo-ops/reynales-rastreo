'use client';
import { useState } from 'react';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';

export interface ContactoWhatsApp {
  contacto_id: string;
  nombre: string;
  cargo: string | null;
  telefono: string;
  principal: boolean;
  ultimo_entrante_en: string | null;
  ventana_abierta: boolean;
}

const hace = (iso: string | null) => {
  if (!iso) return 'nunca escribió';
  const min = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (min < 60) return `escribió hace ${Math.max(1, min)} min`;
  const h = Math.round(min / 60);
  if (h < 48) return `último mensaje hace ${h} h`;
  return `último mensaje hace ${Math.round(h / 24)} días`;
};
const telefonoVisible = (t: string) => `+${t}`;

/** W4b · panel «Enviar proforma por WhatsApp» (diseño W4, columna derecha): contacto, vista previa y envío. */
export default function EnviarProformaWhatsApp({ accion, contactos, cliente, codigo, resumen, archivo, hojas }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  contactos: ContactoWhatsApp[];
  cliente: string;
  codigo: string;
  resumen: string;
  archivo: string;
  hojas: number;
}) {
  const [elegido, setElegido] = useState(contactos[0]?.contacto_id ?? '');
  const c = contactos.find((x) => x.contacto_id === elegido) ?? contactos[0];
  const primerNombre = c?.nombre.split(' ')[0] ?? '';

  if (contactos.length === 0) {
    return (
      <p className="ayuda">
        {cliente} no tiene contactos con WhatsApp. Agréguelos en <a href="/catalogos?pestana=clientes">Catálogos → Clientes</a> (solo se envía a contactos del cliente).
      </p>
    );
  }
  return (
    <FormularioAccion accion={accion} boton={c ? `Enviar a ${c.nombre}` : 'Enviar'} claseBoton="boton boton-whatsapp"
      confirmar={c && !c.ventana_abierta ? `Pasaron más de 24 h desde el último mensaje de ${c.nombre}: se enviará la plantilla aprobada por Meta (tiene un costo pequeño). ¿Enviar?` : undefined}>
      <fieldset className="contactos-wa-proforma">
        <legend>A quién (contactos de {cliente})</legend>
        {contactos.map((k) => (
          <label key={k.contacto_id} className={`contacto-wa-proforma${k.contacto_id === elegido ? ' elegido' : ''}`}>
            <input type="radio" name="contacto" value={k.contacto_id} checked={k.contacto_id === elegido} onChange={() => setElegido(k.contacto_id)} required />
            <span className="datos-contacto-wa">
              <strong>{k.nombre}{k.cargo ? ` · ${k.cargo}` : ''}</strong>
              <small>{telefonoVisible(k.telefono)}{k.principal ? ' · principal' : ''} · {hace(k.ultimo_entrante_en)}</small>
            </span>
            <span className={`chip-ventana-wa ${k.ventana_abierta ? 'abierta' : 'plantilla'}`}>{k.ventana_abierta ? '24 h abierta' : 'Plantilla'}</span>
          </label>
        ))}
        <small className="ayuda">Solo contactos del cliente con WhatsApp (Catálogos → Clientes). Para otro número, agréguelo primero como contacto.</small>
      </fieldset>
      <div className="vista-wa-proforma" aria-label="Lo que recibe el cliente">
        <span className="rotulo-vista-wa">Lo que recibe el cliente</span>
        <div className="fondo-chat-wa">
          <div className="burbuja-wa">
            <div className="adjunto-wa"><b>PDF</b><span>{archivo} · {hojas} {hojas === 1 ? 'página' : 'páginas'}</span></div>
            <p>Estimado(a) {c?.nombre || primerNombre}: le enviamos la proforma N.º {codigo} de Industrias Reynales por {resumen}.</p>
            <p>Si está de acuerdo, pulse «Acepto la proforma». Si tiene dudas, pulse «Tengo una consulta».</p>
          </div>
          <span className="boton-chat-wa">Acepto la proforma</span>
          <span className="boton-chat-wa">Tengo una consulta</span>
        </div>
      </div>
      <small className="ayuda">Dentro de las 24 h va como mensaje normal, sin costo. Fuera de ellas se usa la plantilla aprobada por Meta «proforma_reynales» (costo pequeño por mensaje).</small>
    </FormularioAccion>
  );
}
