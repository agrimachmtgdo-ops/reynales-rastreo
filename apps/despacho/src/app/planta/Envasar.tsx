'use client';
import Link from 'next/link';
import SenueloAutollenado from '@/componentes/SenueloAutollenado';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { envasar, olvidarFirma, registrarMuestra } from './acciones';
import { encolar, guardarPin } from './cola';
import { esFaltaDeSenal } from '@/lib/colaPlanta';
import Teclado, { leerNumero, mostrarNumero, nuevoUid } from './Teclado';
import { resumenMuestra } from '@/lib/operacionTurno';
import { kgConUltimo, leerUltimo, muyDistinto, RESPALDOS } from '@/lib/ultimoSaco';
import { PRESENTACIONES, horaBolivia, type Presentacion } from '@/lib/turnos';

export interface ProductoEnvasado { id: string; nombre: string; codigo: string | null; clase_tamano: string | null }
export interface LoteTurno { id: string; codigo: string; producto_id: string; presentacion: Presentacion; estado: string; clase: string; silo_id: string | null; unidades: number | null; kg: number }
interface Jefe { id: string; nombre: string }
/** E3b: silo de producto de la línea (harina integral) del que sale lo envasado. */
export interface SiloEnvasado { id: string; codigo: string; nombre: string | null; saldo_kg: number; lote: string | null }

