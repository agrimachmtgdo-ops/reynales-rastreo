'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type ReactNode } from 'react';
import type { Caso } from '@/lib/panel/centro';
import { CLASE_DECISION, cifra } from '@/lib/panel/modelo';
import { textoRitmo } from '@/lib/panel/capacidad';
import { LIMITE, enHoras, lectura, proyectar, type Supuestos } from '@/lib/panel/proyeccion';
import { fechaBo } from '@/lib/fechas';
import { Ventana } from './Capacidad';

/** Lo que se prueba en la pantalla. Vive en la memoria de esta pestaña: no se guarda, no se envía y se borra al recargar. */
const n = (t: string) => (t.trim() === '' ? NaN : Number(t)), opcional = (t: string) => (t.trim() === '' ? null : Number(t));
const Dato = ({ t, children }: { t: string; children: ReactNode }) => <div className="rg-renglon"><dt>{t}</dt><dd>{children}</dd></div>;

export function ProyeccionCierre({ s, nominal }: { s: Supuestos; nominal: number }) {
  const inicial = { horas: String(s.horas), paradas: '0', ritmo: String(s.ritmo), envasado: String(s.envasado), espacio: s.espacio === null ? '' : String(Math.round(s.espacio)), insumos: '' }, [v, setV] = useState(inicial);
  const poner = (k: keyof typeof inicial) => (e: { target: { value: string } }) => setV({ ...v, [k]: e.target.value });
  const x: Supuestos = { hecho: s.hecho, sinAnotar: s.sinAnotar, meta: s.meta, horas: n(v.horas), paradas: n(v.paradas), ritmo: n(v.ritmo), envasado: n(v.envasado), espacio: opcional(v.espacio), insumos: opcional(v.insumos) }, p = proyectar(x, nominal), cambio = JSON.stringify(v) !== JSON.stringify(inicial);
  const campo = (k: keyof typeof inicial, t: string, paso: string) => <label>{t}<input type="number" inputMode="decimal" min="0" step={paso} value={v[k]} onChange={poner(k)} /></label>;
  return (
    <>
      <p className="pg-nota">Hoy hay {cifra(s.hecho, 'kg')}{s.sinAnotar ? `: ${cifra(s.hecho - s.sinAnotar, 'kg')} anotados y ${cifra(s.sinAnotar, 'kg')} que se estima que ya hizo el turno abierto` : ' registrados'}{s.meta ? ` de ${cifra(s.meta, 'kg')} de meta` : ' y ninguna meta aprobada'}. El ritmo empieza en {cifra(s.ritmo, 'kg')} por hora, {textoRitmo(s.ritmo, nominal)}: es el que usa el ERP para estimar cada turno, no una medición. Cambie los supuestos: no se guarda nada.</p>
      <div className="rg-campos">
        {campo('horas', 'Horas que quedan', '0.1')}{campo('paradas', 'Paradas previstas, horas', '0.5')}
        {campo('ritmo', `Ritmo de las dos máquinas, kg por hora (hasta ${cifra(nominal, 'kg')})`, '50')}{campo('envasado', 'Envasado al mismo tiempo, kg por hora', '50')}
        {campo('espacio', 'Espacio compatible en silos, kg', '100')}{campo('insumos', 'Insumos: alcanzan para producir, kg', '100')}
      </div>
      <div aria-live="polite">
        {!p ? <p className="pg-vacio">Revise los valores: positivos, hasta 24 horas y sin pasar el ritmo nominal.</p> : (
          <>
            <p className="rg-grande">{cifra(p.cierre, 'kg')}</p>
            <p><strong>{lectura(p, x)}</strong></p>
            <dl><Dato t="Ritmo necesario">{p.requerido === null ? (x.meta ? 'No quedan horas' : 'Sin meta') : `${cifra(p.requerido, 'kg')} por hora`}</Dato><Dato t="Hasta llenar los silos">{x.espacio === null ? 'Espacio sin dato' : p.llenar === null ? 'No se llenan: sale tanto como entra' : enHoras(p.llenar)}</Dato><Dato t="Horas que se aprovechan">{enHoras(p.efectivas)}</Dato><Dato t="Qué limita">{LIMITE[p.limita]}</Dato></dl>
          </>
        )}
      </div>
      <p className="pg-nota">Es un escenario{p?.teorica ? ' teórico: falta un dato de espacio o de insumos' : ''}. No confirma la marcha, la ruta de descarga ni la decisión de Calidad, y no autoriza a producir.</p>
      {cambio && <button type="button" className="boton secundario" onClick={() => setV(inicial)}>Volver a los valores de hoy</button>}
    </>
  );
}
export const BotonProyeccion = ({ s, nominal, clase = 'boton secundario' }: { s: Supuestos; nominal: number; clase?: string }) => <Ventana titulo="Proyectar el cierre de harina" clase={clase} abrir="Proyectar el cierre"><ProyeccionCierre s={s} nominal={nominal} /></Ventana>;

