'use client';
import { useState } from 'react';
import { aIso, errorToma, kilos, leer, momento, type MuestraLab } from '@/lib/analisis';
import { Dialogo, useGuardar } from './Marco';
import { CampoToma, Pie, useUid, type Toma } from './piezas';

export interface LoteMuestra { id: string; codigo: string; producto: string; kg: number; version: string; etapas: boolean }
/** Una muestra para Laboratorio: del conjunto, de una parte, de una fracción o contramuestra de otra. El lote y su producción vienen puestos. */
export default function FormaMuestraLote({ lote, contra, fraccion, tolerancia, cerrar, titulo }: { lote: LoteMuestra; contra?: MuestraLab; fraccion?: { id: string; nombre: string; kg: number; ubicacion: string }; tolerancia: number; cerrar: () => void; titulo?: string }) {
  const uid = useUid(); const guardar = useGuardar(); const [toma, setToma] = useState<Toma>({ en: '', ref: '', tardio: '' }), [f, setF] = useState({ cubre: '', kg: '', nota: '', etapa: '', motivo: '' }), [error, setError] = useState(''), [va, setVa] = useState(false);
  const pone = (k: keyof typeof f) => (e: { target: { value: string } }) => { setError(''); setF((x) => ({ ...x, [k]: e.target.value })); };
  const fijo = !!contra || !!fraccion;
  return <Dialogo titulo={titulo ?? (contra ? `Contramuestra de ${contra.codigo}` : fraccion ? `Muestra de la fracción ${fraccion.nombre}` : 'Muestra representativa')} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => {
    e.preventDefault(); if (va) return; const k = leer(f.kg);
    const m = errorToma(toma.en, toma.tardio, tolerancia) ?? (!toma.ref.trim() ? 'Escriba la referencia de la muestra.' : contra && Date.parse(aIso(toma.en)) <= Date.parse(contra.tomada_en) ? 'La contramuestra se toma después de la muestra observada.' : contra && f.motivo.trim().length < 5 ? 'Escriba el motivo de la contramuestra.'
      : !contra && lote.etapas && !f.etapa ? 'Elija la etapa de la muestra.' : !fijo && !f.cubre ? 'Indique qué cubre la muestra.' : f.cubre === 'parte' && (k === null || !Number.isFinite(k) || k <= 0 || k > lote.kg) ? `Escriba cuántos kilos cubre, hasta ${kilos(lote.kg)}.` : f.cubre === 'parte' && f.nota.trim().length < 5 ? 'Escriba qué parte del lote cubre.' : null);
    if (m) return setError(m); setVa(true);
    const r = await guardar('ana_muestra_registrar', { p_lote: lote.id, p_datos: { uid, referencia: toma.ref.trim(), tomada_en: aIso(toma.en), tardio_motivo: toma.tardio.trim() || null, version_lote: lote.version, etapa: f.etapa || null, cubre_lote: fijo ? null : f.cubre === 'todo', cobertura_nota: f.cubre === 'parte' ? f.nota.trim() : null, kg: f.cubre === 'parte' ? k : null, fraccion_id: fraccion?.id ?? null, contramuestra_de: contra?.id ?? null, motivo: f.motivo.trim() || null } }, contra ? 'Contramuestra registrada. La retención continúa hasta la resolución.' : 'Muestra registrada. Queda por enviar al laboratorio.');
    if (r) { setError(r); setVa(false); } else cerrar();
  }}>
    <p>{lote.codigo} · {lote.producto} · {fraccion ? `${fraccion.ubicacion} · ${kilos(fraccion.kg)}` : kilos(lote.kg)}</p>
    {contra && <div className="hint warn">Muestra observada {contra.codigo} · {momento(contra.tomada_en)}{contra.informe ? ` · ${contra.informe.numero}: ${contra.informe.fuera_limite.join(', ')}` : ''}</div>}
    <CampoToma v={toma} poner={(x) => { setError(''); setToma((y) => ({ ...y, ...x })); }} tolerancia={tolerancia} ocupado={va} />
    {lote.etapas && !contra && <label>Etapa *<select value={f.etapa} onChange={pone('etapa')}><option value="">Seleccionar</option><option value="inicio">Inicio</option><option value="medio">Medio</option><option value="final">Final</option></select></label>}
    {!fijo && <label>Qué cubre *<select value={f.cubre} onChange={pone('cubre')}><option value="">Seleccionar</option><option value="todo">Todo el conjunto · {kilos(lote.kg)}</option><option value="parte">Solo una parte</option></select></label>}
    {f.cubre === 'parte' && <div className="grid two"><label>Kilos que cubre *<input inputMode="decimal" value={f.kg} onChange={pone('kg')} /></label><label>Qué parte *<input maxLength={200} value={f.nota} placeholder="Turno, equipo o silo" onChange={pone('nota')} /></label></div>}
    {f.cubre === 'parte' && <p className="hint">Una muestra parcial no permite liberar el conjunto.</p>}
    {contra && <label>Motivo *<input maxLength={300} value={f.motivo} onChange={pone('motivo')} /></label>}
    <Pie error={error} va={va} volver={cerrar} boton={contra ? 'Registrar contramuestra' : 'Registrar muestra'} /></form></Dialogo>;
}