const kg1 = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })} kg`;
const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Envasado del turno (diseño «Registro de turnos - v2»): producto, presentación, sacos y PIN del jefe. */
export default function Envasar({ turnoId, linea, productos, lotes, jefes, jefeInicial, muestras = [], firma = null, silos = [], conUltimo = false }: {
  turnoId: string; linea: string; productos: ProductoEnvasado[]; lotes: LoteTurno[]; jefes: Jefe[]; jefeInicial: string;
  /** E3b: silos de producto de la línea; con silos, lo envasado sale de uno de ellos. */
  silos?: SiloEnvasado[];
  /** La base ya lleva el peso real del último bulto. */
  conUltimo?: boolean;
  /** T2a: firma vigente del jefe en este navegador (30 minutos): no se pide el PIN. */
  firma?: { jefeId: string; vence: string } | null;
  /** Muestras de 5 sacos ya registradas en el turno (T1b). */
  muestras?: { presentacion: string; promedio: number }[];
}) {
  const router = useRouter();
  const [uid, setUid] = useState(nuevoUid);
  const [guardado, setGuardado] = useState<string | null>(null);
  const [productoId, setProductoId] = useState(productos.length === 1 ? productos[0]!.id : '');
  // E3b: si un solo silo tiene harina, se propone ese.
  const conSaldo = silos.filter((x) => Number(x.saldo_kg) > 0);
  const [siloId, setSiloId] = useState(conSaldo.length === 1 ? conSaldo[0]!.id : '');
  const silo = silos.find((x) => x.id === siloId);
  const paso = (n: number) => (silos.length ? n + 1 : n);
  const [pres, setPres] = useState<Presentacion>('saco_50');
  const [valor, setValor] = useState('');
  const [jefeId, setJefeId] = useState(jefeInicial);
  const [pin, setPin] = useState('');
  const [vigente, setVigente] = useState(firma);
  const firmado = !!vigente && vigente.jefeId === jefeId && Date.parse(vigente.vence) > Date.now();
  const [nota, setNota] = useState('');
  const [balanza, setBalanza] = useState('');
  const [incompleto, setIncompleto] = useState(false);
  const [ultimo, setUltimo] = useState({ kg_ultimo: '', respaldo_tipo: 'ticket', respaldo: '', ultimo_confirmado: '' });
  const [error, setError] = useState<string | null>(null);
  // E3 (M7): la base frena una cantidad imposible para la línea; el jefe puede confirmarla y registrar de nuevo.
  const [pideConfirmar, setPideConfirmar] = useState(false);
  const [confirmo, setConfirmo] = useState(false);
  const [pendiente, iniciar] = useTransition();

  const p = PRESENTACIONES.find((x) => x.id === pres)!;
  const granel = pres === 'granel';
  const bigBag = pres === 'big_bag_1200';
  const n = leerNumero(valor);
  const kgBalanza = bigBag ? leerKgTexto(balanza) : null;
  // Peso real del último bulto: solo si se marcó, y no junto con el peso de balanza de todos.
  const declara = conUltimo && incompleto && !granel && kgBalanza == null;
  const leido = declara ? leerUltimo((k) => ultimo[k as keyof typeof ultimo]) : null;
  const kgUltimo = leido?.ok ? leido.datos?.kg_ultimo ?? null : null;
  const kg = n == null ? 0 : granel ? n : kgBalanza ?? kgConUltimo(n, p.kg!, kgUltimo);
  const producto = productos.find((x) => x.id === productoId);
  // Lote del turno al que se suma (mismo producto y presentación, sin liberar).
  const lote = [...lotes].reverse().find((l) => l.clase === 'terminado' && l.producto_id === productoId && l.presentacion === pres
    && (l.estado === 'en_analisis' || l.estado === 'en_produccion'));
  const cantidad = (x: number) => (granel ? `${n0(x)} kg` : `${n0(x)} ${p.unidad}`);

  const falta = !productoId ? 'Elija el producto.'
    : silos.length > 0 && !siloId ? 'Elija el silo de producto del que sale.'
    : !n || n <= 0 ? (granel ? 'Escriba los kg.' : `Escriba cuántos ${p.unidad}.`)
    : !granel && !Number.isInteger(n) ? `Escriba ${p.unidad} enteros.`
    : bigBag && balanza.trim() && (kgBalanza == null || kgBalanza <= 0) ? 'Escriba el peso de balanza en kg, o déjelo vacío.'
    : leido && !leido.ok ? leido.error
    : declara && kgUltimo == null ? 'Escriba cuánto pesó el último bulto o desmarque «Peso real del último».'
    : declara && kgUltimo! > p.kg! * 2 ? `El último bulto no puede pesar más del doble de su nominal (${n0(p.kg!)} kg).`
    : declara && muyDistinto(kgUltimo, p.kg!) && ultimo.ultimo_confirmado !== 'si' ? 'Confirme el peso del último bulto o corríjalo.'
    : !jefeId ? 'Elija el jefe de turno que firma.'
    : !firmado && !/^[0-9]{4,8}$/.test(pin) ? 'Escriba el PIN del jefe de turno (4 a 8 números).'
    : null;

  function registrar() {
    if (falta) return setError(falta);
    setGuardado(null);
    const datos = {
      uid, producto_id: productoId, presentacion: pres, unidades: granel ? null : n, kg: granel ? n : null,
      jefe_id: jefeId, pin: firmado ? '' : pin, nota: nota.trim() || null, kg_balanza: bigBag ? kgBalanza : null,
      ...(silos.length ? { silo_id: siloId } : {}),
      ...(confirmo ? { confirmar_exceso: true } : {}),
      ...(leido?.ok ? leido.datos : null),
    };
    // C5 · Sin señal: queda en la cola de la tableta (mismo uid) y se envía solo al volver. El PIN no se
    // guarda en el equipo: solo en la memoria de esta pantalla hasta que se envía.
    const guardarSinSenal = () => {
      const { pin: pinEscrito, ...sinPin } = datos;
      const titulo = `Envasado · ${cantidad(n!)}`;
      const detalle = [producto?.nombre, p.texto, silo ? `de ${silo.codigo}` : null, jefes.find((j) => j.id === jefeId)?.nombre].filter(Boolean).join(' · ');
      if (!encolar({ turnoId, evento: { ...sinPin, tipo: 'envasado', pide_pin: !firmado }, creado: new Date().toISOString(), titulo, detalle })) {
        return setError('Sin señal y este equipo no pudo guardar el registro. Anótelo en papel y regístrelo cuando vuelva la señal.');
      }
      guardarPin(uid, pinEscrito);
      setGuardado(`Sin señal: «${titulo}» quedó guardado en este equipo y se enviará solo cuando vuelva la señal. No recargue la página hasta que se envíe. Puede registrar otro aquí.`);
      setValor(''); setNota(''); setBalanza(''); setIncompleto(false); setUltimo({ kg_ultimo: '', respaldo_tipo: 'ticket', respaldo: '', ultimo_confirmado: '' }); setPin(''); setUid(nuevoUid());
    };
    if (typeof navigator !== 'undefined' && !navigator.onLine) return guardarSinSenal();
    iniciar(async () => {
      try {
        const r = await envasar(turnoId, datos);
        if (!r.ok) {
          setPin('');
          if (/firma del jefe venció/.test(r.mensaje)) setVigente(null);
          if (/Revise la cantidad/.test(r.mensaje)) setPideConfirmar(true);
          return setError(r.mensaje);
        }
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(`${cantidad(n!)} al lote ${r.codigo ?? ''}`.trim())}`);
      } catch (e) {
        if (esFaltaDeSenal(e, typeof navigator === 'undefined' || navigator.onLine)) return guardarSinSenal();
        setError('No se pudo registrar. Vuelva a intentar; no se duplica.');
      }
    });
  }

  return (
    <div className="pl-dos">
      <div className="pl-columna">
        <h2 className="pl-paso">1. ¿Qué producto sale?</h2>
        <div className="pl-silos">
          {productos.map((x) => (
            <button key={x.id} type="button" className={`pl-silo${productoId === x.id ? ' activo' : ''}`} aria-pressed={productoId === x.id}
              onClick={() => { setProductoId(x.id); setError(null); }}>
              <strong>{x.clase_tamano ?? x.nombre}</strong>
              <span>{x.clase_tamano ? x.nombre : x.codigo ?? ''}</span>
            </button>
          ))}
          {productos.length === 0 && <p className="ayuda">La línea no tiene producto asignado. Asígnelo en Catálogos → Planta → Líneas.</p>}
        </div>

        {silos.length > 0 && (<>
          <h2 className="pl-paso">2. ¿De qué silo sale?</h2>
          <div className="pl-silos">
            {silos.map((x) => (
              <button key={x.id} type="button" className={`pl-silo${siloId === x.id ? ' activo' : ''}`} aria-pressed={siloId === x.id}
                onClick={() => { setSiloId(x.id); setError(null); }}>
                <strong>{x.codigo}</strong>
                <span>{Number(x.saldo_kg) > 0 ? `Con harina${x.lote ? ` · lote ${x.lote}` : ''}` : 'Vacío en libros'}</span>
              </button>
            ))}
          </div>
          <p className="ayuda">Escriba los sacos que contó. El estimado no se muestra aquí para no influir en el conteo. Si no coincide, la diferencia se ve en el cierre de lote del silo.</p>
        </>)}

        <h2 className="pl-paso">{paso(2)}. ¿En qué presentación?</h2>
        <div className="pl-chips pl-chips-anchos">
          {PRESENTACIONES.map((x) => (
            <button key={x.id} type="button" className={pres === x.id ? 'activo' : undefined} aria-pressed={pres === x.id}
              onClick={() => { setPres(x.id); setValor(''); setError(null); }}>{x.texto}</button>
          ))}
        </div>

        {producto && (<>
          <h2 className="pl-paso">{paso(3)}. Lote de este turno</h2>
          <div className="pl-lote-turno">
            <span>
              <strong>{lote ? `${lote.codigo} · ` : 'Lote nuevo · '}{producto.nombre} · {p.texto}</strong>
              <small>{lote
                ? `Ya tiene ${cantidad(granel ? Number(lote.kg) : Number(lote.unidades ?? 0))} de este turno · se suman · queda «en análisis» hasta que Calidad lo libere`
                : 'Se crea con el código de siempre · queda «en análisis» hasta que Calidad lo libere'}</small>
            </span>
            <em className="pl-etiqueta-oro">En análisis</em>
          </div>
        </>)}

        <details className="pl-nota-extra">
          <summary>Agregar una nota (opcional)</summary>
          <textarea value={nota} onChange={(e) => setNota(e.target.value)} rows={2} maxLength={500} />
        </details>

        {(pres === 'saco_50' || pres === 'saco_40') && (
          <MuestraSacos key={pres} turnoId={turnoId} presentacion={pres} nominal={p.kg!}
            hecha={muestras.filter((m) => m.presentacion === pres).at(-1)?.promedio ?? null} />
        )}

        {n != null && n > 0 && producto && (
          <div className="pl-va-registrar">
            <small>Va a registrar</small>
            <strong>{granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad} · ${n0(kg)} kg`}{bigBag ? (kgBalanza ? ' · pesado' : ' · nominal') : ''}{kgUltimo != null ? ' · último con su peso real' : ''}</strong>
            <span>de {producto.nombre} {granel ? 'a granel' : `en ${p.texto.toLowerCase()}`}{silo ? ` desde ${silo.codigo}` : ''} {lote ? `al lote ${lote.codigo} (total ${cantidad((granel ? Number(lote.kg) : Number(lote.unidades ?? 0)) + n)})` : `en un lote nuevo de ${linea}`}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        <Teclado etiqueta={granel ? 'Kilos' : `Cantidad de ${p.unidad}`} sufijo={granel ? 'kg' : p.unidad} valor={valor} decimales={granel}
          onCambio={(v) => { setError(null); setValor(v); setConfirmo(false); setPideConfirmar(false); }} />
        {firmado ? (
          <div className="pl-firma-vigente" role="status">
            <span>Firmado por {jefes.find((j) => j.id === jefeId)?.nombre} · vale hasta {horaBolivia(vigente!.vence)} en este navegador</span>
            <button type="button" className="enlace-archivo" onClick={() => { setVigente(null); setPin(''); void olvidarFirma(); }}>Cambiar jefe</button>
          </div>
        ) : (
          <div className="pl-firma-envasado">
            <SenueloAutollenado />
            <label>Jefe de turno que firma
              <select value={jefeId} onChange={(e) => { setJefeId(e.target.value); setError(null); }}>
                {jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}
              </select>
            </label>
            <label>PIN
              <input type="password" inputMode="numeric" autoComplete="new-password" data-1p-ignore data-lpignore="true" maxLength={8} value={pin} className="pl-pin"
                onChange={(e) => { setPin(e.target.value.replace(/\D/g, '')); setError(null); }} />
            </label>
          </div>
        )}
        {bigBag && (
          <label className="pl-balanza-bb">Peso de balanza (kg, opcional)
            <input inputMode="decimal" autoComplete="off" value={balanza} placeholder={n ? n0(n * p.kg!) : '0'}
              onChange={(e) => { setBalanza(e.target.value); setError(null); }} />
            <small className="ayuda">Sin peso de balanza el big bag queda «Nominal» (1.200 kg).</small>
          </label>
        )}
        {conUltimo && !granel && kgBalanza == null && (
          <label className="pl-confirmo">
            <input type="checkbox" checked={incompleto} onChange={(e) => { setIncompleto(e.target.checked); setError(null); }} />
            <span>Anotar el peso real del último {bigBag ? 'big bag' : 'saco'}</span>
          </label>
        )}
        {declara && (<>
          <label className="pl-balanza-bb">Peso real del último (kg)
            <input inputMode="decimal" autoComplete="off" value={ultimo.kg_ultimo} placeholder={`Nominal: ${n0(p.kg!)}`} onChange={(e) => { setUltimo({ ...ultimo, kg_ultimo: e.target.value, ultimo_confirmado: '' }); setError(null); }} />
          </label>
          <div className="pl-firma-envasado">
            <label>Respaldo
              <select value={ultimo.respaldo_tipo} onChange={(e) => setUltimo({ ...ultimo, respaldo_tipo: e.target.value })}>{RESPALDOS.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}</select>
            </label>
            <label>N.º o detalle
              <input autoComplete="off" maxLength={150} value={ultimo.respaldo} onChange={(e) => { setUltimo({ ...ultimo, respaldo: e.target.value }); setError(null); }} />
            </label>
          </div>
          {muyDistinto(kgUltimo, p.kg!) && (
            <label className="pl-confirmo">
              <input type="checkbox" checked={ultimo.ultimo_confirmado === 'si'} onChange={(e) => { setUltimo({ ...ultimo, ultimo_confirmado: e.target.checked ? 'si' : '' }); setError(null); }} />
              <span>Confirmo que la balanza marcó {kg1(kgUltimo!)}</span>
            </label>
          )}
        </>)}
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        {pideConfirmar && (
          <label className="pl-confirmo">
            <input type="checkbox" checked={confirmo} onChange={(e) => { setConfirmo(e.target.checked); setError(null); }} />
            <span>Confirmo la cantidad</span>
          </label>
        )}
        {guardado && <div role="status" className="mensaje-ok pl-guardado-tableta">{guardado}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente}>
          {pendiente ? 'Registrando…' : `Registrar ${n ? (granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad}`) : ''}`}
        </button>
        <p className="ayuda">{granel ? 'A granel se anotan los kg.' : `Kilos = ${p.unidad} × ${n0(p.kg!)} kg.`} Envasar pide el PIN del jefe; la firma vale 30 minutos en este navegador. Sin señal queda guardado en el equipo y se envía solo, una sola vez. Un error se anula con motivo y se resta del lote.</p>
        <Link href={`/planta/${turnoId}`} className="enlace-cancelar">Cancelar</Link>
      </aside>
    </div>
  );
}

/** Kg escritos a mano: «1.215» = 1215 (punto de miles), «1215,5» = 1215,5. */
function leerKgTexto(t: string): number | null {
  const s = t.trim().replace(/\s/g, '');
  if (!s) return null;
  const limpio = /^\d{1,3}(\.\d{3})+(,\d+)?$/.test(s) ? s.replace(/\./g, '').replace(',', '.') : s.replace(',', '.');
  const v = Number(limpio);
  return Number.isFinite(v) ? v : null;
}

/** Muestra de 5 sacos del turno (diseño «Balance T1 - formularios»): su promedio corrige los sacos en el balance. */
function MuestraSacos({ turnoId, presentacion, nominal, hecha }: { turnoId: string; presentacion: Presentacion; nominal: number; hecha: number | null }) {
  const router = useRouter();
  const [uid, setUid] = useState(nuevoUid);
  const [pesos, setPesos] = useState(['', '', '', '', '']);
  const [abierta, setAbierta] = useState(hecha == null);
  const [msg, setMsg] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();
  const valores = pesos.map((x) => leerKgTexto(x));
  const completos = valores.every((v) => v != null && v > 0);
  const m = completos ? resumenMuestra(valores as number[], nominal) : null;
  const promedio = completos ? valores.reduce<number>((s, v) => s + (v ?? 0), 0) / 5 : null;

  function guardar() {
    if (!completos) return setMsg({ ok: false, texto: 'Escriba el peso de los 5 sacos.' });
    iniciar(async () => {
      try {
        const r = await registrarMuestra(turnoId, { uid, presentacion, pesos: valores as number[] });
        if (!r.ok) return setMsg({ ok: false, texto: r.mensaje });
        setMsg({ ok: true, texto: `Muestra registrada: ${promedio!.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg promedio.` });
        setPesos(['', '', '', '', '']); setUid(nuevoUid()); setAbierta(false);
        router.refresh();
      } catch { setMsg({ ok: false, texto: 'No se pudo registrar. Vuelva a intentar; no se duplica.' }); }
    });
  }

  return (
    <div className="pl-muestra">
      <div className="pl-muestra-cabeza">
        <strong>Muestra de 5 sacos del turno</strong>
        {hecha == null ? <em className="pl-etiqueta-oro">Pendiente</em>
          : <em className="pl-etiqueta-ok">Registrada · {hecha.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg</em>}
      </div>
      {abierta ? (<>
        <div className="pl-muestra-pesos">
          {pesos.map((x, i) => (
            <input key={i} aria-label={`Saco ${i + 1} (kg)`} inputMode="decimal" autoComplete="off" placeholder={String(nominal)} value={x}
              onChange={(e) => { const c = [...pesos]; c[i] = e.target.value; setPesos(c); setMsg(null); }} />
          ))}
        </div>
        <p className="ayuda">Pese 5 sacos al azar en la balanza. El promedio corrige los sacos de {nominal} kg de este turno en el balance{promedio ? ` (promedio ${promedio.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg)` : ''}.</p>
        {m && <p className="ayuda" role="status">De {kg1(m.minimo)} a {kg1(m.maximo)}. Dispersión: {(m.desviacion ?? 0).toLocaleString('es-BO', { maximumFractionDigits: 2 })} kg. Diferencia con el nominal: {(m.diferencia ?? 0) > 0 ? '+' : ''}{kg1(m.diferencia ?? 0)}. La tolerancia la aprueba Calidad.</p>}
        <button type="button" className="boton secundario" onClick={guardar} disabled={pendiente}>{pendiente ? 'Registrando…' : 'Registrar muestra'}</button>
      </>) : (
        <button type="button" className="enlace-boton" onClick={() => setAbierta(true)}>Registrar otra muestra</button>
      )}
      {msg && <div role={msg.ok ? 'status' : 'alert'} className={msg.ok ? 'mensaje-ok' : 'mensaje-error'}>{msg.texto}</div>}
    </div>
  );
}
