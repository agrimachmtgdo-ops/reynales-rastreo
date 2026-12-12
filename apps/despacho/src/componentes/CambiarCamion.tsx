'use client';
import { useState } from 'react';
import type { CatalogosCamion } from '@/lib/catalogos';

/**
 * Campos de «Cambiar chofer o camión» (M3b, LOG-3): en un relevo solo cambia el chofer (misma empresa);
 * por avería la carga pasa a otro camión, que puede ser de otra empresa, con su precinto nuevo.
 */
export default function CambiarCamion({
  catalogos, transportistaActual, conductorActual, vehiculoActual, cargaCerrada,
}: {
  catalogos: CatalogosCamion;
  transportistaActual: string;
  conductorActual: string;
  vehiculoActual: string;
  /** Ya salió de fábrica: al pasar la carga se exige el precinto nuevo. */
  cargaCerrada: boolean;
}) {
  const [tipo, setTipo] = useState<'chofer' | 'camion'>('chofer');
  const [transportista, setTransportista] = useState(transportistaActual);
  const empresa = tipo === 'chofer' ? transportistaActual : transportista;
  const conductores = catalogos.conductores.filter((c) => c.transportista_id === empresa && c.id !== (tipo === 'chofer' ? conductorActual : ''));
  const vehiculos = catalogos.vehiculos.filter((v) => v.transportista_id === empresa && v.id !== vehiculoActual);
  return (
    <>
      <fieldset className="segmentos-tipo" style={{ border: 0, padding: 0, margin: '0 0 8px' }}>
        <legend className="etiqueta-campo">¿Qué cambia?</legend>
        <label style={{ marginRight: 16 }}>
          <input type="radio" name="tipo" value="chofer" checked={tipo === 'chofer'} onChange={() => setTipo('chofer')} /> Solo el chofer (relevo)
        </label>
        <label>
          <input type="radio" name="tipo" value="camion" checked={tipo === 'camion'} onChange={() => setTipo('camion')} /> Pasar la carga a otro camión (avería)
        </label>
      </fieldset>
      <div className="rejilla">
        {tipo === 'camion' && (
          <label>Empresa del camión nuevo
            <select value={transportista} onChange={(e) => setTransportista(e.target.value)}>
              {catalogos.transportistas.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
            </select>
          </label>
        )}
        {tipo === 'camion' && (
          <label>Camión nuevo
            <select name="vehiculo_id" required key={`v-${empresa}`} defaultValue="">
              <option value="" disabled>Elegir…</option>
              {vehiculos.map((v) => <option key={v.id} value={v.id}>{v.nombre}</option>)}
            </select>
          </label>
        )}
        <label>{tipo === 'chofer' ? 'Chofer que sigue el viaje' : 'Chofer del camión nuevo'}
          <select name="conductor_id" required key={`c-${empresa}-${tipo}`} defaultValue="">
            <option value="" disabled>Elegir…</option>
            {conductores.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
          </select>
        </label>
        {tipo === 'camion' && cargaCerrada && (
          <label>Precinto nuevo
            <input name="precinto_nuevo" required maxLength={60} autoComplete="off" placeholder="Ej. 004513" />
          </label>
        )}
      </div>
      <label>Motivo (queda en el historial)
        <input name="motivo" required minLength={5} maxLength={300}
          placeholder={tipo === 'chofer' ? 'Ej. relevo de turno en Caracollo' : 'Ej. avería de motor en Patacamaya'} />
      </label>
      <p className="ayuda">
        El viaje, la carga, los lotes y el peso siguen iguales. El código del chofer anterior deja de servir: después
        genere el código nuevo en «Acceso del chofer».
      </p>
    </>
  );
}
