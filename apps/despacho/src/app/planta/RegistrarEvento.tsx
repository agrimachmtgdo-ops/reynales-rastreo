'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useMemo, useState, useTransition } from 'react';
import { registrarEvento, type EventoNuevo } from './acciones';
import { encolar } from './cola';
import { esFaltaDeSenal } from '@/lib/colaPlanta';
import { BOTONES_EVENTO, TIPOS_PARADA, type BotonEvento, type TipoParada } from '@/lib/turnos';
import { horaAhoraBolivia, type ParadaTurno } from '@/lib/oee';
import ParadasTurno from './ParadasTurno';
import Teclado from './Teclado';
import { GRUPOS_MERMA, grupoDeDestino, nombreDestino } from '@/lib/balance';
import { CATEGORIAS, equipoObligatorio } from '@/lib/reportesProduccion';
import { avisoParadaApertura, avisoRangoHumedad, destinoCorto, motivosPorUso, puntosHumedad, type EtapaHumedad, type PuntoHumedad } from '@/lib/turnoPlanta';

export interface LoteSilo { id: string; codigo: string; clase: 'materia_prima' | 'aditivo' | 'subproducto'; estado: string; saldo_kg: number; producto: string; producto_id?: string; proveedor: string | null; lineas?: string[] }
export interface SiloConsumo { id: string; codigo: string; nombre: string | null; lotes: LoteSilo[] }
interface Opcion { id: string; nombre: string; destino?: string | null; silo_id?: string | null; silo?: { codigo: string } | null; categoria?: string | null; parada_tipo?: TipoParada | null; etapa_id?: string | null }

const UNIDAD: Record<BotonEvento, { etiqueta: string; sufijo: string; decimales: boolean }> = {
  soya: { etiqueta: 'Kilos', sufijo: 'kg', decimales: false },
  aditivo: { etiqueta: 'Kilos', sufijo: 'kg', decimales: true },
  merma: { etiqueta: 'Kilos', sufijo: 'kg', decimales: true },
  parada: { etiqueta: 'Minutos', sufijo: 'min', decimales: false },
  humedad: { etiqueta: 'Humedad', sufijo: '%', decimales: true },
  energia: { etiqueta: 'Lectura', sufijo: 'kWh', decimales: true },
  nota: { etiqueta: '', sufijo: '', decimales: false },
};

const numero = (t: string) => (t === '' ? null : Number(t.replace(',', '.')));
/** «6000» → «6.000»; «12,5» se queda. */
const mostrar = (t: string) => {
  if (!t) return '0';
  const [ent, dec] = t.split(',');
  return Number(ent || 0).toLocaleString('es-BO') + (dec !== undefined ? `,${dec}` : '');
};
const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const kg1 = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const uid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16); }));

