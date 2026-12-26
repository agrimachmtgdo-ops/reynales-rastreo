'use client';
import { useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { ESTADO_COLA, estadoDeCola, pendientesDe } from '@/lib/colaPlanta';
import { horaLaPaz } from '@/lib/turnoPlanta';
import {
  agruparControles, duracion, estadoMaquina, estimarProduccion, minutosDe, type ControlesOp, type Mezcla as DatosMezcla, type MovimientosOp, type Pestana, type TurnoOp,
} from '@/lib/operacionTurno';
import { cuentaDeLaPantalla, useCola } from '../cola';
import type { SiloConsumo } from '../RegistrarEvento';
import Maquinas, { type MotivoOp } from './Maquinas';
import Mezcla from './Mezcla';
import Proceso from './Proceso';
import { Apertura, ControlesTecnicos } from './Controles';
import Verificacion from './Verificacion';
import { Entregar, Recibir, ResumenRelevo } from './Relevo';
import Fotos from './Fotos';
import Movimientos from './Movimientos';
import { Etiqueta, Seccion, kg } from './comun';
import './operacionTurno.css';

export interface DatosOperacion {
  d: TurnoOp; mezcla: DatosMezcla | null; controles: ControlesOp; movimientos: MovimientosOp | null; motivos: MotivoOp[]; silos: SiloConsumo[]; jefes: { id: string; nombre: string }[];
}
export interface TurnoCabecera { id: string; linea_id: string; fecha: string; jefe: string; jefe_apertura_id: string | null; estado: string; cerrado_en: string | null; harina: boolean; factor: number | null }

/** Señal y registros de este equipo. */
function useEnLinea() {
  const [si, setSi] = useState(true);
  useEffect(() => {
    const ver = () => setSi(navigator.onLine);
    ver(); window.addEventListener('online', ver); window.addEventListener('offline', ver);
    return () => { window.removeEventListener('online', ver); window.removeEventListener('offline', ver); };
  }, []);
  return si;
}
/** Reloj de la pantalla: arranca con la hora de la base y avanza cada medio minuto. */
function useAhora(base: string, fijo: string | null) {
  const inicio = fijo ? Date.parse(fijo) : Date.parse(base);
  const [ahora, setAhora] = useState(inicio);
  useEffect(() => {
    setAhora(inicio);
    if (fijo) return;
    const t0 = Date.now(), r = window.setInterval(() => setAhora(inicio + Date.now() - t0), 30_000);
    return () => window.clearInterval(r);
  }, [inicio, fijo]);
  return ahora;
}

/**
 * Operación del turno (etapa 02): cómo va la línea, qué se registra ahora y qué falta para entregar. Las horas son las que
 * declara el jefe; la proyección no es ingreso a existencias. Los kilos se registran una sola vez, en los mismos lugares de siempre.
 */
export default function OperacionTurno({ turno, datos, paradas, cifras, registro, bitacora, materia, equipo, veFicha }: {
  turno: TurnoCabecera; datos: DatosOperacion; paradas: { inicio: string; fin: string | null }[];
  /** Leche: envasado comprobado del turno. */
  cifras: { envasado: string; detalle: string; paradaMin: number; paradas: number };
  registro: React.ReactNode; bitacora: React.ReactNode; materia?: React.ReactNode; equipo?: React.ReactNode; veFicha: boolean;
}) {
  const { d, mezcla, controles, movimientos, motivos, silos, jefes } = datos;
  const enLinea = useEnLinea(), ahora = useAhora(d.ahora, turno.cerrado_en);
  const [pestana, setPestana] = useState<Pestana>('operacion');
  const [destino, setDestino] = useState<string | null>(null);
  const cola = pendientesDe(useCola(), turno.id);
  const cuenta = cuentaDeLaPantalla()?.id ?? null;
  const est = useMemo(() => estimarProduccion(d.equipos, d.marcha, turno.factor, ahora), [d.equipos, d.marcha, turno.factor, ahora]);
  const faltan = agruparControles(controles.items);
  const de = (n: 'A' | 'B' | 'C') => faltan.find((x) => x.nivel === n)?.faltan ?? 0;
  const ir = (p: Pestana, seccion: string) => { setPestana(p); setDestino(seccion); };
  useEffect(() => {
    if (!destino) return;
    const e = document.getElementById(destino);
    e?.scrollIntoView({ block: 'start', behavior: 'smooth' }); e?.focus({ preventScroll: true });
    setDestino(null);
  }, [destino, pestana]);
  useEffect(() => { const h = window.location.hash.slice(1); if (h === 'verificar') ir('entregar', 'ot-verificar'); else if (h.startsWith('ot-')) ir(['ot-relevo', 'ot-fotos', 'ot-verificar', 'ot-movimientos'].includes(h) ? 'entregar' : 'operacion', h); }, []);
  const marchando = d.equipos.filter((e) => estadoMaquina(d.marcha, e.id).estado === 'marcha').length;
  const recibir = d.relevo_anterior && !d.relevo_anterior.recibido_en && !d.relevo_anterior.continuidad && turno.estado === 'abierto' ? d.relevo_anterior : null;
  const pest: [Pestana, string, number][] = [['operacion', 'Operación', 0], ['bitacora', 'Bitácora', cola.length], ['entregar', 'Verificar y entregar', de('B') + de('C')]];
  return (
    <div className="ot">
      <div className="ot-barra" role="status">
        <span>Turno de <b>{horaLaPaz(d.inicio)}</b> a <b>{horaLaPaz(d.fin)}</b></span><span>{turno.cerrado_en ? 'Cerrado a las' : 'Ahora'} <b>{horaLaPaz(ahora)}</b></span>
        <Etiqueta clase={enLinea ? 'verde' : 'ambar'}>{enLinea ? 'Con conexión' : 'Sin conexión: se guarda en este equipo'}</Etiqueta>
        <Etiqueta clase={cola.some((x) => x.error) ? 'rojo' : cola.length ? 'ambar' : 'verde'}>{cola.length ? `${cola.length} sin confirmar` : 'Todo confirmado'}</Etiqueta>
      </div>
      <div className="tn-cifras">
        {turno.harina ? <div><small>Producción estimada</small><strong className={est.kg == null ? 'ot-sin' : undefined}>{est.kg == null ? 'Sin datos suficientes' : kg(est.kg, 0)}</strong><span>{est.falta ?? 'Horas declaradas por capacidad. No es ingreso a existencias: entra al cerrar.'}</span></div>
          : <div><small>Envasado comprobado</small><strong>{cifras.envasado}</strong><span>{cifras.detalle}</span></div>}
        <div><small>Horas en marcha declaradas</small>{d.equipos.length ? d.equipos.map((e) => { const m = minutosDe(d.marcha, e.id, ahora); return <span key={e.id} className="ot-hora-maquina"><b>{e.nombre}</b> {m ? duracion(m.marcha) : 'sin registro'}</span>; }) : <span>Sin máquinas configuradas</span>}</div>
        {turno.harina ? <div><small>Ingredientes registrados</small><strong>{kg(mezcla?.incorporado_kg ?? 0)}</strong><span>{mezcla?.registros.length ?? 0} {mezcla?.registros.length === 1 ? 'incorporación' : 'incorporaciones'}. La soya se calcula aparte.</span></div>
          : <div><small>Producto en proceso</small><strong>{d.etapas.filter((e) => e.declarado.apertura).length} de {d.etapas.length}</strong><span>etapas declaradas al recibir</span></div>}
        <div><small>Paradas de la línea</small><strong className={cifras.paradaMin ? 'oro' : undefined}>{duracion(cifras.paradaMin)}</strong><span>{cifras.paradas ? `${cifras.paradas} registradas` : 'Sin paradas registradas'} · {marchando} de {d.equipos.length} en marcha</span></div>
      </div>
      {(de('B') > 0 || de('C') > 0) && (
        <button type="button" className="ot-pendiente" onClick={() => ir('entregar', 'ot-verificar')}>
          {[de('B') ? `${de('B')} ${controles.impide_cierre ? 'impide' : 'impedirá'}${de('B') === 1 ? '' : 'n'} el cierre` : '', de('C') ? `${de('C')} por resolver antes de aprobar` : ''].filter(Boolean).join(' · ')} <span>Ver</span></button>)}
      <div className="ot-pestanas" role="tablist" aria-label="Partes del turno">
        {pest.map(([id, t, n]) => <button key={id} type="button" role="tab" id={`tab-${id}`} aria-selected={pestana === id} aria-controls={`panel-${id}`} onClick={() => setPestana(id)}>{t}{n > 0 && <span className="ot-cuenta">{n}</span>}</button>)}
      </div>

      <div role="tabpanel" id="panel-operacion" aria-labelledby="tab-operacion" hidden={pestana !== 'operacion'} className="ot-panel">
        {cola.length > 0 && (
          <Seccion id="ot-pendientes" titulo="Registros de este equipo" estado={<small>{enLinea ? 'Se envían solos' : 'Saldrán al volver la señal'}</small>}>
            <ul className="ot-lista">{cola.map((x) => { const e = estadoDeCola(x, cuenta, enLinea); return (
              <li key={x.evento.uid}><div className="ot-fila"><div><b>{x.titulo}</b><small>{[x.detalle, `anotado ${horaLaPaz(x.creado)}`, x.usuarioNombre].filter(Boolean).join(' · ')}{x.error ? ` · ${x.error}` : ''}</small></div><Etiqueta clase={e === 'rechazado' || e === 'conflicto' ? 'rojo' : 'ambar'}>{ESTADO_COLA[e]}</Etiqueta></div></li>); })}</ul>
            {cola.some((x) => x.error) && <button type="button" className="boton secundario" onClick={() => setPestana('bitacora')}>Revisar en la bitácora</button>}
          </Seccion>)}
        {recibir && d.puede && <Recibir turnoId={turno.id} r={recibir} jefes={jefes} jefeApertura={turno.jefe_apertura_id} />}
        {registro && <section className="tarjeta ot-seccion" aria-labelledby="ot-rapido"><div className="ot-cabeza"><h2 id="ot-rapido">Registro rápido</h2></div>{registro}</section>}
        <Maquinas turnoId={turno.id} d={d} motivos={motivos} paradas={paradas} hasta={ahora} />
        {mezcla ? <Mezcla turnoId={turno.id} m={mezcla} silos={silos} jefe={turno.jefe} puede={d.puede}>{materia}</Mezcla> : materia}
        <Proceso turnoId={turno.id} etapas={d.etapas} puede={d.puede} />
        <div className="ot-dos"><Apertura turnoId={turno.id} lista={d.lista} puede={d.puede} /><ControlesTecnicos turnoId={turno.id} d={d} ahora={ahora} /></div>
        {equipo}
      </div>
      <div role="tabpanel" id="panel-bitacora" aria-labelledby="tab-bitacora" hidden={pestana !== 'bitacora'} className="ot-panel">{bitacora}</div>
      <div role="tabpanel" id="panel-entregar" aria-labelledby="tab-entregar" hidden={pestana !== 'entregar'} className="ot-panel">
        <Verificacion turno={turno} c={controles} veFicha={veFicha} ir={ir} />
        <Seccion id="ot-relevo" titulo="Entrega del turno" estado={<Etiqueta clase={d.relevo ? 'verde' : 'ambar'}>{d.relevo ? 'Entregado' : 'Por entregar'}</Etiqueta>}>
          {d.relevo ? <><ResumenRelevo r={d.relevo} turnoId={turno.id} />{turno.estado === 'abierto' && d.puede && <Link href={`/planta/${turno.id}/cerrar`} className="boton">Continuar con el cierre</Link>}</>
            : d.puede ? <Entregar turnoId={turno.id} d={d} jefes={jefes} jefeApertura={turno.jefe_apertura_id} enLinea={enLinea} /> : <p className="ayuda">Este turno todavía no tiene una entrega firmada.</p>}
        </Seccion>
        <Fotos turnoId={turno.id} evidencias={d.evidencias} puede={d.puede} />
        {movimientos && <Movimientos m={movimientos} />}
      </div>
    </div>
  );
}
