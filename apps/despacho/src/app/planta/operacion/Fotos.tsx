'use client';
import { useState } from 'react';
import { ASUNTOS, type Asunto, type EvidenciaOp } from '@/lib/operacionTurno';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { cuentaDeLaPantalla } from '../cola';
import { achicar, descartarFoto, guardarFoto, reintentarFoto, useFotos } from '../fotos';
import { nuevoUid } from '../Teclado';
import { Aviso, Etiqueta, Seccion } from './comun';

/** Fotografías de respaldo. Salen del equipo cuando hay señal y se dan por guardadas solo cuando llegan completas. */
export default function Fotos({ turnoId, evidencias, puede }: { turnoId: string; evidencias: EvidenciaOp[]; puede: boolean }) {
  const enEquipo = useFotos(turnoId);
  const [asunto, setAsunto] = useState<Asunto | ''>(''); const [nota, setNota] = useState('');
  const [aviso, setAviso] = useState<{ ok: boolean; texto: string } | null>(null); const [ocupado, setOcupado] = useState(false);
  async function tomar(archivo: File | undefined) {
    if (!archivo) return;
    if (!asunto) return setAviso({ ok: false, texto: 'Elija primero de qué es la fotografía.' });
    setOcupado(true);
    try {
      const imagen = await achicar(archivo);
      if (imagen.size > 5_242_880) throw new Error('grande');
      await guardarFoto({ uid: nuevoUid(), turnoId, asunto, nota: nota.trim() || null, tomado_en: new Date().toISOString(), imagen });
      setAviso({ ok: true, texto: `Fotografía guardada en este equipo.${navigator.onLine ? ' Se está enviando.' : ' Saldrá cuando vuelva la señal.'}` }); setNota('');
    } catch { setAviso({ ok: false, texto: 'No se pudo guardar la fotografía en este equipo. Vuelva a tomarla.' }); }
    finally { setOcupado(false); }
  }
  const yo = cuentaDeLaPantalla()?.id;
  const pendientes = new Set(enEquipo.map((f) => f.uid)), llegadas = evidencias.filter((e) => !pendientes.has(e.uid));
  return (
    <Seccion id="ot-fotos" titulo="Fotografías de respaldo">
      {puede && <div className="ot-campos">
        <label>De qué es *<select value={asunto} onChange={(e) => setAsunto(e.target.value as Asunto)}><option value="">Elija</option>{Object.entries(ASUNTOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
        <label>Qué muestra<input value={nota} maxLength={300} onChange={(e) => setNota(e.target.value)} autoComplete="off" /></label>
        <label className="boton ot-foto">{ocupado ? 'Preparando' : 'Tomar o elegir la foto'}<input type="file" accept="image/*" capture="environment" disabled={ocupado} onChange={(e) => { void tomar(e.target.files?.[0]); e.target.value = ''; }} /></label></div>}
      <Aviso a={aviso} />
      {enEquipo.length + llegadas.length === 0 ? <p className="ayuda">Sin fotografías en este turno.</p> : (
        <ul className="ot-lista">
          {enEquipo.map((f) => (
            <li key={f.uid}><div className="ot-fila"><div><b>{ASUNTOS[f.asunto]}</b><small>{horaLaPaz(f.tomado_en)}{f.nota ? ` · ${f.nota}` : ''}{f.error ? ` · ${f.error}` : ''}</small></div>
              <Etiqueta clase={f.error ? 'rojo' : 'ambar'}>{f.usuario && yo && f.usuario !== yo ? `Espera a ${f.usuarioNombre ?? 'otra cuenta'}` : f.error ? 'Fallida' : 'Pendiente'}</Etiqueta>
              {f.error && <span className="ot-botones"><button type="button" className="boton" onClick={() => void reintentarFoto(f)}>Reintentar</button><button type="button" className="boton secundario" onClick={() => void descartarFoto(f.uid)}>Descartar</button></span>}</div></li>))}
          {llegadas.map((e) => <li key={e.uid}><div className="ot-fila"><div><b>{ASUNTOS[e.asunto]}</b><small>{horaLaPaz(e.tomado_en)} · {e.por ?? 'sin nombre'}{e.nota ? ` · ${e.nota}` : ''}</small></div><Etiqueta clase={e.confirmada ? 'verde' : 'ambar'}>{e.confirmada ? 'Confirmada' : 'No llegó completa'}</Etiqueta></div></li>)}
        </ul>)}
    </Seccion>
  );
}