const PASOS = ['Asignar', 'Pedir corrección', 'Escalar a Gerencia', 'Verificar', 'Reabrir'], AREAS = ['Producción', 'Planificación', 'Calidad', 'Almacenes', 'Mantenimiento', 'Gerencia'];
interface Paso { id: string; titulo: string; paso: string; area: string; plazo: string }
function Seguimiento({ c, hoy, pasos, agregar }: { c: Caso; hoy: string; pasos: Paso[]; agregar: (p: Paso) => void }) {
  const [paso, setPaso] = useState(PASOS[0]!), [area, setArea] = useState(AREAS.includes(c.responsable) ? c.responsable : AREAS[0]!), [plazo, setPlazo] = useState('');
  return (
    <>
      <dl><Dato t="Qué se sabe">{c.dato}</Dato><Dato t="Si no se resuelve">{c.consecuencia}</Dato><Dato t="A quién le toca">{c.responsable}</Dato><Dato t="Plazo">{c.plazo}</Dato></dl>
      <Link className="boton" href={c.enlace}>Abrir la evidencia</Link>
      <fieldset className="pc-simular"><legend>Simular el seguimiento</legend>
        <p className="pg-nota">Es una demostración: no asigna, no avisa a nadie y se borra al recargar.</p>
        <div className="rg-campos">
          <label>Paso<select value={paso} onChange={(e) => setPaso(e.target.value)}>{PASOS.map((x) => <option key={x}>{x}</option>)}</select></label>
          <label>Área<select value={area} onChange={(e) => setArea(e.target.value)}>{AREAS.map((x) => <option key={x}>{x}</option>)}</select></label>
          <label>Plazo<input type="date" min={hoy} value={plazo} onChange={(e) => setPlazo(e.target.value)} /></label>
        </div>
        <button type="button" className="boton secundario" onClick={() => agregar({ id: c.id, titulo: c.titulo, paso, area, plazo })}>Simular este paso</button>
      </fieldset>
      {pasos.length > 0 && <ol className="pc-pasos" aria-label="Pasos simulados">{pasos.map((x, i) => <li key={i}>{x.paso}, {x.area}{x.plazo ? `, hasta el ${fechaBo(x.plazo)}` : ', sin plazo'}</li>)}</ol>}
    </>
  );
}
export function Casos({ lista, total, hoy, bandeja, conError }: { lista: Caso[]; total: number; hoy: string; bandeja: string; conError: boolean }) {
  const [pasos, setPasos] = useState<Paso[]>([]);
  return (
    <section className="rg-decidir" aria-labelledby="pc-casos">
      <header><h2 id="pc-casos">Decisiones de producción</h2><Link className="pg-detalle" href={bandeja}>Ver todos los pendientes</Link></header>
      {conError && <p className="aviso-alerta" role="alert">No se pudieron leer todos los avisos: esta lista puede estar incompleta.</p>}
      {!lista.length ? <p className="pg-vacio">{conError ? 'No se pudo comprobar si hay asuntos abiertos.' : 'No hay asuntos de producción abiertos.'}</p> : (
        <ol>{lista.map((c, i) => { const suyos = pasos.filter((x) => x.id === c.id); return (
          <li key={c.id}><Ventana titulo={c.titulo} clase={`pc-caso ${c.clase}`} abrir={<><b aria-hidden="true">{i + 1}</b><span className="rg-asunto"><strong>{c.titulo}</strong><small>{CLASE_DECISION[c.clase]} · {c.dato}</small><small><span className={c.vencido ? 'pg-rojo' : undefined}>{c.plazo}</span> · {c.responsable}{c.desde ? ` · Desde el ${fechaBo(c.desde)}` : ''}{suyos.length ? ` · ${suyos.length} ${suyos.length === 1 ? 'paso simulado' : 'pasos simulados'}` : ''}</small></span><em aria-hidden="true">›</em></>}><Seguimiento c={c} hoy={hoy} pasos={suyos} agregar={(x) => setPasos([...pasos, x])} /></Ventana></li>
        ); })}</ol>
      )}
      {total > lista.length && <p className="pg-nota">Se muestran {lista.length} de {total}, por gravedad.</p>}
    </section>
  );
}

const CLAVE = 'pg-actualizar', MIN = 60_000;
/** Cada cuánto vuelve a leer esta pantalla. Es una sola lectura para todas las tarjetas, con un mismo corte. La elección queda en este navegador. */
export function Actualizacion({ leido, corte }: { leido: string; corte: string }) {
  const { refresh } = useRouter(), [cada, setCada] = useState(0), [sinRed, setSinRed] = useState(false), [edad, setEdad] = useState(0);
  useEffect(() => { try { setCada([1, 5, 10].find((x) => String(x) === localStorage.getItem(CLAVE)) ?? 0); } catch { /* Sin almacenamiento: queda en manual. */ } }, []);
  useEffect(() => {
    const viejo = () => Date.now() - Date.parse(leido), ver = () => setEdad(Math.max(0, Math.floor(viejo() / MIN)));
    // Solo lee si la pestaña está a la vista y hay conexión. Al volver, lee una vez si el dato ya pasó su tiempo.
    const leer = () => { ver(); if (cada && !document.hidden && navigator.onLine && viejo() >= cada * MIN) refresh(); }, red = () => { setSinRed(!navigator.onLine); if (navigator.onLine) leer(); };
    ver(); const t = setInterval(leer, MIN / 4);
    document.addEventListener('visibilitychange', leer); window.addEventListener('online', red); window.addEventListener('offline', red);
    return () => { clearInterval(t); document.removeEventListener('visibilitychange', leer); window.removeEventListener('online', red); window.removeEventListener('offline', red); };
  }, [cada, leido, refresh]);
  const elegir = (v: number) => { setCada(v); try { localStorage.setItem(CLAVE, String(v)); } catch { /* Vale solo para esta visita. */ } };
  return (
    <div className="pc-actualizar">
      <span role="status">{sinRed ? <strong className="pg-rojo">Sin conexión. </strong> : null}Datos de las {corte}{edad >= 1 ? `, hace ${edad < 120 ? `${edad} min` : `${Math.floor(edad / 60)} h`}` : ''}</span>
      <label>Actualizar<select value={cada} onChange={(e) => elegir(Number(e.target.value))}><option value={0}>A mano</option><option value={1}>Cada minuto</option><option value={5}>Cada 5 minutos</option><option value={10}>Cada 10 minutos</option></select></label>
      <button type="button" className="boton secundario" onClick={refresh}>Leer ahora</button>
    </div>
  );
}
