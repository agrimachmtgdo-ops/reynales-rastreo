'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { PUNTOS_APERTURA, proximaLectura, rangoTexto, type ControlOp, type ListaApertura, type PuntoApertura, type TurnoOp } from '@/lib/operacionTurno';
import { anularOperacion } from '../accionesOperacion';
import { Aviso, CampoHora, Etiqueta, HoraDoble, Seccion, leerNumero, usarRegistro } from './comun';

function Lectura({ turnoId, c, cerrar }: { turnoId: string; c: ControlOp; cerrar: () => void }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const [valor, setValor] = useState(''); const [nota, setNota] = useState(''); const [hora, setHora] = useState('');
  const v = leerNumero(valor), fuera = v != null && ((c.minimo != null && v < c.minimo) || (c.maximo != null && v > c.maximo));
  return (
    <form className="ot-form" onSubmit={(e) => {
      e.preventDefault();
      if (v == null) return setAviso({ ok: false, texto: 'Escriba la lectura.' });
      if (fuera && nota.trim().length < 5) return setAviso({ ok: false, texto: 'La lectura está fuera del rango autorizado: escriba qué se hizo.' });
      if (registrar({ tipo: 'op_control', control_id: c.id, valor: v, nota: nota.trim() || null, hora_real: hora || null }, `${c.nombre} · ${valor} ${c.unidad}`, c.equipo ?? '')) cerrar();
    }}>
      <div className="ot-campos">
        <label>Lectura en {c.unidad} *<input value={valor} inputMode="decimal" required onChange={(e) => setValor(e.target.value)} autoComplete="off" /></label>
        <CampoHora valor={hora} cambiar={setHora} />
        <label className="ot-ancho">{fuera ? 'Acción tomada *' : 'Nota'}<input value={nota} maxLength={300} required={fuera} onChange={(e) => setNota(e.target.value)} autoComplete="off" /></label>
      </div>
      {fuera && <p className="pt-alerta oro" role="status">Fuera del rango autorizado ({rangoTexto(c)}).</p>}
      <Aviso a={aviso} />
      <div className="ot-botones"><button type="submit" className="boton">Guardar</button><button type="button" className="boton secundario" onClick={cerrar}>Cancelar</button></div>
    </form>
  );
}