/** Registrar un evento del turno (diseño «Registro de turnos - v2»): opciones, campo numérico del equipo y lo que va a registrar. */
export default function RegistrarEvento({ turnoId, tipo, linea, lineaId, silos, motivos, etapas, equipos, paradas = [], silosDescarte = [], usos = {}, desde = null, harina = false, etapaObligatoria = false }: {
  turnoId: string; tipo: BotonEvento; linea: string; lineaId?: string;
  silos: SiloConsumo[]; motivos: Opcion[]; etapas: EtapaHumedad[]; equipos: Opcion[];
  /** Obs. 8: veces que se usó cada motivo de parada en la línea (los más usados van como botones). */
  usos?: Record<string, number>;
  /** Obs. 14: desde cuándo cuenta el turno (apertura real o marcha anotada); una parada anterior se recorta. */
  desde?: string | null;
  /** Línea estimada (harina): humedad de entrada y salida de extrusora. */
  harina?: boolean;
  /** Control «merma_etapa_obligatoria» encendido. */
  etapaObligatoria?: boolean;
  /** T2c: paradas del turno (con «Terminar parada» en la abierta). */
  paradas?: ParadaTurno[];
  /** M2: silos que guardan descarte; el jefe elige uno o «No entra a silo». */
  silosDescarte?: { id: string; codigo: string; nombre: string | null }[];
}) {
  const router = useRouter();
  const [id, setId] = useState(uid);
  const [guardado, setGuardado] = useState<string | null>(null);
  const [valor, setValor] = useState('');
  const [siloId, setSiloId] = useState<string | null>(silos.length === 1 ? silos[0]!.id : null);
  const [loteId, setLoteId] = useState('');
  const [motivoId, setMotivoIdBase] = useState(motivos.length === 1 ? motivos[0]!.id : '');
  // M1: el grupo de la merma sale del motivo (Catálogos → Planta → Motivos); el jefe no lo cambia.
  // M2: en el descarte el silo es opcional (por defecto el del motivo; '' = no entra a silo).
  const [siloDescarte, setSiloDescarte] = useState<string>(motivos.find((m) => m.id === motivoId)?.silo_id ?? '');
  const setMotivoId = (v: string) => {
    setMotivoIdBase(v);
    const m = motivos.find((x) => x.id === v);
    setSiloDescarte(m?.silo_id ?? '');
    // P3: el tipo de la parada sale del tipo habitual del motivo (el jefe puede cambiarlo).
    if (tipo === 'parada' && m?.parada_tipo) setTipoParada(m.parada_tipo);
    // Obs. 12: la etapa de la merma sale del motivo, si la tiene (el jefe puede cambiarla).
    if (tipo === 'merma' && m?.etapa_id && etapas.some((x) => x.id === m.etapa_id)) setEtapaId(m.etapa_id);
  };
  const destinoElegido = motivos.find((m) => m.id === motivoId)?.destino ?? 'descarte';
  const grupoElegido = grupoDeDestino(destinoElegido);
  const siloElegido = grupoElegido === 'descarte'
    ? (silosDescarte.find((s) => s.id === siloDescarte)?.codigo ?? null)
    : (motivos.find((m) => m.id === motivoId)?.silo?.codigo ?? null);
  const [etapaId, setEtapaId] = useState(() => {
    const e = tipo === 'merma' ? motivos.find((m) => m.id === motivoId)?.etapa_id : null;
    return e && etapas.some((x) => x.id === e) ? e : '';
  });
  // Obs. 1 y 2: humedad por punto (entrada / salida de extrusora), cada uno con su etapa del balance y su rango.
  const puntos = tipo === 'humedad' ? puntosHumedad(etapas, harina) : [];
  const [punto, setPunto] = useState<PuntoHumedad | null>(null);
  const puntoSel = puntos.find((p) => p.punto === punto) ?? null;
  // Obs. 8: motivos de parada más usados como botones; el resto en una lista.
  const { frecuentes, resto } = motivosPorUso(motivos, usos, 5);
  const [equipoId, setEquipoId] = useState(tipo === 'energia' && equipos.length === 1 ? equipos[0]!.id : '');
  const [estimada, setEstimada] = useState(false);
  // T2c: parada con tipo, hora de inicio y de fin (vacío = la línea sigue parada).
  const [tipoParada, setTipoParada] = useState<TipoParada>(motivos.find((m) => m.id === motivoId)?.parada_tipo ?? 'no_planificada');
  const [inicio, setInicio] = useState(() => (tipo === 'parada' ? horaAhoraBolivia() : ''));
  const [fin, setFin] = useState('');
  const hayAbierta = paradas.some((x) => x.inicio && !x.fin);
  const antesApertura = tipo === 'parada' ? avisoParadaApertura(inicio, fin, desde, Date.now()) : null;
  const [nota, setNota] = useState('');
  // Producción · Fase 2: hora real del hecho si se carga después (la hora de carga la pone la base).
  const [horaReal, setHoraReal] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  const u = UNIDAD[tipo];
  const esConsumo = tipo === 'soya' || tipo === 'aditivo';
  const silo = silos.find((s) => s.id === siloId);
  const claseDe = (s?: SiloConsumo) => (tipo === 'aditivo' ? 'aditivo' : s?.lotes.find((l) => l.clase === 'subproducto' && l.estado === 'liberado') && !s?.lotes.some((l) => l.clase === 'materia_prima' && l.estado === 'liberado') ? 'subproducto' : 'materia_prima');
  const clase = claseDe(silo);
  const usables = (silo?.lotes ?? []).filter((l) => l.clase === clase && l.estado === 'liberado');
  const disponible = usables.reduce((t, l) => t + Number(l.saldo_kg), 0);
  // Aviso (no bloquea): el tipo de este silo está marcado para otras líneas.
  const ajenos = lineaId ? [...new Set(usables.filter((l) => l.lineas?.length && !l.lineas.includes(lineaId)).map((l) => l.producto))] : [];
  const n = numero(valor);
  // Auditoría de turnos · Fase B: el aditivo se pesa en planta; su peso real se registra aunque pase el saldo del
  // sistema (sale lo que hay y queda el aviso de cuánto falta registrar en la recepción).
  const pasaSaldo = tipo === 'aditivo' && !loteId && disponible > 0 && !!n && n > disponible;

  // Qué lotes salen: el más antiguo primero, o el elegido a mano.
  const salen = useMemo(() => {
    if (!esConsumo || !n || n <= 0) return [];
    const lista = loteId ? usables.filter((l) => l.id === loteId) : usables;
    const out: { lote: LoteSilo; kg: number }[] = [];
    let falta = n;
    for (const l of lista) {
      if (falta <= 0) break;
      const k = Math.min(Number(l.saldo_kg), falta);
      out.push({ lote: l, kg: k });
      falta -= k;
    }
    return out;
  }, [esConsumo, n, loteId, usables]);

  const categoriaParada = tipo === 'parada' ? motivos.find((m) => m.id === motivoId)?.categoria ?? null : null;
  const pideEquipo = tipo === 'parada' && equipoObligatorio(categoriaParada, tipoParada, equipos.length > 0);

  // Qué falta para poder registrar.
  const falta = (() => {
    if (tipo === 'nota') return nota.trim().length < 2 ? 'Escriba la nota.' : null;
    if (tipo === 'parada') {
      if (!motivoId) return 'Elija el motivo.';
      if (pideEquipo && !equipoId) return `Indique el equipo que falló: en las fallas ${categoriaParada === 'electrica' ? 'eléctricas' : 'mecánicas'} el equipo es obligatorio.`;
      if (!/^\d{1,2}:\d{2}$/.test(inicio)) return 'Escriba la hora de inicio (ej. 09:15).';
      if (fin && !/^\d{1,2}:\d{2}$/.test(fin)) return 'Escriba la hora de fin (ej. 09:40) o déjela vacía.';
      if (!fin && hayAbierta) return 'Ya hay una parada abierta: termínela abajo antes de abrir otra, o escriba la hora de fin.';
      if (antesApertura?.estado === 'rechaza') return antesApertura.texto;
      return null;
    }
    if (esConsumo && !silo) return 'Elija el silo.';
    if (!n || n <= 0) return `Escriba ${u.etiqueta.toLowerCase()}.`;
    if (esConsumo && !pasaSaldo && n > (loteId ? Number(usables.find((l) => l.id === loteId)?.saldo_kg ?? 0) : disponible)) return `Máximo ${kg(loteId ? Number(usables.find((l) => l.id === loteId)?.saldo_kg ?? 0) : disponible)}.`;
    if (tipo === 'merma' && !motivoId) return 'Elija el motivo.';
    if (tipo === 'merma' && etapaObligatoria && !etapaId) return 'Indique la etapa donde salió la merma.';
    if (tipo === 'humedad' && puntos.length && !puntoSel) return '¿Dónde midió? Elija entrada o salida.';
    if (tipo === 'humedad' && !etapaId) return 'Elija la etapa.';
    if (tipo === 'humedad' && (n < 2 || n > 30)) return 'La humedad va de 2 a 30 %.';
    if (tipo === 'energia' && !equipoId) return 'Elija el equipo.';
    return null;
  })();

  function registrar() {
    if (falta) return setError(falta);
    const evento: EventoNuevo = esConsumo
      ? { uid: id, tipo: 'consumo', kg: n, silo_id: silo!.id, lote_id: loteId || null, clase }
      : tipo === 'merma' ? { uid: id, tipo: 'merma', kg: n, motivo_id: motivoId, etapa_id: etapaId || null, estimada, ...(grupoElegido === 'descarte' ? { silo_id: siloDescarte || null } : {}) }
      : tipo === 'parada' ? { uid: id, tipo: 'parada', motivo_id: motivoId, equipo_id: equipoId || null, parada_tipo: tipoParada, inicio, fin: fin || null }
      : tipo === 'humedad' ? { uid: id, tipo: 'humedad', valor: n, etapa_id: puntoSel?.etapa.id ?? etapaId }
      : tipo === 'energia' ? { uid: id, tipo: 'energia', valor: n, equipo_id: equipoId }
      : { uid: id, tipo: 'nota', nota: nota.trim() };
    if (nota.trim() && tipo !== 'nota') evento.nota = nota.trim();
    if (horaReal && tipo !== 'parada') evento.hora_real = horaReal;
    const resumen = tipo === 'nota' ? 'nota' : tipo === 'parada' ? (fin ? `parada de ${inicio} a ${fin}` : `parada desde ${inicio} (sigue abierta)`) : `${mostrar(valor)} ${u.sufijo}`;

    // Sin señal: queda guardado en la tableta y se envía solo al volver (mismo uid, no se duplica).
    const guardarSinSenal = () => {
      const titulo = `${BOTONES_EVENTO.find((b) => b.id === tipo)?.titulo ?? 'Registro'}${tipo === 'nota' || tipo === 'parada' ? '' : ` · ${resumen}`}${tipo === 'parada' ? ` · ${fin ? `${inicio} a ${fin}` : `desde ${inicio}`}` : ''}`;
      const detalle = esConsumo ? silo?.codigo ?? ''
        : tipo === 'nota' ? nota.trim()
        : [motivos.find((m) => m.id === motivoId)?.nombre, etapas.find((x) => x.id === etapaId)?.nombre, equipos.find((x) => x.id === equipoId)?.nombre].filter(Boolean).join(' · ');
      if (!encolar({ turnoId, evento: { ...evento }, creado: new Date().toISOString(), titulo, detalle })) {
        return setError('Sin señal y este equipo no pudo guardar el registro. Anótelo en papel y regístrelo cuando vuelva la señal.');
      }
      setGuardado(`Sin señal: «${titulo}» quedó guardado en este equipo y se enviará solo cuando vuelva la señal. Puede registrar otro aquí.`);
      setValor(''); setNota(''); setHoraReal(''); setLoteId(''); setEstimada(false); setFin(''); setId(uid());
    };
    if (typeof navigator !== 'undefined' && !navigator.onLine) return guardarSinSenal();
    iniciar(async () => {
      try {
        const r = await registrarEvento(turnoId, evento, { linea, punto: puntoSel ? `${puntoSel.titulo.toLowerCase()}, ${puntoSel.material}` : null });
        if (!r.ok) return setError(r.mensaje);
        // Obs. 15: el aviso completo (qué, cuánto, motivo, dónde y lote) lo arma el servidor con lo que guardó la base.
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(r.mensaje && r.mensaje !== 'Registrado.' ? r.mensaje : resumen)}`);
      } catch (e) {
        if (esFaltaDeSenal(e, typeof navigator === 'undefined' || navigator.onLine)) return guardarSinSenal();
        setError('No se pudo registrar. Vuelva a intentar; no se duplica.');
      }
    });
  }

  const opciones = (titulo: string, lista: Opcion[], elegido: string, elegir: (v: string) => void, opcional = false) => (
    <>
      <h2 className="pl-paso">{titulo}{opcional && <small> (opcional)</small>}</h2>
      <div className="pl-chips">
        {lista.map((o) => (
          <button key={o.id} type="button" className={elegido === o.id ? 'activo' : undefined} aria-pressed={elegido === o.id}
            onClick={() => { setError(null); elegir(elegido === o.id && opcional ? '' : o.id); }}>{o.nombre}</button>
        ))}
        {lista.length === 0 && <p className="ayuda">No hay opciones cargadas en Catálogos → Planta.</p>}
      </div>
    </>
  );

  return (
    <div className="pl-dos">
      <div className="pl-columna">
        {esConsumo && (<>
          <h2 className="pl-paso">1. ¿De qué silo sale?</h2>
          <div className="pl-silos">
            {silos.map((s) => {
              const c = claseDe(s);
              const libres = s.lotes.filter((l) => l.clase === c && l.estado === 'liberado');
              const cuarentena = s.lotes.filter((l) => l.estado !== 'liberado').length;
              return (
                <button key={s.id} type="button" className={`pl-silo${siloId === s.id ? ' activo' : ''}`} aria-pressed={siloId === s.id}
                  onClick={() => { setSiloId(s.id); setLoteId(''); setError(null); }}>
                  <strong>{s.codigo}</strong>
                  {libres[0] && <small className="pl-silo-tipo">{[...new Set(libres.map((l) => l.producto))].join(' · ')}</small>}
                  <span>{c === 'subproducto' ? 'Subproducto · ' : ''}{kg(libres.reduce((t, l) => t + Number(l.saldo_kg), 0))} · {libres.length} lote{libres.length === 1 ? '' : 's'}</span>
                  {cuarentena > 0 && <small>{cuarentena} en cuarentena</small>}
                </button>
              );
            })}
            {silos.length === 0 && <p className="ayuda">No hay silos con {tipo === 'aditivo' ? 'aditivos' : 'soya'} disponible. Registre primero la recepción.</p>}
          </div>
          {silo && ajenos.length > 0 && (
            <p className="pl-aviso-tipo" role="status">Aviso: {ajenos.join(' y ')} no está marcada para la línea {linea}. Puede registrarlo igual si el jefe lo indica.</p>
          )}
          {silo && (<>
            <h2 className="pl-paso">2. Qué lotes salen {loteId ? '(elegido a mano)' : '(el más antiguo primero)'}</h2>
            <div className="pl-lotes">
              {(salen.length ? salen : usables.slice(0, 1).map((l) => ({ lote: l, kg: 0 }))).map(({ lote, kg: k }) => (
                <div key={lote.id}>
                  <span><strong>{lote.codigo}{lote.proveedor ? ` · ${lote.proveedor}` : ''}</strong>
                    <small>Saldo {kg(Number(lote.saldo_kg))}{k ? (Number(lote.saldo_kg) - k <= 0 ? ' · queda en 0' : ` · quedan ${kg(Number(lote.saldo_kg) - k)}`) : ''}</small></span>
                  <b>{k ? kg(k) : '—'}</b>
                </div>
              ))}
            </div>
            <label className="pl-lote-mano">Elegir un lote a mano (si el jefe lo indica)
              <select value={loteId} onChange={(e) => { setLoteId(e.target.value); setError(null); }}>
                <option value="">— El más antiguo primero —</option>
                {usables.map((l) => <option key={l.id} value={l.id}>{l.codigo} · {kg(Number(l.saldo_kg))}</option>)}
              </select>
            </label>
          </>)}
        </>)}

        {tipo === 'merma' && (<>
          <h2 className="pl-paso">1. Motivo <small>solo los de {linea || 'la línea'}</small></h2>
          <div className="pl-grupos-merma">
            {GRUPOS_MERMA.map((g) => {
              const lista = motivos.filter((m) => grupoDeDestino(m.destino) === g.id);
              return (
                <div key={g.id} className={`pl-grupo-merma pl-grupo-${g.id}`}>
                  <p className="pl-grupo-titulo"><strong>{g.nombre}</strong></p>
                  {lista.map((m) => (
                    <button key={m.id} type="button" className={motivoId === m.id ? 'activo' : undefined} aria-pressed={motivoId === m.id}
                      onClick={() => { setError(null); setMotivoId(m.id); }}>
                      <span>{m.nombre}</span>
                      {m.silo?.codigo && <small>{g.id === 'aprovechado' ? `${nombreDestino(m.destino)} · ` : ''}{m.silo.codigo}</small>}
                    </button>
                  ))}

                </div>
              );
            })}
            {motivos.length === 0 && <p className="ayuda">No hay motivos cargados en Catálogos → Planta.</p>}
          </div>
          {opciones(etapaObligatoria ? '2. Etapa *' : '2. Etapa', etapas, etapaId, setEtapaId, !etapaObligatoria)}
          {motivoId && grupoElegido === 'descarte' && (<>
            <h2 className="pl-paso">3. Silo de descarte <small>(opcional)</small></h2>
            <div className="pl-chips">
              {silosDescarte.map((s) => (
                <button key={s.id} type="button" className={siloDescarte === s.id ? 'activo' : undefined} aria-pressed={siloDescarte === s.id}
                  onClick={() => { setError(null); setSiloDescarte(s.id); }}>{s.codigo}{s.nombre ? ` · ${s.nombre}` : ''}</button>
              ))}
              <button type="button" className={siloDescarte === '' ? 'activo' : undefined} aria-pressed={siloDescarte === ''}
                onClick={() => { setError(null); setSiloDescarte(''); }}>No entra a silo</button>
            </div>
          </>)}
          {motivoId && (
            <p className={`pl-va-a pl-grupo-${grupoElegido}`} role="status">
              <strong>{destinoCorto(grupoElegido === 'aprovechado' ? 'aprovechado' : grupoElegido === 'reproceso' ? 'reproceso' : 'descarte', siloElegido)}</strong>
            </p>
          )}
          <label className="pl-casilla"><input type="checkbox" checked={estimada} onChange={(e) => setEstimada(e.target.checked)} /> No se pesó: es una estimación</label>
        </>)}
        {tipo === 'parada' && (<>
          {opciones('1. Motivo', frecuentes, motivoId, setMotivoId)}
          {resto.length > 0 && (
            <label className="pt-otro-motivo">Otro motivo
              <select value={resto.some((m) => m.id === motivoId) ? motivoId : ''} onChange={(e) => { setError(null); setMotivoId(e.target.value); }}>
                <option value="">— Elegir de la lista —</option>
                {resto.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              </select>
            </label>
          )}
          {categoriaParada && <p className="ayuda">Categoría: <strong>{CATEGORIAS[categoriaParada] ?? categoriaParada}</strong> (sale del motivo)</p>}
          <h2 className="pl-paso">2. Tipo <small>sale del motivo; puede cambiarlo</small></h2>
          <div className="pl-chips">
            {TIPOS_PARADA.map((x) => (
              <button key={x.id} type="button" className={tipoParada === x.id ? 'activo' : undefined} aria-pressed={tipoParada === x.id}
                onClick={() => { setError(null); setTipoParada(x.id); }}>{x.texto}</button>
            ))}
          </div>
          <p className="ayuda">{tipoParada === 'planificada' ? 'No resta disponibilidad.'
            : tipoParada === 'externa' ? 'Resta disponibilidad; se muestra aparte.'
            : 'Resta disponibilidad.'}</p>
          {opciones(pideEquipo ? '3. Equipo que falló *' : '3. Equipo', equipos, equipoId, setEquipoId, !pideEquipo)}
        </>)}
        {tipo === 'humedad' && (puntos.length ? (<>
          <h2 className="pl-paso">1. ¿Dónde midió?</h2>
          <div className="pl-chips pt-puntos">
            {puntos.map((p) => (
              <button key={p.punto} type="button" className={punto === p.punto ? 'activo' : undefined} aria-pressed={punto === p.punto}
                onClick={() => { setError(null); setPunto(p.punto); setEtapaId(p.etapa.id); }}>
                <span>{p.titulo}</span>
                <small>{p.material} · {p.min.toLocaleString('es-BO')} a {p.max.toLocaleString('es-BO')} %</small>
              </button>
            ))}
          </div>
          {avisoRangoHumedad(n, puntoSel) && <p role="status" className="pt-aviso-oro">{avisoRangoHumedad(n, puntoSel)}</p>}
        </>) : opciones('1. ¿En qué etapa midió?', etapas, etapaId, setEtapaId))}
        {tipo === 'energia' && opciones('1. ¿Qué medidor?', equipos, equipoId, setEquipoId)}

        {tipo === 'nota' ? (
          <label className="pl-novedades"><span className="pl-paso">Nota</span>
            <textarea value={nota} onChange={(e) => { setNota(e.target.value); setError(null); }} rows={5} maxLength={500} placeholder="Ej. Cambio de silo SL-01 a SL-02" />
          </label>
        ) : (
          <details className="pl-nota-extra">
            <summary>Agregar una nota (opcional)</summary>
            <textarea value={nota} onChange={(e) => setNota(e.target.value)} rows={2} maxLength={500} />
          </details>
        )}
        {tipo !== 'parada' && (
          <details className="pl-nota-extra" open={!!horaReal}>
            <summary>¿Pasó antes? Anote la hora real (opcional)</summary>
            <label>Hora real <input type="time" value={horaReal} onChange={(e) => { setHoraReal(e.target.value); setError(null); }} /></label>
            <small>Si lo carga tarde, escriba en la nota por qué.</small>
          </details>
        )}

        {tipo === 'parada' && <ParadasTurno turnoId={turnoId} paradas={paradas} />}

        {tipo !== 'nota' && tipo !== 'parada' && n != null && n > 0 && (
          <div className="pl-va-registrar">
            <small>Va a registrar</small>
            <strong>{mostrar(valor)} {u.sufijo}</strong>
            <span>{esConsumo ? `${tipo === 'aditivo' ? 'de aditivo' : clase === 'subproducto' ? 'de subproducto' : 'de soya'}${silo ? ` del silo ${silo.codigo}` : ''} para ${linea}` : linea}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        {tipo === 'parada' && (
          <div className="pl-horas-parada">
            <label>Inicio
              <input type="time" value={inicio} required onChange={(e) => { setError(null); setGuardado(null); setInicio(e.target.value); }} />
            </label>
            <label>Fin <small>(vacío si sigue parada)</small>
              <input type="time" value={fin} onChange={(e) => { setError(null); setGuardado(null); setFin(e.target.value); }} />
            </label>
            {antesApertura?.minutos != null && antesApertura.estado !== 'rechaza' && <span className="pt-minutos">{antesApertura.minutos} min</span>}
            {antesApertura?.texto && <p role="status" className={antesApertura.estado === 'rechaza' ? 'mensaje-error' : 'pt-aviso-oro'}>{antesApertura.texto}</p>}
            <p className="ayuda">Sin fin, la línea queda parada hasta «Terminar parada». No puede empezar antes de la apertura ni cruzarse con otra parada.</p>
          </div>
        )}
        {tipo !== 'nota' && tipo !== 'parada' && (
          <Teclado etiqueta={tipo === 'humedad' ? 'Humedad medida' : tipo === 'energia' ? 'Lectura del medidor' : esConsumo ? 'Kilos consumidos' : 'Kilos'}
            sufijo={u.sufijo} valor={valor} decimales={u.decimales} onCambio={(v) => { setError(null); setGuardado(null); setValor(v); }} />
        )}
        {guardado && <div role="status" className="mensaje-ok pl-guardado-tableta">{guardado}</div>}
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente}>
          {pendiente ? 'Registrando…' : tipo === 'nota' ? 'Registrar nota' : tipo === 'parada' ? 'Registrar parada' : `Registrar ${n ? `${mostrar(valor)} ${u.sufijo}` : ''}`}
        </button>
        {esConsumo && silo && !pasaSaldo && <p className="ayuda">{tipo === 'aditivo' ? `Saldo en el sistema: ${kg1(disponible)}. Escriba el peso real aunque sea mayor.` : `Máximo ${kg(disponible)} (saldo disponible del silo).`}</p>}
        {pasaSaldo && n != null && <p role="status" className="pt-aviso-oro">El peso real pasa el saldo del sistema en {kg1(n - disponible)}: sale lo que hay ({kg1(disponible)}) y queda el aviso para registrar la recepción del aditivo.</p>}
        <Link href={`/planta/${turnoId}`} className="enlace-cancelar">Cancelar</Link>
      </aside>
    </div>
  );
}
