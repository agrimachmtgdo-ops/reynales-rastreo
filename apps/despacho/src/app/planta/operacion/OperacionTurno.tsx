'use client';
import { useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { CONFIRMADO, ESTADO_COLA, estadoDeCola, pendientesDe } from '@/lib/colaPlanta';
import { horaLaPaz } from '@/lib/turnoPlanta';
import {
  PESTANA_DE, agruparControles, duracion, estadoMaquina, estimarProduccion, marchaConCola, minutosDe, type ControlesOp, type DesempenoOp, type Mezcla as DatosMezcla, type MovimientosOp, type Pestana, type TurnoOp,
} from '@/lib/operacionTurno';
import { cuentaDeLaPantalla, fijarConteo, useCola, useConfirmados } from '../cola';
import { useCopiaDelTurno } from '../copiaTurno';
import type { SiloConsumo } from '../RegistrarEvento';
import Maquinas, { type MotivoOp } from './Maquinas';
import Produccion from './Produccion';
import Mezcla from './Mezcla';
import HisExt from './HisExt';
import Proceso from './Proceso';
import Novedad from './Novedad';
import { Apertura, ControlesTecnicos } from './Controles';
import Verificacion from './Verificacion';
import Desempeno from './Desempeno';
import { Entregar, Recibir, ResumenRelevo } from './Relevo';
import Fotos from './Fotos';
import Movimientos from './Movimientos';
import { Etiqueta, Seccion, abrirSeccion, kg } from './comun';
import './operacionTurno.css';

export interface DatosOperacion {
  d: TurnoOp; mezcla: DatosMezcla | null; controles: ControlesOp; movimientos: MovimientosOp | null; desempeno: DesempenoOp | null; motivos: MotivoOp[]; silos: SiloConsumo[]; jefes: { id: string; nombre: string }[];
}
export interface TurnoCabecera {
  id: string; linea_id: string; fecha: string; linea: string; nombre: string; jefe: string; jefe_apertura_id: string | null; estado: string; abierto_en: string | null; cerrado_en: string | null; harina: boolean; factor: number | null;
}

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

const ACCESOS: [Pestana, string][] = [['operacion', 'Operación'], ['registros', 'Registros'], ['control', 'Control'], ['bitacora', 'Bitácora'], ['entrega', 'Entrega']];

/**
 * Operación del turno (etapa 02), en cinco accesos: cómo va la línea, qué se registra, qué falta, qué pasó y la entrega. Arriba quedan
 * fijos el estado de las máquinas, la sincronización, lo crítico y las acciones frecuentes. Las horas son las que declara el jefe; la
 * proyección no es ingreso a existencias. Los kilos se registran una sola vez, en los mismos lugares de siempre.
 */
export default function OperacionTurno({ turno, datos, paradas, cifras, registro, bitacora, silo, his, linea, equipo, veFicha }: {
  turno: TurnoCabecera; datos: DatosOperacion; paradas: { inicio: string; fin: string | null }[];
  /** Leche: envasado comprobado del turno. */
  cifras: { envasado: string; detalle: string; paradaMin: number; paradas: number };
  registro: React.ReactNode; bitacora: React.ReactNode; silo?: { listo: boolean; contenido: React.ReactNode } | null; his?: React.ReactNode; linea?: React.ReactNode; equipo?: React.ReactNode; veFicha: boolean;
}) {
  const { mezcla, controles, movimientos, desempeno, motivos, silos, jefes } = datos;
  const enLinea = useEnLinea(), ahora = useAhora(datos.d.ahora, turno.cerrado_en);
  const [pestana, setPestana] = useState<Pestana>('operacion');
  const [destino, setDestino] = useState<string | null>(null);
  const toda = useCola(), cola = useMemo(() => pendientesDe(toda, turno.id), [toda, turno.id]);
  const confirmados = useConfirmados().filter((x) => x.turnoId === turno.id).slice(0, 5);
  // Lo anotado en este equipo se ve enseguida, aunque la base todavía no lo haya confirmado.
  const d = useMemo(() => ({ ...datos.d, marcha: marchaConCola(datos.d.marcha, cola, datos.d.equipos) }), [datos.d, cola]);
  const cuenta = cuentaDeLaPantalla()?.id ?? null, abierto = turno.estado === 'abierto', factor = d.factor?.valor != null ? Number(d.factor.valor) : turno.factor;
  useEffect(() => { fijarConteo(!!datos.d.conteo_abierto); }, [datos.d.conteo_abierto]);
  useCopiaDelTurno({ turno: { id: turno.id, fecha: turno.fecha, linea: turno.linea, nombre: turno.nombre }, d: datos.d, motivos, silos }, abierto && datos.d.puede);
  const est = useMemo(() => estimarProduccion(d.equipos, d.marcha, factor, ahora), [d.equipos, d.marcha, factor, ahora]);
  const faltan = agruparControles(controles.items);
  const de = (n: 'A' | 'B' | 'C') => faltan.find((x) => x.nivel === n)?.faltan ?? 0;
  const ir = (p: Pestana, seccion: string) => { setPestana(p); setDestino(seccion); };
  useEffect(() => {
    if (!destino) return;
    abrirSeccion(destino);
    const e = document.getElementById(destino);
    // Un cuadro después: la sección ya se desplegó y el salto cae en su lugar.
    window.requestAnimationFrame(() => { e?.scrollIntoView({ block: 'start', behavior: 'smooth' }); e?.focus({ preventScroll: true }); });
    setDestino(null);
  }, [destino, pestana]);
  useEffect(() => { const h = window.location.hash.slice(1); if (h === 'verificar') ir('control', 'ot-verificar'); else if (PESTANA_DE[h]) ir(PESTANA_DE[h]!, h); }, []);
  const estados = d.equipos.map((e) => ({ nombre: e.nombre, estado: estadoMaquina(d.marcha, e.id).estado }));
  const marchando = estados.filter((e) => e.estado === 'marcha').length, detenidas = estados.filter((e) => e.estado === 'parada'), errores = cola.filter((x) => x.error).length;
  const recibir = d.relevo_anterior && !d.relevo_anterior.recibido_en && !d.relevo_anterior.continuidad && abierto ? d.relevo_anterior : null;
  const criticas = de('B') + de('C'), cuentas: Partial<Record<Pestana, number>> = { registros: cola.length, control: criticas };
  const elegir = (id: Pestana) => { setPestana(id); const b = document.getElementById('ot-fija'); if (b && b.getBoundingClientRect().top <= 1) b.scrollIntoView({ block: 'start' }); };
  return (
    <div className="ot">
      <div className="ot-ancla" id="ot-fija" />
      <div className="ot-fija">
        <div className="ot-estado" role="status">
          <span className="ot-reloj"><span>{turno.cerrado_en ? 'Cerrado' : 'Ahora'} </span><b>{horaLaPaz(ahora)}</b><small> · turno de {horaLaPaz(d.inicio)} a {horaLaPaz(d.fin)}</small></span>
          {estados.length > 0 && <button type="button" className={`ot-chip ${detenidas.length ? 'rojo' : marchando === estados.length ? 'verde' : 'gris'}`} onClick={() => ir('operacion', 'ot-maquinas')}>
            {detenidas.length ? `${detenidas.map((e) => e.nombre).join(' y ')} ${detenidas.length === 1 ? 'parada' : 'paradas'}` : `${marchando} de ${estados.length} en marcha`}</button>}
          <button type="button" className={`ot-chip ${errores ? 'rojo' : cola.length || !enLinea ? 'ambar' : 'verde'}`} onClick={() => ir('registros', cola.length ? 'ot-pendientes' : 'ot-rapido')}>
            {!enLinea ? `Sin conexión${cola.length ? `: ${cola.length} en el equipo` : ''}` : errores ? `${errores} con conflicto` : cola.length ? `${cola.length} sin sincronizar` : 'Sincronizado'}</button>
          {criticas > 0 && <button type="button" className={`ot-chip ${de('B') ? 'rojo' : 'ambar ot-solo-aviso'}`} onClick={() => ir('control', 'ot-verificar')}>{de('B') ? `${de('B')} ${de('B') === 1 ? 'frena' : 'frenan'} el cierre` : `${de('C')} por resolver`}</button>}
        </div>
        <div className="ot-pestanas" role="tablist" aria-label="Accesos del turno">
          {ACCESOS.map(([id, t]) => <button key={id} type="button" role="tab" id={`tab-${id}`} aria-selected={pestana === id} aria-controls={`panel-${id}`} onClick={() => elegir(id)}>{t}{(cuentas[id] ?? 0) > 0 && <span className="ot-cuenta">{cuentas[id]}<span className="solo-lector"> pendientes</span></span>}</button>)}
        </div>
      </div>

      <div role="tabpanel" id="panel-operacion" aria-labelledby="tab-operacion" hidden={pestana !== 'operacion'} className="ot-panel">
        {recibir && d.puede && <Recibir turnoId={turno.id} r={recibir} jefes={jefes} jefeApertura={turno.jefe_apertura_id} />}
        <div className="tn-cifras">
          {turno.harina ? <div><small>Producción estimada</small><strong className={est.kg == null ? 'ot-sin' : undefined}>{est.kg == null ? 'Sin datos suficientes' : kg(est.kg, 0)}</strong><span>{est.falta ?? 'No es ingreso a existencias: entra al cerrar.'}</span></div>
            : <div><small>Envasado comprobado</small><strong>{cifras.envasado}</strong><span>{cifras.detalle}</span></div>}
          <div><small>Horas en marcha declaradas</small>{d.equipos.length ? d.equipos.map((e) => { const m = minutosDe(d.marcha, e.id, ahora); return <span key={e.id} className="ot-hora-maquina"><b>{e.nombre}</b> {m ? duracion(m.marcha) : 'sin registro'}</span>; }) : <span>Sin máquinas configuradas</span>}</div>
          {turno.harina ? <div><small>Ingredientes registrados</small><strong>{kg(mezcla?.incorporado_kg ?? 0)}</strong><span>{mezcla?.registros.length ?? 0} {mezcla?.registros.length === 1 ? 'incorporación' : 'incorporaciones'}</span></div>
            : <div><small>Producto en proceso</small><strong>{d.etapas.filter((e) => e.declarado.apertura).length} de {d.etapas.length}</strong><span>etapas declaradas al recibir</span></div>}
          <div><small>Paradas de la línea</small><strong className={cifras.paradaMin ? 'oro' : undefined}>{duracion(cifras.paradaMin)}</strong><span>{cifras.paradas ? `${cifras.paradas} registradas` : 'Sin paradas registradas'}</span></div>
        </div>
        <Maquinas turnoId={turno.id} d={d} motivos={motivos} paradas={paradas} hasta={ahora} />
        {turno.harina && <Produccion d={d} factor={factor} abierto={turno.abierto_en} hasta={ahora} total={est} />}
      </div>

      <div role="tabpanel" id="panel-registros" aria-labelledby="tab-registros" hidden={pestana !== 'registros'} className="ot-panel">
        {(cola.length > 0 || confirmados.length > 0) && (
          <Seccion id="ot-pendientes" titulo="Registros de este dispositivo" plegada={!cola.length} estado={<small>{!cola.length ? 'Todo confirmado por el servidor' : enLinea ? 'Se sincronizan solos' : 'Se sincronizan al volver la señal'}</small>}>
            <ul className="ot-lista">
              {cola.map((x) => { const e = estadoDeCola(x, cuenta, enLinea); return (
                <li key={x.evento.uid}><div className="ot-fila"><div><b>{x.titulo}</b><small>{[x.detalle, `anotado ${horaLaPaz(x.creado)}`, x.usuarioNombre].filter(Boolean).join(' · ')}{x.error ? ` · ${x.error}` : ''}</small></div><Etiqueta clase={e === 'rechazado' || e === 'conflicto' ? 'rojo' : 'ambar'}>{ESTADO_COLA[e]}</Etiqueta></div></li>); })}
              {confirmados.map((x) => <li key={x.uid}><div className="ot-fila"><div><b>{x.titulo}</b><small>anotado {horaLaPaz(x.creado)} · recibido {horaLaPaz(x.confirmado)}{x.nota ? ` · ${x.nota}` : ''}</small></div><Etiqueta clase={x.nota ? 'ambar' : 'verde'}>{CONFIRMADO}</Etiqueta></div></li>)}
            </ul>
            {errores > 0 && <button type="button" className="boton secundario" onClick={() => setPestana('bitacora')}>Revisar en la bitácora</button>}
          </Seccion>)}
        {registro && <Seccion id="ot-rapido" titulo="Registro rápido">{registro}</Seccion>}
        {mezcla && <Mezcla turnoId={turno.id} m={mezcla} silos={silos} jefe={turno.jefe} puede={d.puede && !!silos.length} />}
        {silo && <Seccion id="ot-silo" titulo="Silo de alimentación de soya" plegada={silo.listo} estado={<Etiqueta clase={silo.listo ? 'verde' : 'ambar'}>{silo.listo ? 'Confirmado' : 'Por confirmar'}</Etiqueta>}>{silo.contenido}</Seccion>}
        {mezcla && <HisExt h={mezcla.his_ext}>{his}</HisExt>}
        {linea}
        <Proceso turnoId={turno.id} etapas={d.etapas} puede={d.puede} />
        {equipo}
      </div>

      <div role="tabpanel" id="panel-control" aria-labelledby="tab-control" hidden={pestana !== 'control'} className="ot-panel">
        <Verificacion turno={turno} c={controles} veFicha={veFicha} ir={ir} />
        <div className="ot-dos"><Apertura turnoId={turno.id} lista={d.lista} puede={d.puede} /><ControlesTecnicos turnoId={turno.id} d={d} ahora={ahora} /></div>
        {desempeno && <Desempeno v={desempeno} harina={turno.harina} />}
        {movimientos && <Movimientos m={movimientos} />}
      </div>

      <div role="tabpanel" id="panel-bitacora" aria-labelledby="tab-bitacora" hidden={pestana !== 'bitacora'} className="ot-panel">{d.puede && <Novedad turnoId={turno.id} />}{bitacora}</div>

      <div role="tabpanel" id="panel-entrega" aria-labelledby="tab-entrega" hidden={pestana !== 'entrega'} className="ot-panel">
        <Seccion id="ot-relevo" titulo="Entrega del turno" estado={<Etiqueta clase={d.relevo ? 'verde' : 'ambar'}>{d.relevo ? 'Entregado' : 'Por entregar'}</Etiqueta>}>
          {d.relevo ? <><ResumenRelevo r={d.relevo} turnoId={turno.id} />{abierto && d.puede && <Link href={`/planta/${turno.id}/cerrar`} className="boton">Continuar con el cierre</Link>}</>
            : d.puede ? <Entregar turnoId={turno.id} d={d} jefes={jefes} jefeApertura={turno.jefe_apertura_id} enLinea={enLinea} /> : <p className="ayuda">Este turno todavía no tiene una entrega firmada.</p>}
        </Seccion>
        <Fotos turnoId={turno.id} evidencias={d.evidencias} puede={d.puede} />
      </div>

      {d.puede && (
        <nav className="ot-acciones" aria-label="Acciones frecuentes">
          {mezcla ? <button type="button" onClick={() => { ir('registros', 'ot-mezcla'); abrirSeccion('ot-mezcla:nuevo'); }}>Ingrediente</button> : <Link href={`/planta/${turno.id}/envasar`}>Envasar</Link>}
          <button type="button" onClick={() => ir('operacion', 'ot-maquinas')}>Parada</button>
          <button type="button" onClick={() => ir('bitacora', 'ot-novedad')}>Novedad</button>
          <button type="button" onClick={() => ir('entrega', 'ot-fotos')}>Foto</button>
        </nav>)}
    </div>
  );
}
