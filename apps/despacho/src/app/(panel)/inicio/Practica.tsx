'use client';
import { useState } from 'react';
import { CAUSAS, PASOS_CONTEO, PREVIOS, abrirConteo, anotar, aprobar, conciliar, diferencia, discrepan, marcar, practicaNueva, type Practica } from '@/lib/panel/conteoFisico';
import { cifra } from '@/lib/panel/modelo';

/** Práctica del conteo con un lote inventado. Vive en la memoria de esta pestaña: no abre un conteo, no anota, no aprueba y se borra al recargar. */
const LOTE = { codigo: 'PRACTICA-01', saco: 50, libros: 400 }, PERSONAS = ['Equipo A', 'Equipo B', 'Administración', 'Gerencia'];
const kg = (sacos: number) => cifra(sacos * LOTE.saco, 'kg');
export default function PracticaConteo() {
  const [p, setP] = useState<Practica>(practicaNueva), [sacos, setSacos] = useState(''), [equipo, setEquipo] = useState(PERSONAS[0]!), [causa, setCausa] = useState<string>(CAUSAS[0]), [respaldo, setRespaldo] = useState(false), [quien, setQuien] = useState(PERSONAS[2]!);
  const contado = p.lecturas[0]?.sacos ?? null, dif = p.paso >= 2 && !discrepan(p) ? diferencia(contado === null ? null : contado * LOTE.saco, LOTE.libros * LOTE.saco) : null;
  const elegir = (t: string, v: string, poner: (x: string) => void, xs: readonly string[]) => <label>{t}<select value={v} onChange={(e) => poner(e.target.value)}>{xs.map((x) => <option key={x}>{x}</option>)}</select></label>;
  const leer = () => { const s = anotar(p, { equipo, sacos: sacos.trim() === '' ? NaN : Number(sacos) }); setP(s); if (!s.aviso) { setSacos(''); setEquipo(PERSONAS[1]!); } };
  return (
    <details className="pg-estado pi-practica">
      <summary><strong>Practicar un conteo</strong><span>Con un lote inventado; no guarda nada</span></summary>
      <p className="pg-nota">El lote {LOTE.codigo} no existe. Sirve para ver el recorrido: preparar, contar dos veces sin ver saldos, comparar y que apruebe otra persona. Se borra al recargar.</p>
      <ol className="pi-pasos">{PASOS_CONTEO.map((x, i) => <li key={x} aria-current={p.paso === i ? 'step' : undefined} className={i < p.paso ? 'hecho' : undefined}><span aria-hidden="true">{i < p.paso ? '✓' : i + 1}</span> {x}</li>)}</ol>
      <div aria-live="polite">{p.aviso && <p className="aviso-alerta" role="alert">{p.aviso}</p>}</div>
      {p.paso === 0 && <fieldset className="pc-simular"><legend>Preparación</legend>{PREVIOS.map((x, i) => <label key={x} className="pi-casilla"><input type="checkbox" checked={p.previos[i]} onChange={(e) => setP(marcar(p, i, e.target.checked))} />{x}</label>)}<button type="button" className="boton" onClick={() => setP(abrirConteo(p))}>Empezar a contar</button></fieldset>}
      {p.paso === 1 && <fieldset className="pc-simular"><legend>{p.lecturas.length ? 'Segundo conteo, otro equipo' : 'Primer conteo'}</legend>
        <p className="pg-nota">Lote {LOTE.codigo}, sacos de {LOTE.saco} kg. Aquí no se ve el saldo{p.lecturas.length ? ' ni lo que contó el primer equipo' : ''}.</p>
        <div className="rg-campos">{elegir('Quién cuenta', equipo, setEquipo, PERSONAS)}<label>Sacos contados<input type="number" inputMode="numeric" min="0" step="1" value={sacos} onChange={(e) => setSacos(e.target.value)} /></label></div>
        <button type="button" className="boton" onClick={leer}>Anotar este conteo</button></fieldset>}
      {p.paso === 2 && <fieldset className="pc-simular"><legend>Conciliación</legend>
        <dl><div className="rg-renglon"><dt>Primer conteo</dt><dd>{p.lecturas[0]!.equipo}, {kg(p.lecturas[0]!.sacos)}</dd></div><div className="rg-renglon"><dt>Segundo conteo</dt><dd>{p.lecturas[1]!.equipo}, {kg(p.lecturas[1]!.sacos)}</dd></div>{dif && <><div className="rg-renglon"><dt>En libros al corte</dt><dd>{kg(LOTE.libros)}</dd></div><div className="rg-renglon"><dt>Diferencia</dt><dd>{dif.kg === 0 ? 'Ninguna' : `${cifra(dif.kg!, 'kg')}, ${cifra(dif.pct!, '%')}`}</dd></div></>}</dl>
        {discrepan(p) ? <p>Los dos equipos contaron distinto. Se guardan las dos lecturas y se verifica en planta: no se promedia ni se elige la que se parece a los libros.</p> : <>
          {dif?.kg !== 0 && <div className="rg-campos">{elegir('Causa', causa, setCausa, CAUSAS)}</div>}
          {dif?.kg !== 0 && <label className="pi-casilla"><input type="checkbox" checked={respaldo} onChange={(e) => setRespaldo(e.target.checked)} />Hay un documento que respalda la diferencia</label>}
          <button type="button" className="boton" onClick={() => setP(conciliar(p, { causa, preparo: 'Almacenes', respaldo }, LOTE.libros))}>Pasar a aprobación</button></>}</fieldset>}
      {p.paso === 3 && <fieldset className="pc-simular"><legend>Aprobación</legend><p>{p.causa}. Lo preparó {p.preparo}.</p><div className="rg-campos">{elegir('Quién aprueba', quien, setQuien, PERSONAS)}</div><button type="button" className="boton" onClick={() => setP(aprobar(p, quien))}>Aprobar en la práctica</button></fieldset>}
      {p.paso === 4 && <p role="status"><strong>Práctica terminada.</strong> Aprobó {p.aprobo}, que no contó ni preparó el caso. En la planta, el ajuste sería otro documento: el conteo nunca cambia un saldo por sí solo.</p>}
      {(p.paso > 0 || p.previos.some(Boolean)) && <button type="button" className="boton secundario" onClick={() => { setP(practicaNueva()); setSacos(''); setEquipo(PERSONAS[0]!); setRespaldo(false); setCausa(CAUSAS[0]); setQuien(PERSONAS[2]!); }}>Empezar de nuevo</button>}
    </details>
  );
}
