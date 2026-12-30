'use client';
import { useState } from 'react';
import { Aviso, Seccion, usarRegistro } from './comun';

/** Novedad breve del turno. Va a la bitácora, con señal o sin ella. */
export default function Novedad({ turnoId }: { turnoId: string }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const [nota, setNota] = useState('');
  return (
    <Seccion id="ot-novedad" titulo="Anotar una novedad">
      <form className="ot-novedad" onSubmit={(e) => {
        e.preventDefault();
        if (nota.trim().length < 2) return setAviso({ ok: false, texto: 'Escriba la novedad.' });
        if (registrar({ tipo: 'nota', nota: nota.trim() }, 'Nota', nota.trim())) setNota('');
      }}>
        <label>Qué pasó<textarea rows={2} maxLength={400} value={nota} required onChange={(e) => setNota(e.target.value)} /></label>
        <button type="submit" className="boton">Guardar novedad</button>
      </form>
      <Aviso a={aviso} />
    </Seccion>
  );
}
