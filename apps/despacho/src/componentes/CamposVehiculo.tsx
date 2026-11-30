'use client';
import { Req } from './Obligatorio';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

const COLORES = ['Blanco', 'Rojo', 'Azul', 'Negro', 'Gris', 'Plata', 'Amarillo', 'Verde', 'Naranja', 'Celeste', 'Guindo'];
const MARCAS = ['Volvo', 'Scania', 'Mercedes-Benz', 'Renault', 'Volkswagen', 'International', 'Freightliner', 'Kenworth', 'Fuso', 'Hino', 'Iveco', 'Sinotruk', 'FAW', 'JAC'];

/** Campos del vehículo en dos secciones (Camión; Transportista). Sirve para agregar y editar. */
export default function CamposVehiculo({ f, transportistas }: { f?: Fila; transportistas: { id: string; razon_social: string }[] }) {
  const sufijo = f ? `-${f.id}` : '';
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby={`sec-veh${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-veh${sufijo}`}>Camión</legend>
          <p>La placa identifica al camión en misiones, balanza y reportes.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-vehiculo">
          <label><span className="etiqueta-campo">Placa <Req /></span>
            <input name="placa" required autoComplete="off" placeholder="1234ABC" className="campo-placa" maxLength={10}
              defaultValue={v(f, 'placa')} aria-describedby={`ayuda-placa${sufijo}`}
              onInput={(e) => { const c = e.currentTarget; c.value = c.value.toUpperCase().replace(/[\s-]+/g, ''); }} />
            <span className="ayuda-campo" id={`ayuda-placa${sufijo}`}>Sin espacios ni guiones, por ejemplo 1234ABC.</span>
          </label>
          <label><span className="etiqueta-campo">Tipo</span>
            <select name="tipo" defaultValue={v(f, 'tipo') ?? ''} aria-describedby={`ayuda-tipo${sufijo}`}>
              <option value="">Sin indicar</option>
              <option value="camion">Camión</option>
              <option value="trailer">Trailer (tracto con semirremolque)</option>
              <option value="remolque">Remolque</option>
            </select>
            <span className="ayuda-campo" id={`ayuda-tipo${sufijo}`}>Remolque: sin motor, lo jala otro camión.</span>
          </label>
          <label><span className="etiqueta-campo">Marca</span>
            <input name="marca" list={`marcas${sufijo}`} autoComplete="off" placeholder="Elija o escriba" defaultValue={v(f, 'marca')} />
            <datalist id={`marcas${sufijo}`}>{MARCAS.map((m) => <option key={m} value={m} />)}</datalist>
          </label>
          <label><span className="etiqueta-campo">Modelo</span>
            <input name="modelo" autoComplete="off" maxLength={40} placeholder="Ej. 2018 o FH 440" defaultValue={v(f, 'modelo')} aria-describedby={`ayuda-modelo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-modelo${sufijo}`}>Como figura en el RUAT.</span>
          </label>
          <label><span className="etiqueta-campo">Color</span>
            <input name="color" list={`colores${sufijo}`} autoComplete="off" maxLength={40} placeholder="Elija o escriba" defaultValue={v(f, 'color')} />
            <datalist id={`colores${sufijo}`}>{COLORES.map((c) => <option key={c} value={c} />)}</datalist>
          </label>
          <label><span className="etiqueta-campo">Capacidad de carga</span>
            <span className="campo-unidad">
              <input name="capacidad_tn" inputMode="decimal" placeholder="29" defaultValue={v(f, 'capacidad_tn')} aria-describedby={`ayuda-cap${sufijo}`} />
              <span aria-hidden="true">t</span>
            </span>
            <span className="ayuda-campo" id={`ayuda-cap${sufijo}`}>En toneladas. La flota habitual carga unas 29 t.</span>
          </label>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-veh-tr${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-veh-tr${sufijo}`}>Transportista</legend>
          <p>La empresa dueña del camión. Sus choferes podrán manejarlo en las misiones.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-vehiculo">
          <label className="campo-doble"><span className="etiqueta-campo">Transportista <Req /></span>
            <select name="transportista_id" required defaultValue={v(f, 'transportista_id') ?? ''}>
              <option value="" disabled>Elija el transportista…</option>
              {transportistas.map((t) => <option key={t.id} value={t.id}>{t.razon_social}</option>)}
            </select>
          </label>
        </div>
      </fieldset>
    </>
  );
}
