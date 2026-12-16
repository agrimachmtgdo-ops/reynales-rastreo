'use client';
import { useActionState } from 'react';
import { altaDispositivo } from './acciones';
import CamposMotor from './CamposMotor';

/** Alta de un ESP32: extrusora, código y datos del motor; muestra la clave una sola vez. */
export default function FormularioAlta({ equipos, hoy }: { equipos: { id: string; nombre: string }[]; hoy: string }) {
  const [estado, enviar, pendiente] = useActionState(altaDispositivo, null);
  return (
    <form action={enviar} className="rp-tarjeta cc-alta">
      <h2>Dar de alta un ESP32</h2>
      <label>Extrusora
        <select name="equipo_id" required defaultValue="">
          <option value="" disabled>Elija…</option>
          {equipos.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
        </select>
      </label>
      <label>Código del dispositivo
        <input name="codigo" required placeholder="EXT-001" maxLength={20} autoCapitalize="characters" />
      </label>
      <CamposMotor hoy={hoy} />
      <p className="cc-ayuda">Si el código ya existe para esa extrusora, se le genera una clave nueva y la anterior deja de servir.</p>
      <button className="boton" disabled={pendiente}>{pendiente ? 'Generando…' : 'Dar de alta'}</button>
      {estado && !estado.ok && <div className="mensaje-error">{estado.mensaje}</div>}
      {estado?.ok && (
        <div className="cc-clave" role="status">
          <p>{estado.mensaje}</p>
          <p>Dispositivo <strong>{estado.codigo}</strong></p>
          <code>{estado.clave}</code>
          {estado.aviso && <p className="mensaje-error">{estado.aviso}</p>}
        </div>
      )}
    </form>
  );
}
