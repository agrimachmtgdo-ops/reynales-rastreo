'use client';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { CONFIRMADO, ESTADO_COLA, estadoDeCola } from '@/lib/colaPlanta';
import { cuentaDeLaSesion, marchaDeCopia, puedeRecuperar, type CopiaTurno, type Recuperacion } from '@/lib/copiaTurno';
import { ACCION, ESTADO_MAQUINA, accionesPosibles, duracion, estadoMaquina, marchaConCola, type AccionMarcha } from '@/lib/operacionTurno';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { fechaHoraBo } from '@/lib/fechas';
import { fijarCuenta, fijarRecuperado, useCola, useConfirmados } from '../planta/cola';
import { borrarCopia, copiaGuardada } from '../planta/copiaTurno';
import { FormularioMarcha, VERBO } from '../planta/operacion/Maquinas';
import { FormularioIngrediente } from '../planta/operacion/Mezcla';
import Novedad from '../planta/operacion/Novedad';
import { Etiqueta, Seccion } from '../planta/operacion/comun';
import BotonReintentar from './BotonReintentar';
import '../planta/operacion/operacionTurno.css';

const MOTIVO: Record<Exclude<Recuperacion, { ok: true }>['motivo'], string> = {
  sin_copia: 'Este dispositivo no tiene un turno abierto para continuar sin señal.',
  sin_sesion: 'La sesión de este dispositivo se cerró: sin señal no se puede comprobar quién es. Anote en papel y regístrelo al volver la señal.',
  otra_cuenta: 'El turno guardado es de otra cuenta. Sin señal no se puede cambiar de cuenta.',
  vencido: 'El permiso para continuar el turno sin señal ya venció. Anote en papel y regístrelo al volver la señal.',
};
const enPlanta = () => /^\/(planta|produccion)(\/|$)/.test(window.location.pathname);

/** Lo que este dispositivo guarda sin señal, dicho sin tecnicismos. */
function Protegidos({ cuantos }: { cuantos: number }) {
  return (
    <div className="sin-conexion-protege">
      <p><strong>{cuantos ? `${cuantos === 1 ? 'Hay 1 registro guardado' : `Hay ${cuantos} registros guardados`} en este dispositivo.` : 'No hay registros esperando en este dispositivo.'}</strong> Se envían solos, una sola vez, cuando vuelva la señal y con la misma cuenta. No borre los datos del navegador hasta entonces.</p>
      <ul>
        <li>Protegidos sin señal: marcha y paradas, ingredientes, novedades y fotografías ya guardadas.</li>
        <li>Necesitan señal: abrir, entregar, recibir, firmar, cerrar y aprobar un turno.</li>
        <li>El PIN nunca se guarda en el dispositivo.</li>
      </ul>
    </div>
  );
}

