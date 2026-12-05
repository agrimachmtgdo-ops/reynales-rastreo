'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { envasar, olvidarFirma, registrarMuestra } from './acciones';
import Teclado, { leerNumero, mostrarNumero, nuevoUid } from './Teclado';
import { PRESENTACIONES, horaBolivia, type Presentacion } from '@/lib/turnos';
import { ALERGENO_TEXTO, exigeLimpieza, type LimpiezaTurno } from '@/lib/alergenos';

export interface ProductoEnvasado { id: string; nombre: string; codigo: string | null; clase_tamano: string | null }
export interface LoteTurno { id: string; codigo: string; producto_id: string; presentacion: Presentacion; estado: string; clase: string; silo_id: string | null; unidades: number | null; kg: number }
interface Jefe { id: string; nombre: string }

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Envasado del turno (diseño «Registro de turnos - v2»): producto, presentación, sacos y PIN del jefe. */
export default function Envasar({ turnoId, linea, productos, lotes, jefes, jefeInicial, muestras = [], firma = null, limpieza = null, alergenos = {} }: {
  turnoId: string; linea: string; productos: ProductoEnvasado[]; lotes: LoteTurno[]; jefes: Jefe[]; jefeInicial: string;
  /** T2a: firma vigente del jefe en este navegador (30 minutos): no se pide el PIN. */
  firma?: { jefeId: string; vence: string } | null;
  /** Muestras de 5 sacos ya registradas en el turno (T1b). */
  muestras?: { presentacion: string; promedio: number }[];
  /** T2b: alérgeno pendiente de la línea, lote retenido en curso y alérgeno de cada producto. */
  limpieza?: LimpiezaTurno | null;
  alergenos?: Record<string, string>;
}) {
  const router = useRouter();
  const [uid] = useState(nuevoUid);
  const [productoId, setProductoId] = useState(productos.length === 1 ? productos[0]!.id : '');
  const [pres, setPres] = useState<Presentacion>('saco_50');
  const [valor, setValor] = useState('');
  const [jefeId, setJefeId] = useState(jefeInicial);
  const [pin, setPin] = useState('');
  const [vigente, setVigente] = useState(firma);
  const firmado = !!vigente && vigente.jefeId === jefeId && Date.parse(vigente.vence) > Date.now();
  const [nota, setNota] = useState('');
  const [balanza, setBalanza] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();

  const p = PRESENTACIONES.find((x) => x.id === pres)!;
  const granel = pres === 'granel';
  const bigBag = pres === 'big_bag_1200';
  const n = leerNumero(valor);
  const kgBalanza = bigBag ? leerKgTexto(balanza) : null;
  const kg = n == null ? 0 : granel ? n : kgBalanza ?? n * p.kg!;
  const producto = productos.find((x) => x.id === productoId);
  // Lote del turno al que se suma (mismo producto y presentación, sin liberar).
  const lote = [...lotes].reverse().find((l) => l.clase === 'terminado' && l.producto_id === productoId && l.presentacion === pres
    && (l.estado === 'en_analisis' || l.estado === 'en_produccion'));
  const pendienteAlg = limpieza?.pendiente ?? null;
  const bloqueado = !!productoId && exigeLimpieza(pendienteAlg, alergenos[productoId]);
  const retenido = limpieza?.retenido ?? null;
  const cantidad = (x: number) => (granel ? `${n0(x)} kg` : `${n0(x)} ${p.unidad}`);

  const falta = !productoId ? 'Elija el producto.'
    : bloqueado ? 'Registre la limpieza de alérgeno antes de envasar este producto.'
    : !n || n <= 0 ? (granel ? 'Escriba los kg.' : `Escriba cuántos ${p.unidad}.`)
    : !granel && !Number.isInteger(n) ? `Escriba ${p.unidad} enteros.`
    : bigBag && balanza.trim() && (kgBalanza == null || kgBalanza <= 0) ? 'Escriba el peso de balanza en kg, o déjelo vacío.'
    : !jefeId ? 'Elija el jefe de turno que firma.'
    : !firmado && !/^[0-9]{4,6}$/.test(pin) ? 'Escriba el PIN del jefe de turno (4 a 6 números).'
    : null;

  function registrar() {
    if (falta) return setError(falta);
    iniciar(async () => {
      try {
        const r = await envasar(turnoId, {
          uid, producto_id: productoId, presentacion: pres, unidades: granel ? null : n, kg: granel ? n : null,
          jefe_id: jefeId, pin: firmado ? '' : pin, nota: nota.trim() || null, kg_balanza: bigBag ? kgBalanza : null,
        });
        if (!r.ok) {
          setPin('');
          if (r.faltaLimpieza) router.refresh();
          if (/firma del jefe venció/.test(r.mensaje)) setVigente(null);
          return setError(r.mensaje);
        }
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(`${cantidad(n!)} al lote ${r.codigo ?? ''}${r.retenido ? ' (retenido por cambio de alérgeno)' : ''}`.trim())}`);
      } catch {
        setError(typeof navigator !== 'undefined' && !navigator.onLine
          ? 'Sin conexión: envasar necesita señal. Vuelva a tocar «Registrar» cuando tenga señal; no se duplica.'
          : 'No se pudo registrar. Vuelva a intentar; no se duplica.');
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

        <h2 className="pl-paso">2. ¿En qué presentación?</h2>
        <div className="pl-chips pl-chips-anchos">
          {PRESENTACIONES.map((x) => (
            <button key={x.id} type="button" className={pres === x.id ? 'activo' : undefined} aria-pressed={pres === x.id}
              onClick={() => { setPres(x.id); setValor(''); setError(null); }}>{x.texto}</button>
          ))}
        </div>

        {bloqueado && pendienteAlg && (
          <div role="alert" className="pl-alergeno-bloqueo">
            <strong>Falta la limpieza de alérgeno</strong>
            <p>La línea viene de {pendienteAlg.desde} (con {ALERGENO_TEXTO[pendienteAlg.alergeno] ?? pendienteAlg.alergeno}) y {producto?.nombre} es {ALERGENO_TEXTO[alergenos[productoId] ?? 'ninguno']}. Registre la limpieza con la firma del jefe antes de envasar.</p>
            <Link href={`/planta/${turnoId}/limpieza`} className="boton peligro">Registrar limpieza</Link>
          </div>
        )}

        {producto && !bloqueado && retenido && !granel && (
          <div role="status" className="pl-retenido-info">
            <strong>Después de la limpieza{retenido.jefe ? ` (firmó ${retenido.jefe}, ${horaBolivia(retenido.limpieza_en)})` : ''}</strong>
            <p>Van {n0(retenido.unidades)} de los primeros {n0(retenido.sacos)} sacos al lote retenido{retenido.lote ? ` ${retenido.lote}` : ''}. Quedan {n0(Math.max(0, retenido.sacos - retenido.unidades))}; Calidad decide si se libera.</p>
          </div>
        )}

        {producto && !bloqueado && (<>
          <h2 className="pl-paso">3. Lote de este turno</h2>
          <div className="pl-lote-turno">
            {retenido && !granel ? (<>
              <span>
                <strong>{retenido.lote ? `${retenido.lote} · ` : 'Lote retenido nuevo · '}{producto.nombre} · {p.texto}</strong>
                <small>Primeros sacos después de la limpieza de alérgeno · queda «retenido» hasta que Calidad lo libere</small>
              </span>
              <em className="pl-etiqueta-rojo">Retenido</em>
            </>) : (<>
            <span>
              <strong>{lote ? `${lote.codigo} · ` : 'Lote nuevo · '}{producto.nombre} · {p.texto}</strong>
              <small>{lote
                ? `Ya tiene ${cantidad(granel ? Number(lote.kg) : Number(lote.unidades ?? 0))} de este turno · se suman · queda «en análisis» hasta que Calidad lo libere`
                : 'Se crea con el código de siempre · queda «en análisis» hasta que Calidad lo libere'}</small>
            </span>
            <em className="pl-etiqueta-oro">En análisis</em>
            </>)}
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
            <strong>{granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad} · ${n0(kg)} kg`}{bigBag ? (kgBalanza ? ' · pesado' : ' · nominal') : ''}</strong>
            <span>de {producto.nombre} {granel ? 'a granel' : `en ${p.texto.toLowerCase()}`} {retenido && !granel ? `al lote retenido${retenido.lote ? ` ${retenido.lote}` : ''} (después de la limpieza)` : lote ? `al lote ${lote.codigo} (total ${cantidad((granel ? Number(lote.kg) : Number(lote.unidades ?? 0)) + n)})` : `en un lote nuevo de ${linea}`}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        <Teclado etiqueta={granel ? 'Kilos' : `Cantidad de ${p.unidad}`} sufijo={granel ? 'kg' : p.unidad} valor={valor} decimales={granel}
          onCambio={(v) => { setError(null); setValor(v); }} />
        {firmado ? (
          <div className="pl-firma-vigente" role="status">
            <span>Firmado por {jefes.find((j) => j.id === jefeId)?.nombre} · vale hasta {horaBolivia(vigente!.vence)} en este navegador</span>
            <button type="button" className="enlace-archivo" onClick={() => { setVigente(null); setPin(''); void olvidarFirma(); }}>Cambiar jefe</button>
          </div>
        ) : (
          <div className="pl-firma-envasado">
            <label>Jefe de turno que firma
              <select value={jefeId} onChange={(e) => { setJefeId(e.target.value); setError(null); }}>
                {jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}
              </select>
            </label>
            <label>PIN
              <input type="password" inputMode="numeric" autoComplete="off" maxLength={6} value={pin} className="pl-pin"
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
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente || bloqueado}>
          {pendiente ? 'Registrando…' : `Registrar ${n ? (granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad}`) : ''}`}
        </button>
        <p className="ayuda">{granel ? 'A granel se anotan los kg.' : `Kilos = ${p.unidad} × ${n0(p.kg!)} kg.`} Envasar necesita conexión y el PIN del jefe; la firma vale 30 minutos en este navegador. Un error se anula con motivo y se resta del lote.</p>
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
        <button type="button" className="boton secundario" onClick={guardar} disabled={pendiente}>{pendiente ? 'Registrando…' : 'Registrar muestra'}</button>
      </>) : (
        <button type="button" className="enlace-boton" onClick={() => setAbierta(true)}>Registrar otra muestra</button>
      )}
      {msg && <div role={msg.ok ? 'status' : 'alert'} className={msg.ok ? 'mensaje-ok' : 'mensaje-error'}>{msg.texto}</div>}
    </div>
  );
}
