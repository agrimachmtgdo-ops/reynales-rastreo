'use client';
import { useActionState, useState } from 'react';
import { ESTADO_DISPOSITIVO, estadosSiguientes, type EstadoDispositivo } from '@/lib/dispositivos';
import { cambiarEstadoDispositivo } from './acciones';

/** Gerencia o administrador: cambia el estado de servicio de un dispositivo. Solo la puesta en servicio lo vuelve oficial. */
export default function FormularioEstado({ id, estado, activo, responsables }: {
  id: string; estado: EstadoDispositivo; activo: boolean; responsables: { id: string; nombre: string }[];
}) {
  const [resultado, enviar, pendiente] = useActionState(cambiarEstadoDispositivo, null);
  const [nuevo, setNuevo] = useState<EstadoDispositivo | ''>('');
  return (
    <details className="cc-motor">
      <summary>Cambiar estado</summary>
      <form action={enviar} className="cc-alta">
        <input type="hidden" name="id" value={id} />
        <label>Estado nuevo
          <select name="estado" required value={nuevo} onChange={(e) => setNuevo(e.target.value as EstadoDispositivo)}>
            <option value="">Elija</option>
            {estadosSiguientes(estado, activo).map((e) => <option key={e} value={e}>{ESTADO_DISPOSITIVO[e].texto}</option>)}
          </select>
        </label>
        {nuevo === 'instalado_por_validar' && <label>Instalado en la máquina el<input type="datetime-local" name="instalado_en" required /></label>}
        {nuevo === 'operativo_validado' && (<>
          <p className="cc-ayuda">Desde la activación, lo que mida será oficial. Lo anterior queda como lectura de prueba.</p>
          <label>Lectura inicial del horómetro (h)<input name="lectura_inicial" inputMode="decimal" required placeholder="Ej. 12345,5" /></label>
          <label>Responsable de la validación
            <select name="validado_por" required defaultValue="">
              <option value="">Elija</option>
              {responsables.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}
            </select>
          </label>
        </>)}
        {nuevo && <label>{nuevo === 'operativo_validado' ? 'Cómo se comprobó la lectura contra la máquina' : nuevo === 'instalado_por_validar' ? 'Nota (opcional)' : 'Motivo'}
          <textarea name="motivo" rows={2} maxLength={500} required={nuevo !== 'instalado_por_validar'} minLength={nuevo === 'operativo_validado' ? 10 : undefined} /></label>}
        <button className="boton secundario" disabled={pendiente || !nuevo}>{pendiente ? 'Guardando…' : nuevo === 'operativo_validado' ? 'Confirmar puesta en servicio' : 'Guardar estado'}</button>
        {resultado && <div className={resultado.ok ? 'cc-ayuda' : 'mensaje-error'} role={resultado.ok ? 'status' : 'alert'}>{resultado.mensaje}</div>}
      </form>
    </details>
  );
}
