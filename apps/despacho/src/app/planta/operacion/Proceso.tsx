'use client';
import { useState } from 'react';
import { METODO_PROCESO, textoHeredado, type EtapaOp, type MetodoProceso, type Momento } from '@/lib/operacionTurno';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { Aviso, CampoHora, Etiqueta, Seccion, kg, leerNumero, usarRegistro } from './comun';

const MOMENTO: Record<Momento, string> = { apertura: 'Al recibir', cierre: 'Al entregar' };

function Formulario({ turnoId, etapa, momento, cerrar }: { turnoId: string; etapa: EtapaOp; momento: Momento; cerrar: () => void }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const h = momento === 'apertura' ? etapa.heredado : null;
  const [metodo, setMetodo] = useState<MetodoProceso | ''>(''); const [k, setK] = useState(''); const [nota, setNota] = useState(''); const [hora, setHora] = useState('');
  const conKg = metodo === 'medido' || metodo === 'estimado';
  return (
    <form className="ot-form" onSubmit={(e) => {
      e.preventDefault();
      if (!metodo) return setAviso({ ok: false, texto: 'Elija cómo se conoce la cantidad.' });
      const n = leerNumero(k);
      if (conKg && !(Number(n) > 0)) return setAviso({ ok: false, texto: 'Escriba los kilos. Si no queda nada, elija «Vacío confirmado».' });
      if ((metodo === 'estimado' || metodo === 'vacio') && nota.trim().length < 3) return setAviso({ ok: false, texto: metodo === 'vacio' ? 'Escriba cómo comprobó que está vacío.' : 'Escriba en qué se basa la estimación.' });
      if (registrar({ tipo: 'op_proceso', etapa_id: etapa.id, momento, metodo, kg: conKg ? n : null, nota: nota.trim() || null, hora_real: hora || null }, `${etapa.nombre} ${MOMENTO[momento].toLowerCase()} · ${conKg ? kg(n) : METODO_PROCESO[metodo].toLowerCase()}`)) cerrar();
    }}>
      <h3>{etapa.nombre} · {MOMENTO[momento].toLowerCase()}</h3>
      <fieldset className="ot-opciones"><legend>Cómo se conoce la cantidad *</legend>
        {(Object.keys(METODO_PROCESO) as MetodoProceso[]).map((m) => <label key={m}><input type="radio" name={`metodo-${etapa.id}`} checked={metodo === m} onChange={() => setMetodo(m)} /> {METODO_PROCESO[m]}</label>)}</fieldset>
      <div className="ot-campos">
        {conKg && <label>Kilos *<input value={k} inputMode="decimal" required onChange={(e) => setK(e.target.value)} autoComplete="off" /></label>}
        {metodo && metodo !== 'sin_medir' && <CampoHora valor={hora} cambiar={setHora} />}
        {metodo && <label className="ot-ancho">{metodo === 'estimado' ? 'Fundamento *' : metodo === 'vacio' ? 'Cómo se comprobó *' : 'Nota'}<input value={nota} maxLength={300} onChange={(e) => setNota(e.target.value)} autoComplete="off" /></label>}
      </div>
      {h && h.kg != null && <button type="button" className="boton secundario boton-chico" onClick={() => { setMetodo(h.metodo === 'vacio' ? 'vacio' : 'estimado'); setK(String(h.kg).replace('.', ',')); setNota(`Recibido del turno anterior: ${textoHeredado(h)}`.slice(0, 300)); }}>Usar lo que dejó el turno anterior</button>}
      {metodo === 'sin_medir' && <p className="ayuda">Sin medir no es cero: el balance queda incompleto hasta medirlo o justificarlo.</p>}
      <Aviso a={aviso} />
      <div className="ot-botones"><button type="submit" className="boton">Guardar</button><button type="button" className="boton secundario" onClick={cerrar}>Cancelar</button></div>
    </form>
  );
}

/** Producto en proceso por etapa, al recibir y al entregar, con la procedencia de lo que dejó el turno anterior. */
export default function Proceso({ turnoId, etapas, puede }: { turnoId: string; etapas: EtapaOp[]; puede: boolean }) {
  const [form, setForm] = useState<{ etapa: string; momento: Momento } | null>(null);
  if (!etapas.length) return null;
  const falta = etapas.filter((e) => !e.declarado.apertura).length;
  return (
    <Seccion id="ot-proceso" titulo="Producto en proceso" plegada estado={<Etiqueta clase={falta ? 'ambar' : 'verde'}>{falta ? `Falta declarar ${falta} de ${etapas.length} al recibir` : 'Declarado al recibir'}</Etiqueta>}>
      <ul className="ot-etapas">{etapas.map((e) => (
        <li key={e.id}><div className="ot-etapa-cabeza"><h3>{e.nombre}</h3><small>Recibido: {textoHeredado(e.heredado)}</small></div>
          <div className="ot-momentos">{(['apertura', 'cierre'] as const).map((m) => {
            const x = e.declarado[m];
            return (
              <div key={m}><small>{MOMENTO[m]}</small>
                {x ? <span><b>{x.metodo === 'sin_medir' ? 'Sin medir' : x.metodo === 'vacio' ? 'Vacío confirmado' : kg(x.kg)}</b> <Etiqueta clase={x.metodo === 'sin_medir' ? 'ambar' : 'verde'}>{METODO_PROCESO[x.metodo]}</Etiqueta><small>{horaLaPaz(x.ocurrido_en)} · {x.por ?? 'sin nombre'}{x.fundamento ? ` · ${x.fundamento}` : ''}</small></span> : <span>Sin declarar</span>}
                {puede && <button type="button" className="boton secundario" aria-expanded={form?.etapa === e.id && form.momento === m} aria-label={`${x ? 'Cambiar' : 'Declarar'} ${e.nombre} ${MOMENTO[m].toLowerCase()}`} onClick={() => setForm({ etapa: e.id, momento: m })}>{x ? 'Cambiar' : 'Declarar'}</button>}
              </div>);
          })}</div>
          {form?.etapa === e.id && <Formulario key={form.momento} turnoId={turnoId} etapa={e} momento={form.momento} cerrar={() => setForm(null)} />}
        </li>))}</ul>
    </Seccion>
  );
}