/** Controles técnicos vigentes de la línea. Los límites los aprueban Producción y Calidad: sin aprobar, solo se anota. */
export function ControlesTecnicos({ turnoId, d, ahora }: { turnoId: string; d: TurnoOp; ahora: number }) {
  const [abierto, setAbierto] = useState<string | null>(null);
  return (
    <Seccion id="ot-controles" titulo="Controles técnicos" plegada={!d.controles.length} estado={d.controles.length ? undefined : <small>Sin controles aprobados</small>}>
      {!d.controles.length && <p className="ayuda">Producción y Calidad todavía no configuraron controles para esta línea. Los límites y las frecuencias los aprueban ellos.</p>}
      {d.controles.length > 0 && <ul className="ot-lista">{d.controles.map((c) => {
        const l = d.lecturas.filter((x) => x.control_id === c.id && !x.anulado_en).at(-1), p = proximaLectura(c, d.lecturas, d.inicio, ahora);
        return (
          <li key={c.id}><div className="ot-fila"><div><b>{c.nombre}</b>{c.equipo ? ` · ${c.equipo}` : ''}<small>{c.instrumento} · {rangoTexto(c)}{c.frecuencia_min ? ` · cada ${c.frecuencia_min} min` : ' · sin frecuencia aprobada'}</small></div>
            <div>{l ? <><b>{Number(l.valor).toLocaleString('es-BO')} {c.unidad}</b> <Etiqueta clase={l.fuera ? 'ambar' : 'gris'}>{l.fuera ? 'Fuera de rango' : horaLaPaz(l.ocurrido_en)}</Etiqueta></> : <span>Sin lecturas</span>}
              {p && <small className={p.vencida ? 'ot-tarde' : undefined}>{p.vencida ? 'Tocaba a las' : 'Próxima a las'} {horaLaPaz(p.en)}</small>}</div>
            {d.puede && <button type="button" className="boton secundario" aria-expanded={abierto === c.id} onClick={() => setAbierto(abierto === c.id ? null : c.id)}>Anotar</button>}</div>
            {abierto === c.id && <Lectura turnoId={turnoId} c={c} cerrar={() => setAbierto(null)} />}</li>);
      })}</ul>}
      {d.lecturas.length > 0 && <details className="ot-historial"><summary>Lecturas del turno ({d.lecturas.length})</summary><ul>{d.lecturas.map((l) => (
        <li key={l.uid} className={l.anulado_en ? 'anulado' : undefined}><span><HoraDoble real={l.ocurrido_en} registro={l.registrado_en} /> <b>{l.nombre} {Number(l.valor).toLocaleString('es-BO')} {l.unidad}</b>{l.equipo ? ` · ${l.equipo}` : ''}</span>
          <small>{l.por ?? 'Sin nombre'} · rango de ese momento: {rangoTexto(l)}{l.nota ? ` · ${l.nota}` : ''}{l.anulado_en ? ` · anulado: ${l.motivo_anulacion}` : ''}</small>
          {d.puede && !l.anulado_en && <details className="ot-enlaces"><summary>Anular</summary><FormularioAccion accion={anularOperacion.bind(null, turnoId, l.uid)} boton="Anular lectura" claseBoton="boton secundario boton-chico" cancelar><label>Por qué se anula *<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" /></label></FormularioAccion></details>}</li>))}</ul></details>}
    </Seccion>
  );
}

/** Revisión de apertura: cinco puntos, conforme u observado. */
export function Apertura({ turnoId, lista, puede }: { turnoId: string; lista: ListaApertura | null; puede: boolean }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const [abierto, setAbierto] = useState(false);
  const [p, setP] = useState<Partial<Record<PuntoApertura, { estado: string; nota: string }>>>({});
  const claves = Object.keys(PUNTOS_APERTURA) as PuntoApertura[];
  const observados = lista ? claves.filter((k) => lista.puntos[k]?.estado === 'observado') : [];
  return (
    <Seccion id="ot-apertura" titulo="Revisión de apertura" estado={<Etiqueta clase={!lista || observados.length ? 'ambar' : 'verde'}>{!lista ? 'Pendiente' : observados.length ? `${observados.length} con observación` : 'Conforme'}</Etiqueta>}
      accion={puede ? <button type="button" className="boton secundario" aria-expanded={abierto} onClick={() => setAbierto(!abierto)}>{lista ? 'Revisar otra vez' : 'Hacer la revisión'}</button> : undefined}>
      {lista && !abierto && <p className="ot-resumen">Revisado a las {horaLaPaz(lista.ocurrido_en)} por {lista.por ?? 'sin nombre'}.{observados.map((k) => <span key={k}> <b>{PUNTOS_APERTURA[k]}:</b> {lista.puntos[k].nota}.</span>)}</p>}
      {abierto && (
        <form className="ot-form" onSubmit={(e) => {
          e.preventDefault();
          if (claves.some((k) => !p[k]?.estado)) return setAviso({ ok: false, texto: 'Marque los cinco puntos.' });
          if (claves.some((k) => p[k]!.estado === 'observado' && p[k]!.nota.trim().length < 3)) return setAviso({ ok: false, texto: 'Escriba qué se observó en cada punto observado.' });
          if (registrar({ tipo: 'op_lista', puntos: p }, 'Revisión de apertura')) { setAbierto(false); setP({}); }
        }}>
          {claves.map((k) => (
            <fieldset key={k} className="ot-opciones"><legend>{PUNTOS_APERTURA[k]}</legend>
              {[['conforme', 'Conforme'], ['observado', 'Con observación']].map(([v, t]) => <label key={v}><input type="radio" name={`ap-${k}`} checked={p[k]?.estado === v} onChange={() => setP({ ...p, [k]: { estado: v!, nota: p[k]?.nota ?? '' } })} /> {t}</label>)}
              {p[k]?.estado === 'observado' && <input aria-label={`Qué se observó en ${PUNTOS_APERTURA[k]}`} placeholder="Qué se observó" maxLength={300} value={p[k]!.nota} onChange={(e) => setP({ ...p, [k]: { estado: 'observado', nota: e.target.value } })} autoComplete="off" />}</fieldset>))}
          <Aviso a={aviso} />
          <div className="ot-botones"><button type="submit" className="boton">Guardar la revisión</button><button type="button" className="boton secundario" onClick={() => setAbierto(false)}>Cancelar</button></div>
        </form>)}
      {!abierto && <Aviso a={aviso} />}
    </Seccion>
  );
}
