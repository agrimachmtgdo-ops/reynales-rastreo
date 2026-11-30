'use client';
import { useRef } from 'react';
import { Req } from './Obligatorio';
import CampoTelefono from './CampoTelefono';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

/** Fecha de hoy en La Paz (aaaa-mm-dd), para el botón «Hoy». */
const hoyLaPaz = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date());

/** Campos del transportista en dos secciones (Datos y contacto; Condiciones de rastreo). Sirve para agregar y editar. */
export default function CamposTransportista({ f }: { f?: Fila }) {
  const sufijo = f ? `-${f.id}` : '';
  const fecha = useRef<HTMLInputElement>(null);
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby={`sec-tdatos${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-tdatos${sufijo}`}>Datos y contacto</legend>
          <p>La empresa o el dueño del camión. El teléfono recibe los avisos del viaje por WhatsApp.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label className="campo-ancho"><span className="etiqueta-campo">Razón social o nombre del dueño <Req /></span>
            <input name="razon_social" required placeholder="Ej. Transportes Andinos S.R.L." defaultValue={v(f, 'razon_social')} />
          </label>
          <label><span className="etiqueta-campo">NIT</span>
            <input name="nit" inputMode="numeric" placeholder="Opcional" defaultValue={v(f, 'nit')} />
          </label>
          <label><span className="etiqueta-campo">Persona de contacto</span>
            <input name="contacto" autoComplete="off" placeholder="Nombre" defaultValue={v(f, 'contacto')} />
          </label>
          <label><span className="etiqueta-campo">Teléfono (WhatsApp)</span>
            <CampoTelefono name="telefono" valor={v(f, 'telefono')} ayudaId={`ayuda-tel${sufijo}`} etiqueta="Teléfono" />
            <span className="ayuda-campo" id={`ayuda-tel${sufijo}`}>Elija el código del país y escriba solo el número.</span>
          </label>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-tcond${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-tcond${sufijo}`}>Condiciones de rastreo</legend>
          <p>Fecha en que el transportista aceptó que sus choferes compartan la ubicación durante el viaje.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label><span className="etiqueta-campo">Aceptó las condiciones el</span>
            <span className="campo-con-boton">
              <input ref={fecha} name="clausula_rastreo_aceptada_en" type="date" max={hoyLaPaz()} defaultValue={v(f, 'clausula_rastreo_aceptada_en')} aria-describedby={`ayuda-cond${sufijo}`} />
              <button type="button" className="boton secundario" onClick={() => { if (fecha.current) fecha.current.value = hoyLaPaz(); }}>Hoy</button>
            </span>
            <span className="ayuda-campo" id={`ayuda-cond${sufijo}`}>Déjelo vacío si aún no aceptó: aparecerá como «Pendiente».</span>
          </label>
        </div>
      </fieldset>
    </>
  );
}
