'use client';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';
import type { ContactoWhatsApp } from './EnviarProformaWhatsApp';
import { ListaContactosWa, useElegido } from './destinatarioWa';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';

/** Quien viene marcado en el contrato: quien aceptó la proforma por WhatsApp. Si no se sabe, nadie. */
export const marcadoContrato = (contactos: ContactoWhatsApp[]) => contactos.find((k) => k.acepto) ?? null;

/**
 * W5b + Corrección 1 · «Enviar el contrato para firmar»: viene marcada la persona que aceptó la proforma;
 * recibe por WhatsApp el PDF y el botón «Revisar y firmar» (enlace personal de un solo uso; E11: vence a los 7 días
 * o al terminar el plazo de despacho, lo que ocurra primero).
 * Enviar de nuevo reemplaza el enlace anterior.
 */
export default function EnviarContratoWhatsApp({ accion, contactos, cliente, numero, archivo, reenvio, vence }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  contactos: ContactoWhatsApp[];
  cliente: string;
  numero: string;
  archivo: string;
  reenvio: boolean;
  /** E11 · «16/12/2026»: dentro de 7 días o el último día del plazo de despacho, lo que ocurra primero. */
  vence: string;
}) {
  const clave = reenvio ? 'contrato-reenvio' : 'contrato';
  const marcado = marcadoContrato(contactos);
  const elegido = useElegido(clave, marcado ? { id: marcado.contacto_id, nombre: marcado.nombre } : null);
  const c = contactos.find((x) => x.contacto_id === elegido?.id) ?? null;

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
    <FormularioAccion accion={accion} boton={c ? `${reenvio ? 'Reenviar' : 'Enviar'} a ${c.nombre}` : 'Elija a quién enviar'} botonApagado={!c}
      claseBoton="boton boton-whatsapp boton-ancho"
      confirmar={avisoPlantilla || avisoReenvio ? `${avisoPlantilla}${avisoReenvio} ¿Enviar?`.trim() : undefined}>
      <p className="ayuda">Viene marcada la persona que aceptó la proforma. La principal no se marca sola.</p>
      <ListaContactosWa clave={clave} contactos={contactos} marcado={marcado} motivo="Aceptó la proforma"
        leyenda={`Quién firma por ${cliente}`}
        ayuda="El contrato sale con este nombre y cargo en «Firma como». Para otra persona, agréguela primero como contacto del cliente." />
      {c && (
        <div className="vista-wa-proforma" aria-label={`Lo que recibe ${c.nombre}`}>
          <span className="rotulo-vista-wa">Lo que recibe {c.nombre.split(' ')[0]}</span>
          <div className="fondo-chat-wa">
            <div className="burbuja-wa">
              <div className="adjunto-wa"><b>PDF</b><span>{archivo}</span></div>
              <p>Estimado(a) {c.nombre}:<br />Le enviamos el contrato N.º {numero} de <NombreEmpresa />, ya firmado por nuestra parte.</p>
              <p>Para firmarlo desde su celular, pulse «Revisar y firmar» (enlace personal de un solo uso, vence el {vence}).</p>
            </div>
            <span className="boton-chat-wa">Revisar y firmar</span>
          </div>
          <small className="ayuda">El saludo cambia con la persona marcada.{c.ventana_abierta ? '' : ' Fuera de las 24 h va la plantilla «contrato_reynales» aprobada por Meta.'}</small>
        </div>
      )}
    </FormularioAccion>
  );
}
