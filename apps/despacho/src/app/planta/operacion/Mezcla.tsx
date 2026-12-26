'use client';
import { useState } from 'react';
import { METODO_CONSUMO, leerIngrediente, type Mezcla as DatosMezcla } from '@/lib/operacionTurno';
import type { SiloConsumo } from '../RegistrarEvento';
import { Aviso, CampoHora, Etiqueta, HoraDoble, Seccion, kg, leerNumero, useAbrir, usarRegistro } from './comun';

/** Silo de ingredientes, sin saldos. */
export interface SiloIngrediente { id: string; codigo: string; nombre?: string | null; lotes: { id: string; codigo: string; producto: string; clase: string }[] }

export function FormularioIngrediente({ turnoId, silos, jefe, formula, cerrar }: { turnoId: string; silos: SiloIngrediente[]; jefe: string; formula: string | null; cerrar: () => void }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const [silo, setSilo] = useState(silos.length === 1 ? silos[0]!.id : '');
  const [lote, setLote] = useState('');
  const [metodo, setMetodo] = useState('');
  const [k, setK] = useState(''); const [n, setN] = useState(''); const [peso, setPeso] = useState('');
  const [fundamento, setFundamento] = useState(''); const [hora, setHora] = useState(''); const [quien, setQuien] = useState('');
  const s = silos.find((x) => x.id === silo), lotes = (s?.lotes ?? []).filter((l) => l.clase === 'aditivo');
  const porUnidad = metodo === 'sacos' || metodo === 'big_bags';
  const total = porUnidad && leerNumero(n) && leerNumero(peso) ? leerNumero(n)! * leerNumero(peso)! : null;
  return (
    <form className="ot-form" onSubmit={(e) => {
      e.preventDefault();
      const r = leerIngrediente({ kg: leerNumero(k), metodo, unidades: leerNumero(n), peso: leerNumero(peso), fundamento, silo });
      if (!r.ok) return setAviso({ ok: false, texto: r.mensaje });
      const nombre = lotes.find((l) => l.id === lote)?.producto ?? lotes[0]?.producto ?? s?.codigo ?? 'Ingrediente';
      if (registrar({
        tipo: 'op_ingrediente', clase: 'aditivo', silo_id: silo, lote_id: lote || null, kg: r.kg, metodo: r.metodo, hora_real: hora || null, nota: quien.trim() ? `Incorporó ${quien.trim()}` : null,
      }, `${nombre} · ${kg(r.kg)}`, `${s?.codigo ?? ''} · ${METODO_CONSUMO[metodo]?.toLowerCase()}`)) cerrar();
    }}>
      <h3>Incorporar un ingrediente</h3>
      <div className="ot-campos">
        <label>Ingrediente y ubicación *<select value={silo} required onChange={(e) => { setSilo(e.target.value); setLote(''); }}><option value="">Elija</option>
          {silos.map((x) => <option key={x.id} value={x.id}>{[...new Set(x.lotes.filter((l) => l.clase === 'aditivo').map((l) => l.producto))].join(', ') || x.nombre || x.codigo} · {x.codigo}</option>)}</select></label>
        <label>Lote<select value={lote} onChange={(e) => setLote(e.target.value)} disabled={!s}><option value="">El más antiguo disponible</option>{lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo}</option>)}</select></label>
        <label>Cómo se conoce la cantidad *<select value={metodo} required onChange={(e) => setMetodo(e.target.value)}><option value="">Elija</option>
          {['pesado', 'sacos', 'big_bags', 'estimado', 'sin_respaldo'].map((m) => <option key={m} value={m}>{METODO_CONSUMO[m]}</option>)}</select></label>
        {porUnidad ? <>
          <label>{metodo === 'sacos' ? 'Sacos' : 'Big bags'} *<input value={n} inputMode="decimal" required onChange={(e) => setN(e.target.value)} autoComplete="off" /></label>
          <label>Kilos de cada uno *<input value={peso} inputMode="decimal" required onChange={(e) => setPeso(e.target.value)} autoComplete="off" />{total != null && <small>Total: {kg(total)}</small>}</label>
        </> : <label>Kilos *<input value={k} inputMode="decimal" required onChange={(e) => setK(e.target.value)} autoComplete="off" /></label>}
        <CampoHora valor={hora} cambiar={setHora} />
        <label>Quién lo incorporó<input value={quien} maxLength={80} placeholder="Nombre del operador" onChange={(e) => setQuien(e.target.value)} autoComplete="off" /></label>
        {(metodo === 'estimado' || metodo === 'sin_respaldo') && <label className="ot-ancho">{metodo === 'estimado' ? 'En qué se basa *' : 'Qué se buscó y por qué no hay respaldo *'}<input value={fundamento} required minLength={10} maxLength={300} onChange={(e) => setFundamento(e.target.value)} autoComplete="off" /></label>}
      </div>
      <p className="ayuda">Una sola vez para toda la línea: las extrusoras reciben la misma mezcla. Responsable del turno: {jefe}. {formula ? `Fórmula: ${formula}.` : 'Sin fórmula elegida en el turno.'}</p>
      <Aviso a={aviso} />
      <div className="ot-botones"><button type="submit" className="boton">Guardar</button><button type="button" className="boton secundario" onClick={cerrar}>Cancelar</button></div>
    </form>
  );
}

