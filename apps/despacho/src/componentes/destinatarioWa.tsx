'use client';
import { useSyncExternalStore } from 'react';
import { digitosQueCambian, partesTelefono } from '@/lib/telefonoContacto';

/**
 * Corrección 1 · a quién se envía por WhatsApp (proforma o contrato).
 * - El elegido se guarda en un almacén pequeño por clave: así el botón de la cabecera y el de abajo
 *   son la misma acción, con el mismo destinatario y el mismo texto.
 * - Números casi iguales: se marcan los dígitos que cambian.
 */

export interface ContactoDestino {
  contacto_id: string;
  nombre: string;
  cargo: string | null;
  telefono: string;
  principal: boolean;
  ultimo_entrante_en: string | null;
  ventana_abierta: boolean;
  pidio?: boolean;
  acepto?: boolean;
  /** E2 · facultades del contacto (sin la migración no vienen). */
  puede_aprobar?: boolean;
  puede_firmar?: boolean;
}

export interface Elegido { id: string; nombre: string }

const valores = new Map<string, Elegido | null>();
const oyentes = new Map<string, Set<() => void>>();

export function fijarElegido(clave: string, e: Elegido | null) {
  valores.set(clave, e);
  oyentes.get(clave)?.forEach((f) => f());
}

/** El elegido de esta clave; antes del primer cambio, el que vino marcado desde el servidor. */
export function useElegido(clave: string, inicial: Elegido | null): Elegido | null {
  return useSyncExternalStore(
    (f) => {
      if (!oyentes.has(clave)) oyentes.set(clave, new Set());
      oyentes.get(clave)!.add(f);
      return () => { oyentes.get(clave)?.delete(f); };
    },
    () => (valores.has(clave) ? valores.get(clave)! : inicial),
    () => inicial,
  );
}

/** Número con su código («+591 67601782») y, si se pide, los dígitos que cambian resaltados. */
export function TelefonoResaltado({ telefono, marcas }: { telefono: string; marcas?: Set<number> }) {
  const { codigo, resto } = partesTelefono(telefono);
  const inicio = codigo.length;
  if (!marcas || marcas.size === 0) return <>+{codigo}{codigo ? ' ' : ''}{resto}</>;
  return (
    <>+{codigo}{codigo ? ' ' : ''}{[...resto].map((d, i) => (marcas.has(inicio + i)
      ? <mark key={i} className="digito-distinto">{d}</mark>
      : <span key={i}>{d}</span>))}</>
  );
}

const hace = (iso: string | null) => {
  if (!iso) return 'nunca escribió';
  const min = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (min < 60) return `escribió hace ${Math.max(1, min)} min`;
  const h = Math.round(min / 60);
  if (h < 48) return `último mensaje hace ${h} h`;
  return `último mensaje hace ${Math.round(h / 24)} días`;
};

/** Lista de contactos con su ventana de 24 h, el motivo de la marca y los dígitos que cambian. */
export function ListaContactosWa({ clave, contactos, marcado, motivo, leyenda, ayuda, avisarSinAprobar = false }: {
  clave: string;
  contactos: ContactoDestino[];
  /** El que viene marcado (quien pidió la cotización, o quien aceptó la proforma); sin él, nadie. */
  marcado: ContactoDestino | null;
  motivo: string;
  leyenda: string;
  ayuda: string;
  /** E2 · marca a quien no puede aprobar: su «Acepto» deja una tarea en vez de aprobar. */
  avisarSinAprobar?: boolean;
}) {
  const inicial = marcado ? { id: marcado.contacto_id, nombre: marcado.nombre } : null;
  const elegido = useElegido(clave, inicial);
  const marcas = digitosQueCambian(contactos);
  const parecidos = contactos.filter((k) => marcas.has(k.contacto_id)).map((k) => k.nombre.split(' ')[0]);
  return (
    <fieldset className="contactos-wa-proforma">
      <legend>{leyenda}</legend>
      {contactos.map((k) => {
        const es = elegido?.id === k.contacto_id;
        return (
          <label key={k.contacto_id} className={`contacto-wa-proforma${es ? ' elegido' : ''}`}>
            <input type="radio" name="contacto" value={k.contacto_id} checked={es} required
              onChange={() => fijarElegido(clave, { id: k.contacto_id, nombre: k.nombre })} />
            <span className="datos-contacto-wa">
              <strong>{k.nombre}{k.cargo ? ` · ${k.cargo}` : ''}{k.principal ? ' · principal' : ''}</strong>
              <small><TelefonoResaltado telefono={k.telefono} marcas={marcas.get(k.contacto_id)} /> · {hace(k.ultimo_entrante_en)}</small>
            </span>
            <span className="marcas-contacto-wa">
              {k.contacto_id === marcado?.contacto_id && <span className="motivo-marca-wa">{motivo}</span>}
              {avisarSinAprobar && k.puede_aprobar === false && (
                <span className="chip-ventana-wa plantilla" title="Su «Acepto» no aprueba la proforma: queda una tarea para el comercial.">No puede aprobar</span>
              )}
              <span className={`chip-ventana-wa ${k.ventana_abierta ? 'abierta' : 'plantilla'}`}>
                {k.ventana_abierta ? '24 h abierta · sin costo' : 'Necesita plantilla'}
              </span>
            </span>
          </label>
        );
      })}
      {parecidos.length > 1 && (
        <small className="aviso-parecidos">{parecidos.join(' y ')} tienen números casi iguales: los dígitos que cambian están marcados.</small>
      )}
      {!marcado && <small className="ayuda">No se sabe quién {motivo === 'Pidió esta cotización' ? 'pidió esta cotización' : 'aceptó la proforma'}: elija a quién enviar.</small>}
      <small className="ayuda">{ayuda}</small>
    </fieldset>
  );
}

/** Botón de la cabecera: la misma acción que el de abajo (envía ese formulario), con el mismo texto. */
export function BotonEnviarCabecera({ clave, formulario, ancla, inicial, prefijo = 'Enviar' }: {
  clave: string;
  formulario: string;
  ancla: string;
  inicial: Elegido | null;
  prefijo?: string;
}) {
  const elegido = useElegido(clave, inicial);
  if (!elegido) return <a className="boton boton-whatsapp" href={`#${ancla}`}>Elija a quién enviar</a>;
  return <button type="submit" form={formulario} className="boton boton-whatsapp">{prefijo} a {elegido.nombre}</button>;
}