function Turno({ t, cuenta, salir }: { t: CopiaTurno; cuenta: string; salir: () => void }) {
  const toda = useCola(), cola = useMemo(() => toda.filter((x) => x.turnoId === t.turno_id), [toda, t.turno_id]);
  const confirmados = useConfirmados().filter((x) => x.turnoId === t.turno_id).slice(0, 5);
  const marcha = useMemo(() => marchaConCola(marchaDeCopia(t), cola, t.equipos), [t, cola]);
  const [ahora, setAhora] = useState(() => Date.now());
  const [form, setForm] = useState<{ equipo: string; accion: AccionMarcha } | null>(null), [ingrediente, setIngrediente] = useState(false);
  useEffect(() => { const r = window.setInterval(() => setAhora(Date.now()), 30_000); return () => window.clearInterval(r); }, []);
  const vencido = Date.parse(t.vence) <= ahora;
  return (
    <div className="ot sin-conexion-turno">
      <div className="ot-cabeza"><h1>{t.linea} · {t.turno}</h1><Etiqueta clase="ambar">Sin conexión</Etiqueta></div>
      <p className="ayuda">Turno de {horaLaPaz(t.inicio)} a {horaLaPaz(t.fin)}, recuperado en este dispositivo. Copia de las {horaLaPaz(t.guardado)}; puede anotar aquí hasta el {fechaHoraBo(t.vence)}.</p>
      {vencido ? <p className="mensaje-aviso" role="alert">{MOTIVO.vencido}</p> : <>
        <Seccion id="rt-maquinas" titulo={t.equipos.length === 1 ? 'Máquina' : 'Máquinas'}>
          <div className="ot-maquinas">{t.equipos.map((e) => {
            const { estado, ultimo } = estadoMaquina(marcha, e.id), est = ESTADO_MAQUINA[estado];
            return (
              <article key={e.id} className={`ot-maquina ${estado}`}>
                <div className="ot-maquina-cabeza"><h3>{e.nombre}</h3><Etiqueta clase={est.clase}>{est.texto}</Etiqueta></div>
                <p>{ultimo ? `${ACCION[ultimo.accion]} a las ${horaLaPaz(ultimo.ocurrido_en)}${estado === 'terminada' ? '' : ` · ${duracion((ahora - Date.parse(ultimo.ocurrido_en)) / 60_000)}`}` : 'Sin registro en la copia.'}</p>
                <div className="ot-botones">{accionesPosibles(estado, !!e.recibida_en, ultimo?.accion ?? null).map((a, i) => (
                  <button key={a} type="button" className={`boton${i ? ' secundario' : a === 'parada' ? ' peligro' : ''}`} aria-expanded={form?.equipo === e.id && form.accion === a} onClick={() => setForm({ equipo: e.id, accion: a })}>{VERBO[a]}</button>))}</div>
                {form?.equipo === e.id && <FormularioMarcha key={form.accion} turnoId={t.turno_id} equipo={e} accion={form.accion} motivos={t.motivos} marcha={marcha} cerrar={() => setForm(null)} />}
              </article>);
          })}</div>
        </Seccion>
        {t.ingredientes.length > 0 && <Seccion id="rt-ingrediente" titulo="Ingredientes" accion={<button type="button" className="boton" aria-expanded={ingrediente} onClick={() => setIngrediente(!ingrediente)}>Incorporar ingrediente</button>}>
          {ingrediente && <FormularioIngrediente turnoId={t.turno_id} jefe="el del turno abierto" formula={null} cerrar={() => setIngrediente(false)}
            silos={t.ingredientes.map((s) => ({ ...s, lotes: s.lotes.map((l) => ({ ...l, clase: 'aditivo' })) }))} />}
        </Seccion>}
        <Novedad turnoId={t.turno_id} />
      </>}
      <Seccion id="rt-registros" titulo="Registros de este dispositivo">
        <ul className="ot-lista">
          {cola.map((x) => { const e = estadoDeCola(x, cuenta, false); return <li key={x.evento.uid}><div className="ot-fila"><div><b>{x.titulo}</b><small>{[x.detalle, `anotado ${horaLaPaz(x.creado)}`].filter(Boolean).join(' · ')}{x.error ? ` · ${x.error}` : ''}</small></div><Etiqueta clase={x.error ? 'rojo' : 'ambar'}>{ESTADO_COLA[e]}</Etiqueta></div></li>; })}
          {confirmados.map((x) => <li key={x.uid}><div className="ot-fila"><div><b>{x.titulo}</b><small>recibido {horaLaPaz(x.confirmado)}</small></div><Etiqueta clase="verde">{CONFIRMADO}</Etiqueta></div></li>)}
        </ul>
        <Protegidos cuantos={cola.length} />
      </Seccion>
      <div className="ot-botones"><BotonReintentar /><button type="button" className="boton secundario" onClick={salir}>No soy yo: olvidar este turno</button></div>
    </div>
  );
}

