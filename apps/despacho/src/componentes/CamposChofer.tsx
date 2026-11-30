'use client';
import { Req } from './Obligatorio';
import CampoTelefono from './CampoTelefono';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

/** Campos del chofer en dos secciones (Empresa y persona; Contacto y licencia). Sirve para agregar y editar. */
export default function CamposChofer({ f, transportistas }: { f?: Fila; transportistas: { id: string; razon_social: string }[] }) {
  const sufijo = f ? `-${f.id}` : '';
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby={`sec-chofer${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-chofer${sufijo}`}>Chofer</legend>
          <p>Quién maneja y para qué transportista trabaja.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label className="campo-ancho"><span className="etiqueta-campo">Transportista <Req /></span>
            <select name="transportista_id" required defaultValue={v(f, 'transportista_id') ?? ''}>
              <option value="" disabled>Elija el transportista…</option>
              {transportistas.map((t) => <option key={t.id} value={t.id}>{t.razon_social}</option>)}
            </select>
          </label>
          <label><span className="etiqueta-campo">Nombre completo <Req /></span>
            <input name="nombre" required autoComplete="off" placeholder="Nombre y apellidos" defaultValue={v(f, 'nombre')} />
          </label>
          <label><span className="etiqueta-campo">CI <span className="opcional">(uso interno)</span></span>
            <input name="ci" autoComplete="off" placeholder="Ej. 4567890 LP" defaultValue={v(f, 'ci')} />
          </label>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-ccont${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-ccont${sufijo}`}>Contacto y licencia</legend>
          <p>Al WhatsApp le llega el código para activar la aplicación en cada viaje.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label><span className="etiqueta-campo">WhatsApp del chofer</span>
            <CampoTelefono name="telefono" valor={v(f, 'telefono')} ayudaId={`ayuda-ctel${sufijo}`} etiqueta="WhatsApp del chofer" />
            <span className="ayuda-campo" id={`ayuda-ctel${sufijo}`}>Sin WhatsApp no se le puede enviar la invitación del viaje.</span>
          </label>
          <label><span className="etiqueta-campo">Licencia de conducir</span>
            <input name="licencia" autoComplete="off" placeholder="Número o categoría (ej. C)" defaultValue={v(f, 'licencia')} />
          </label>
        </div>
      </fieldset>
    </>
  );
}