/** Mezcla común de la línea. Lo registrado y lo calculado van separados para no sumarlos dos veces. */
export default function Mezcla({ turnoId, m, silos, jefe, puede }: { turnoId: string; m: DatosMezcla; silos: SiloConsumo[]; jefe: string; puede: boolean }) {
  const [abierto, setAbierto] = useState(false);
  useAbrir('ot-mezcla:nuevo', () => setAbierto(true));
  const formula = m.formula ? `${m.formula.codigo} v${m.formula.version}` : null;
  return (
    <Seccion id="ot-mezcla" titulo="Mezcla común y materia prima" estado={<small>{formula ? `Fórmula vigente ${formula}${m.formula!.elegida ? '' : ' (la única aprobada)'}` : 'Sin fórmula vigente que comparar'}</small>}
      accion={puede ? <button type="button" className="boton" aria-expanded={abierto} onClick={() => setAbierto(!abierto)}>Incorporar ingrediente</button> : undefined}>
      {abierto && puede && <FormularioIngrediente turnoId={turnoId} silos={silos} jefe={jefe} formula={formula} cerrar={() => setAbierto(false)} />}
      <dl className="ab-cifras">
        <div><dt>Registrado por el jefe</dt><dd>{kg(m.incorporado_kg)}</dd></div>
        <div><dt>Soya calculada</dt><dd>{m.soya_calculada_kg == null ? 'Sin datos suficientes' : kg(m.soya_calculada_kg, 0)}</dd></div>
        {m.his_ext.estado !== 'no_aplica' && <div className={m.his_ext.estado === 'pendiente' || m.his_ext.estado === 'sin_respaldo' ? 'oro' : undefined}><dt>HIS-EXT del turno</dt><dd>{m.his_ext.estado === 'pendiente' ? 'Pendiente de declaración' : m.his_ext.estado === 'no_utilizado' ? 'No se utilizó' : kg(m.his_ext.consumo_kg)}</dd></div>}
        <div><dt>Mezcla total</dt><dd>{m.mezcla_kg == null ? 'Sin datos suficientes' : kg(m.mezcla_kg, 0)}</dd></div>
      </dl>
      {!m.suficiente && <p className="ayuda">Las proporciones aparecen cuando hay horas por extrusora guardadas en el turno. No se calculan con el tiempo que lleva abierto.</p>}
      {m.proporciones.length > 0 && (
        <div className="tabla-desplazable"><table className="ot-tabla"><thead><tr><th>Ingrediente</th><th>Registrado</th><th>En la mezcla</th><th>Fórmula</th><th>Desviación</th></tr></thead>
          <tbody>{m.proporciones.map((p) => (
            <tr key={p.ingrediente}><td>{p.ingrediente}</td><td data-t="Registrado">{kg(p.kg)}</td><td data-t="En la mezcla">{p.pct == null ? '—' : `${p.pct.toLocaleString('es-BO')} %`}</td><td data-t="Fórmula">{p.formula_pct == null ? 'No está en la fórmula' : `${Number(p.formula_pct).toLocaleString('es-BO')} %`}</td>
              <td data-t="Desviación">{p.desviacion_pts == null ? '—' : <Etiqueta clase={p.fuera ? 'ambar' : 'verde'}>{p.desviacion_pts > 0 ? '+' : ''}{p.desviacion_pts.toLocaleString('es-BO')} puntos{p.fuera ? ', fuera de tolerancia' : ''}</Etiqueta>}</td></tr>))}</tbody></table></div>
      )}
      {m.registros.length > 0 && (
        <details className="ot-historial" open={m.registros.length <= 3 || undefined}><summary>Incorporaciones ({m.registros.length})</summary>
          <ul>{m.registros.map((r) => (
            <li key={r.uid}><span><HoraDoble real={r.hora} registro={r.registrado_en} /> <b>{r.ingrediente} · {kg(r.kg)}</b> · {r.ubicacion ?? 'sin ubicación'}{r.lotes.length ? ` · ${r.lotes.length === 1 ? 'lote' : 'lotes'} ${r.lotes.join(', ')}` : ''}</span>
              <small>{r.metodo ? METODO_CONSUMO[r.metodo] ?? r.metodo : 'Falta indicar el método'}{r.unidades ? ` (${Number(r.unidades).toLocaleString('es-BO')} × ${kg(r.peso_unidad_kg)})` : ''}{r.fundamento ? ` · ${r.fundamento}` : ''} · {r.responsable ?? 'sin responsable'}{r.nota ? ` · ${r.nota}` : ''} · {r.formula ? `fórmula ${r.formula}` : 'sin fórmula elegida'}</small></li>))}</ul></details>)}
    </Seccion>
  );
}
