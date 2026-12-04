'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useMemo, useState, useTransition } from 'react';
import { registrarEvento, type EventoNuevo } from './acciones';
import { encolar } from './cola';
import { esFaltaDeSenal } from '@/lib/colaPlanta';
import { BOTONES_EVENTO, type BotonEvento } from '@/lib/turnos';
import Teclado from './Teclado';
import { DESTINOS_MERMA, type DestinoMerma } from '@/lib/balance';

export interface LoteSilo { id: string; codigo: string; clase: 'materia_prima' | 'aditivo' | 'subproducto'; estado: string; saldo_kg: number; producto: string; producto_id?: string; proveedor: string | null; lineas?: string[] }
export interface SiloConsumo { id: string; codigo: string; nombre: string | null; lotes: LoteSilo[] }
interface Opcion { id: string; nombre: string; destino?: string | null }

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
const uid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16); }));

/** Registrar un evento del turno (diseño «Registro de turnos - v2»): opciones, campo numérico del equipo y lo que va a registrar. */
export default function RegistrarEvento({ turnoId, tipo, linea, lineaId, silos, motivos, etapas, equipos }: {
  turnoId: string; tipo: BotonEvento; linea: string; lineaId?: string;
  silos: SiloConsumo[]; motivos: Opcion[]; etapas: Opcion[]; equipos: Opcion[];
}) {
  const router = useRouter();
  const [id, setId] = useState(uid);
  const [guardado, setGuardado] = useState<string | null>(null);
  const [valor, setValor] = useState('');
  const [siloId, setSiloId] = useState<string | null>(silos.length === 1 ? silos[0]!.id : null);
  const [loteId, setLoteId] = useState('');
  const [motivoId, setMotivoIdBase] = useState(motivos.length === 1 ? motivos[0]!.id : '');
  // T1a: a dónde va la merma. Al elegir el motivo se propone su destino; el jefe lo puede cambiar.
  const destinoDe = (mid: string) => (motivos.find((m) => m.id === mid)?.destino ?? 'descarte') as DestinoMerma;
  const [destino, setDestino] = useState<DestinoMerma>(destinoDe(motivoId));
  const setMotivoId = (v: string) => { setMotivoIdBase(v); if (tipo === 'merma') setDestino(destinoDe(v)); };
  const destinos = destinoDe(motivoId) === 'harina' || destino === 'harina'
    ? [...DESTINOS_MERMA, { id: 'harina' as DestinoMerma, nombre: 'Pasa a harina', ayuda: 'Va a la línea de harina: sale de esta línea, recuperado.' }]
    : DESTINOS_MERMA;
  const [etapaId, setEtapaId] = useState('');
  const [equipoId, setEquipoId] = useState(tipo === 'energia' && equipos.length === 1 ? equipos[0]!.id : '');
  const [estimada, setEstimada] = useState(false);
  const [nota, setNota] = useState('');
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

  // Qué falta para poder registrar.
  const falta = (() => {
    if (tipo === 'nota') return nota.trim().length < 2 ? 'Escriba la nota.' : null;
    if (esConsumo && !silo) return 'Elija el silo.';
    if (!n || n <= 0) return `Escriba ${u.etiqueta.toLowerCase()}.`;
    if (esConsumo && n > (loteId ? Number(usables.find((l) => l.id === loteId)?.saldo_kg ?? 0) : disponible)) return `Máximo ${kg(loteId ? Number(usables.find((l) => l.id === loteId)?.saldo_kg ?? 0) : disponible)}.`;
    if ((tipo === 'merma' || tipo === 'parada') && !motivoId) return 'Elija el motivo.';
    if (tipo === 'parada' && n < 10) return 'Se registran paradas de 10 minutos o más.';
    if (tipo === 'humedad' && !etapaId) return 'Elija la etapa.';
    if (tipo === 'humedad' && (n < 2 || n > 30)) return 'La humedad va de 2 a 30 %.';
    if (tipo === 'energia' && !equipoId) return 'Elija el equipo.';
    return null;
  })();

  function registrar() {
    if (falta) return setError(falta);
    const evento: EventoNuevo = esConsumo
      ? { uid: id, tipo: 'consumo', kg: n, silo_id: silo!.id, lote_id: loteId || null, clase }
      : tipo === 'merma' ? { uid: id, tipo: 'merma', kg: n, motivo_id: motivoId, etapa_id: etapaId || null, estimada, destino }
      : tipo === 'parada' ? { uid: id, tipo: 'parada', minutos: n, motivo_id: motivoId, equipo_id: equipoId || null }
      : tipo === 'humedad' ? { uid: id, tipo: 'humedad', valor: n, etapa_id: etapaId }
      : tipo === 'energia' ? { uid: id, tipo: 'energia', valor: n, equipo_id: equipoId }
      : { uid: id, tipo: 'nota', nota: nota.trim() };
    if (nota.trim() && tipo !== 'nota') evento.nota = nota.trim();
    const resumen = tipo === 'nota' ? 'nota' : `${mostrar(valor)} ${u.sufijo}`;

    // Sin señal: queda guardado en la tableta y se envía solo al volver (mismo uid, no se duplica).
    const guardarSinSenal = () => {
      const titulo = `${BOTONES_EVENTO.find((b) => b.id === tipo)?.titulo ?? 'Registro'}${tipo === 'nota' ? '' : ` · ${resumen}`}`;
      const detalle = esConsumo ? silo?.codigo ?? ''
        : tipo === 'nota' ? nota.trim()
        : [motivos.find((m) => m.id === motivoId)?.nombre, etapas.find((x) => x.id === etapaId)?.nombre, equipos.find((x) => x.id === equipoId)?.nombre].filter(Boolean).join(' · ');
      if (!encolar({ turnoId, evento: { ...evento }, creado: new Date().toISOString(), titulo, detalle })) {
        return setError('Sin señal y este equipo no pudo guardar el registro. Anótelo en papel y regístrelo cuando vuelva la señal.');
      }
      setGuardado(`Sin señal: «${titulo}» quedó guardado en este equipo y se enviará solo cuando vuelva la señal. Puede registrar otro aquí.`);
      setValor(''); setNota(''); setLoteId(''); setEstimada(false); setId(uid());
    };
    if (typeof navigator !== 'undefined' && !navigator.onLine) return guardarSinSenal();
    iniciar(async () => {
      try {
        const r = await registrarEvento(turnoId, evento);
        if (!r.ok) return setError(r.mensaje);
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(resumen)}`);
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
          {opciones('1. Motivo de la merma', motivos, motivoId, setMotivoId)}
          {opciones('2. Etapa', etapas, etapaId, setEtapaId, true)}
          <h2 className="pl-paso">3. ¿A dónde va?</h2>
          <div className="pl-chips">
            {destinos.map((d) => (
              <button key={d.id} type="button" className={destino === d.id ? 'activo' : undefined} aria-pressed={destino === d.id}
                onClick={() => { setError(null); setDestino(d.id); }}>{d.nombre}</button>
            ))}
          </div>
          <p className="ayuda">{destinos.find((d) => d.id === destino)?.ayuda}</p>
          <label className="pl-casilla"><input type="checkbox" checked={estimada} onChange={(e) => setEstimada(e.target.checked)} /> No se pesó: es una estimación</label>
        </>)}
        {tipo === 'parada' && (<>
          {opciones('1. Motivo de la parada', motivos, motivoId, setMotivoId)}
          {opciones('2. Equipo', equipos, equipoId, setEquipoId, true)}
        </>)}
        {tipo === 'humedad' && opciones('1. ¿En qué etapa midió?', etapas, etapaId, setEtapaId)}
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

        {tipo !== 'nota' && n != null && n > 0 && (
          <div className="pl-va-registrar">
            <small>Va a registrar</small>
            <strong>{mostrar(valor)} {u.sufijo}</strong>
            <span>{esConsumo ? `${tipo === 'aditivo' ? 'de aditivo' : clase === 'subproducto' ? 'de subproducto' : 'de soya'}${silo ? ` del silo ${silo.codigo}` : ''} para ${linea}` : linea}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        {tipo !== 'nota' && (
          <Teclado etiqueta={tipo === 'parada' ? 'Minutos de parada' : tipo === 'humedad' ? 'Humedad medida' : tipo === 'energia' ? 'Lectura del medidor' : esConsumo ? 'Kilos consumidos' : 'Kilos'}
            sufijo={u.sufijo} valor={valor} decimales={u.decimales} onCambio={(v) => { setError(null); setGuardado(null); setValor(v); }} />
        )}
        {guardado && <div role="status" className="mensaje-ok pl-guardado-tableta">{guardado}</div>}
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente}>
          {pendiente ? 'Registrando…' : tipo === 'nota' ? 'Registrar nota' : `Registrar ${n ? `${mostrar(valor)} ${u.sufijo}` : ''}`}
        </button>
        {esConsumo && silo && <p className="ayuda">Máximo {kg(disponible)} (saldo disponible del silo).</p>}
        <Link href={`/planta/${turnoId}`} className="enlace-cancelar">Cancelar</Link>
      </aside>
    </div>
  );
}
