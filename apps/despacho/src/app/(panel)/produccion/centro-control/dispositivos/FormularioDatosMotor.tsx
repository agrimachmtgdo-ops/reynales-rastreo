'use client';
import { useActionState } from 'react';
import { guardarDatosMotor } from './acciones';
import CamposMotor, { type DatosMotor } from './CamposMotor';

/** Corrige los datos del motor de un ESP32 ya dado de alta. */
export default function FormularioDatosMotor({ id, hoy, datos }: { id: string; hoy: string; datos: DatosMotor }) {
  const [estado, enviar, pendiente] = useActionState(guardarDatosMotor, null);
  const falta = datos.horometro_placa_h == null;
  return (
    <details className="cc-motor" open={falta}>
      <summary>{falta ? 'Cargar datos del motor' : `Motor: ${String(datos.horometro_placa_h).replace('.', ',')} h de placa`}</summary>
      <form action={enviar} className="cc-alta">
        <input type="hidden" name="id" value={id} />
        <CamposMotor hoy={hoy} datos={datos} />
        <button className="boton secundario" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar datos del motor'}</button>
        {estado && <div className={estado.ok ? 'cc-ayuda' : 'mensaje-error'} role={estado.ok ? 'status' : 'alert'}>{estado.mensaje}</div>}
      </form>
    </details>
  );
}