/**
 * Pantalla sin señal. Si el dispositivo tenía un turno de producción abierto y la sesión es de la misma cuenta, se puede seguir
 * anotando lo autorizado. Al volver la señal se abre la pantalla de siempre, que envía lo guardado; la base comprueba todo otra vez.
 */
export default function RecuperarTurno({ logo }: { logo: React.ReactNode }) {
  const cola = useCola();
  const [r, setR] = useState<Recuperacion | null>(null), [planta, setPlanta] = useState(false), [elegido, setElegido] = useState<string | null>(null), [volvio, setVolvio] = useState(false);
  const revisar = useCallback(() => {
    const p = puedeRecuperar(copiaGuardada(), cuentaDeLaSesion(document.cookie), Date.now());
    if (p.ok) { fijarCuenta({ id: p.cuenta, nombre: '' }); fijarRecuperado(true); }
    else if (p.motivo !== 'sin_copia') borrarCopia();
    setR(p);
  }, []);
  useEffect(() => { setPlanta(enPlanta()); setElegido(/^\/planta\/([0-9a-f-]{36})/i.exec(window.location.pathname)?.[1] ?? null); revisar(); }, [revisar]);
  // Al volver la señal se abre la pantalla de siempre; con un formulario a medio llenar, se avisa y espera.
  useEffect(() => {
    const probar = async () => {
      if (!navigator.onLine) return;
      try { await fetch('/manifest.webmanifest', { cache: 'no-store' }); } catch { return; }
      if (document.querySelector('.ot-form')) setVolvio(true); else window.location.reload();
    };
    const oir = () => void probar(), reloj = window.setInterval(oir, 20_000);
    window.addEventListener('online', oir);
    return () => { window.removeEventListener('online', oir); window.clearInterval(reloj); };
  }, []);
  const turnos = r?.ok ? r.turnos : [], t = turnos.find((x) => x.turno_id === elegido) ?? (turnos.length === 1 && planta ? turnos[0] : undefined);
  if (r?.ok && t) return (
    <div className="sin-conexion-marco">{logo}
      {volvio && <p className="mensaje-aviso" role="status">Volvió la señal. Guarde lo que está escribiendo y pulse «Reintentar» para seguir en la pantalla de siempre.</p>}
      <Turno key={t.turno_id} t={t} cuenta={r.cuenta} salir={() => { borrarCopia(); setR({ ok: false, motivo: 'sin_copia' }); }} /></div>);
  return (
    <div className="tarjeta sin-conexion-tarjeta">
      {logo}
      <svg viewBox="0 0 24 24" width="48" height="48" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="sin-conexion-icono">
        <path d="M2 8.8a15 15 0 0 1 4.2-2.6M9.3 5.2A15 15 0 0 1 22 8.8M5 12.5a10 10 0 0 1 3.4-2M12.6 9.6A10 10 0 0 1 19 12.5M8.5 16a5 5 0 0 1 7 0M12 20h.01M3 3l18 18" />
      </svg>
      <h1>Sin conexión</h1>
      {turnos.length > 0 ? <>
        <p>Este dispositivo guardó {turnos.length === 1 ? 'un turno abierto' : 'turnos abiertos'}. Elija con cuál continuar.</p>
        <div className="sin-conexion-turnos">{turnos.map((x) => <button key={x.turno_id} type="button" className="boton secundario" onClick={() => setElegido(x.turno_id)}>{x.linea} · {x.turno}</button>)}</div>
      </> : (planta || cola.length > 0) && r && !r.ok ? <p>{MOTIVO[r.motivo]}</p> : <p>Este dispositivo no tiene internet en este momento. Esta pantalla necesita señal para mostrar información al día.</p>}
      {(planta || cola.length > 0 || turnos.length > 0) && <Protegidos cuantos={cola.length} />}
      <p>Cuando vuelva la señal, pulse «Reintentar».</p>
      <BotonReintentar />
    </div>
  );
}
