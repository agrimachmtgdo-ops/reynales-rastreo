'use client';
import FormularioAccion from './FormularioAccion';
import { Req } from './Obligatorio';
import ArchivoErp from '@/app/(panel)/erp/ArchivoErp';
import { agregarEvidencia, registrarSalidaOcurrida } from '@/app/porteria/salidas';
import { campoDeHora } from '@/lib/calidadSalidas';
import './salidas.css';

/** Registro de una salida que ya ocurrió: con su hora real, responsable, motivo y evidencia. Queda sin autorización. */
export function FormularioSalida({ asignacion, nota, placa, conductor, desde, hasta, anterior = false }: {
  asignacion?: string; nota?: string; placa?: string | null; conductor?: string | null; desde?: string | null; hasta?: string | null; anterior?: boolean;
}) {
  return (
    <FormularioAccion accion={registrarSalidaOcurrida} boton={anterior ? 'Abrir el expediente' : 'Registrar la salida ocurrida'} claseBoton={anterior ? 'boton' : 'boton peligro'} clase="formulario-salida">
      <input type="hidden" name="asignacion" value={asignacion ?? ''} /><input type="hidden" name="nota" value={nota ?? ''} />
      {anterior ? <input type="hidden" name="anterior" value="si" /> : (
        <>
          <p>Es el registro de un hecho: la salida queda sin autorización y se abre su pendiente de regularización.</p>
          {nota && <label><span className="etiqueta-campo">Placa <Req /></span><input name="placa" required maxLength={12} autoCapitalize="characters" defaultValue={placa ?? ''} /></label>}
          {nota && <label><span className="etiqueta-campo">Conductor o quien retiró <Req /></span><input name="conductor" required maxLength={80} defaultValue={conductor ?? ''} /></label>}
          <label><span className="etiqueta-campo">Fecha y hora en que salió <Req /></span>
            <input type="datetime-local" name="salida_efectiva" required min={campoDeHora(desde) || undefined} max={campoDeHora(hasta) || undefined} /></label>
          <label><span className="etiqueta-campo">Responsable de la salida <Req /></span><input name="responsable" required minLength={3} maxLength={120} placeholder="Quién la dispuso o la dejó pasar" /></label>
          <label><span className="etiqueta-campo">Qué pasó <Req /></span><textarea name="motivo" required minLength={10} maxLength={500} rows={3} /></label>
        </>
      )}
      <ArchivoErp carpeta="salidas" nombre="evidencia" etiqueta="Foto o documento" ayuda="Si no la tiene, la salida se registra igual y queda señalada: sin evidencia no se puede cerrar." />
    </FormularioAccion>
  );
}

export function FormularioEvidencia({ id }: { id: string }) {
  return (
    <FormularioAccion accion={agregarEvidencia.bind(null, id)} boton="Agregar evidencia" claseBoton="boton secundario" clase="formulario-salida">
      <ArchivoErp carpeta="salidas" nombre="evidencia" etiqueta="Foto o documento" obligatorio />
      <label><span className="etiqueta-campo">Qué muestra</span><input name="nota" maxLength={300} /></label>
    </FormularioAccion>
  );
}
