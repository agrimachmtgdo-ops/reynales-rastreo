'use client';
import { useRouter } from 'next/navigation';
import { useEffect, useRef, useState, useTransition, type FormEvent } from 'react';
import { Req } from './Obligatorio';
import { confirmarPrograma, guardarPrograma, type EnvioNuevo } from '@/app/(panel)/pedidos/acciones';
import { leerNumero } from '@/lib/numeros';
import { dividirEnCamiones, formatoToneladas, plural, sumarDias, TOLERANCIA, TONELADAS_POR_CAMION } from '@/lib/pedidos';

interface Fila { clave: number; toneladas: string; entrega: string; carga: string }

/**
 * Envíos PLANIFICADOS del pedido. Un envío es un lote que se entrega en una fecha y puede llevar varios
 * camiones. Se cambian libremente hasta confirmar el programa.
 * «Repartir en envíos» arma las filas para lo que falta programar; después se ajustan una por una.
 */
export default function EditorPrograma({
  pedido, toneladasPedido, toneladasConfirmadas, numeroInicial, planificados, sugerirDesde, pedidoConfirmado, version, cliente, entregaHasta, tolerancia = TOLERANCIA,
}: {
  /** Tolerancia del pedido (fracción: 0,03 = 3 %), la del contrato o la cotización. */
  tolerancia?: number;
  /** Para el resumen al confirmar: «Se comprometen N envíos ante …». */
  cliente?: string;
  /** Fecha límite del pedido: el resumen marca los envíos que la pasan. */
  entregaHasta?: string | null;
  /** Versión del pedido que vio el editor (actualizado_en): si otra persona guarda antes, no se pisa. */
  version?: string | null;
  /** El programa solo se confirma cuando el pedido ya está confirmado. */
  pedidoConfirmado: boolean;
  pedido: string;
  toneladasPedido: number;
  /** Toneladas de envíos ya confirmados (no cancelados). */
  toneladasConfirmadas: number;
  /** Número que llevará el primer envío planificado. */
  numeroInicial: number;
  planificados: EnvioNuevo[];
  /** Fecha sugerida para la primera entrega al dividir. */
  sugerirDesde: string;
}) {
  const router = useRouter();
  const contador = useRef(0);
  const nueva = (e?: Partial<EnvioNuevo>): Fila => ({
    clave: ++contador.current, toneladas: e?.toneladas ? String(e.toneladas) : '', entrega: e?.entrega ?? '', carga: e?.carga ?? '',
  });
  const [filas, setFilas] = useState<Fila[]>(() => planificados.map(nueva));
  const [cambiado, setCambiado] = useState(false);
  const [errores, setErrores] = useState<Record<string, string>>({});
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();
  const [porEnvio, setPorEnvio] = useState(String(TONELADAS_POR_CAMION * 5));
  const [desde, setDesde] = useState(sugerirDesde);
  const [cadaDias, setCadaDias] = useState('7');
  /** Causa cuando un envío queda después de la fecha límite del pedido (se pide, no se bloquea). */
  const [pideCausa, setPideCausa] = useState(false);
  const [causaPlazo, setCausaPlazo] = useState('');
  const [cambioAjeno, setCambioAjeno] = useState(false);
  /** Resumen antes de confirmar el programa (M6): qué se compromete ante el cliente. */
  const [revisando, setRevisando] = useState(false);
  // Aviso al salir con cambios sin guardar (B6).
  useEffect(() => {
    if (!cambiado) return;
    const avisar = (e: BeforeUnloadEvent) => { e.preventDefault(); e.returnValue = ''; };
    window.addEventListener('beforeunload', avisar);
    return () => window.removeEventListener('beforeunload', avisar);
  }, [cambiado]);

  const numero = (t: string) => leerNumero(t) ?? NaN;
  const planificadas = filas.reduce((s, f) => s + (numero(f.toneladas) > 0 ? numero(f.toneladas) : 0), 0);
  const programado = toneladasConfirmadas + planificadas;
  const falta = Math.round((toneladasPedido - programado) * 100) / 100;
  const excede = programado > toneladasPedido * (1 + tolerancia) + 1e-9;
  const pct = (t: number) => `${Math.min(100, (t / toneladasPedido) * 100)}%`;

  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const camionesDe = (t: number) => Math.max(1, Math.ceil(t / TONELADAS_POR_CAMION - 1e-9));
  /** Avisos que no impiden guardar: una carga muy anticipada (posible error de mes). Las fechas pasadas son error. */
  function avisosDe(f: Fila): string | null {
    if (f.carga && f.entrega) {
      const dias = Math.round((Date.parse(f.entrega) - Date.parse(f.carga)) / 86_400_000);
      if (dias > 15) return `La carga es ${dias} días antes de la entrega. ¿Es el mes correcto?`;
    }
    return null;
  }
  const conAviso = filas.filter((f) => avisosDe(f)).length;
  const [avisoVisto, setAvisoVisto] = useState(false);

  function actualizar(fs: Fila[]) { setFilas(fs); setCambiado(true); setMensaje(null); setAvisoVisto(false); }
  function dividir() {
    // Si ya hay envíos en el editor, los nuevos siguen después del último.
    const ultimaFila = filas.map((f) => f.entrega).filter(Boolean).sort().at(-1);
    const inicio = ultimaFila && ultimaFila >= desde ? sumarDias(ultimaFila, Math.max(1, Number(cadaDias) || 0)) : desde;
    const nuevas = dividirEnCamiones(Math.max(0, falta), numero(porEnvio), inicio, Number(cadaDias) || 0);
    if (!nuevas.length) { setMensaje({ ok: false, texto: falta <= 0 ? 'Ya está programado todo el pedido.' : 'Indique las toneladas por envío y la primera entrega.' }); return; }
    actualizar([...filas, ...nuevas.map((e) => nueva(e))]);
  }

  function alGuardar(ev: FormEvent<HTMLFormElement>) {
    ev.preventDefault();
    const e: Record<string, string> = {};
    filas.forEach((f, i) => {
      const n = numeroInicial + i;
      if (!(numero(f.toneladas) > 0)) e[`t-${f.clave}`] = `Envío ${n}: toneladas mayores que 0.`;
      if (!f.entrega) e[`e-${f.clave}`] = `Envío ${n}: elija la fecha de entrega.`;
      else if (f.entrega < hoy) e[`e-${f.clave}`] = `Envío ${n}: la fecha de entrega ya pasó.`;
      if (f.carga && f.carga < hoy) e[`c-${f.clave}`] = `Envío ${n}: la fecha de carga ya pasó.`;
      else if (f.carga && f.entrega && f.carga > f.entrega) e[`c-${f.clave}`] = `Envío ${n}: la carga no puede ser después de la entrega.`;
      if (numero(f.toneladas) > toneladasPedido * (1 + tolerancia)) e[`t-${f.clave}`] = `Envío ${n}: más toneladas que el pedido completo.`;
    });
    setErrores(e);
    if (Object.keys(e).length) {
      setMensaje({ ok: false, texto: `Corrija ${plural(Object.keys(e).length, 'dato', 'datos')} marcados en rojo.` });
      document.getElementById(Object.keys(e)[0]!)?.focus();
      return;
    }
    if (conAviso && !avisoVisto) {
      setAvisoVisto(true);
      setMensaje({ ok: false, texto: `Revise ${plural(conAviso, 'envío marcado', 'envíos marcados')} en amarillo. Si está bien así, pulse «Guardar programa» otra vez.` });
      return;
    }
    if (pideCausa && causaPlazo.trim().length < 3) {
      setMensaje({ ok: false, texto: 'Escriba la causa de la entrega después de la fecha límite, o cambie la fecha.' });
      document.getElementById('causa-plazo')?.focus();
      return;
    }
    if (excede) { setMensaje({ ok: false, texto: `El programa (${formatoToneladas(programado)}) supera el pedido (${formatoToneladas(toneladasPedido)}) en más de ${(tolerancia * 100).toLocaleString('es-BO')} %, la tolerancia del pedido.` }); return; }
    const lista = filas.map((f) => ({ toneladas: numero(f.toneladas), entrega: f.entrega, carga: f.carga || null }));
    iniciar(async () => {
      const r = await guardarPrograma(pedido, lista, version ?? null, pideCausa ? causaPlazo.trim() : null);
      setMensaje({ ok: r.ok, texto: r.mensaje });
      if (r.fueraPlazo) setPideCausa(true);
      if (r.cambioAjeno) setCambioAjeno(true);
      if (r.ok) { setCambiado(false); setPideCausa(false); setCausaPlazo(''); router.refresh(); }
    });
  }

  const campo = (clave: string, etiqueta: string) => ({
    id: clave, 'aria-label': etiqueta,
    'aria-invalid': errores[clave] ? true : undefined, 'aria-describedby': errores[clave] ? `error-${clave}` : undefined,
  });
  const aviso = (clave: string) => (errores[clave] ? <span className="error-campo" id={`error-${clave}`}>{errores[clave]}</span> : null);

  function confirmar() {
    iniciar(async () => {
      const r = await confirmarPrograma(pedido, null);
      setMensaje({ ok: r.ok, texto: r.mensaje });
      setRevisando(false);
      if (r.ok) { setFilas([]); router.refresh(); }
    });
  }
  const ddmm = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;

  return (
    <div className="editor-programa">
      <div className="avance-programa" role="group" aria-label="Avance del programa">
        <div className="barra-avance" aria-hidden="true">
          <span className="tramo confirmado" style={{ width: pct(toneladasConfirmadas) }} />
          <span className="tramo planificado" style={{ width: pct(Math.max(0, Math.min(planificadas, toneladasPedido - toneladasConfirmadas))) }} />
        </div>
        <ul className="leyenda-avance">
          <li><span className="muestra confirmado" aria-hidden="true" />Confirmado {formatoToneladas(toneladasConfirmadas)}</li>
          <li><span className="muestra planificado" aria-hidden="true" />Planificado {formatoToneladas(planificadas)}</li>
          <li><span className="muestra muestra-faltan" aria-hidden="true" />de {formatoToneladas(toneladasPedido)} pedidas</li>
          <li className="estado-programa">{falta > 0
            ? <strong>Falta programar {formatoToneladas(falta)}</strong>
            : excede ? <strong className="docs-faltan">Sobran {formatoToneladas(-falta)}</strong> : <strong className="todo-programado">✓ Todo programado</strong>}</li>
        </ul>
      </div>

      {falta > 0 && (
        <details className="agregar dividir" open={filas.length === 0}>
          <summary>Repartir en envíos lo que falta ({formatoToneladas(falta)})</summary>
          <div className="rejilla">
            <label>Toneladas por envío<input inputMode="decimal" value={porEnvio} onChange={(e) => setPorEnvio(e.target.value)} />
              {numero(porEnvio) > 0 && <span className="ayuda-campo">≈ {plural(camionesDe(numero(porEnvio)), 'camión', 'camiones')} de {TONELADAS_POR_CAMION} t por envío.</span>}</label>
            <label>Primera entrega<input type="date" value={desde} onChange={(e) => setDesde(e.target.value)} /></label>
            <label>Un envío cada (días)<input inputMode="numeric" value={cadaDias} onChange={(e) => setCadaDias(e.target.value)} />
              <span className="ayuda-campo">0 = todos el mismo día.</span></label>
          </div>
          <button type="button" className="boton secundario" onClick={dividir}>
            Crear {plural(dividirEnCamiones(Math.max(0, falta), numero(porEnvio), desde || '2000-01-01', 0).length, 'envío', 'envíos')}
          </button>
        </details>
      )}

      <form onSubmit={alGuardar} noValidate>
        {filas.length > 0 && (
          <ol className="filas-envio">
            {filas.map((f, i) => {
              const n = numeroInicial + i;
              const alerta = avisosDe(f);
              const t = numero(f.toneladas);
              return (
                <li key={f.clave} className={alerta ? 'fila-envio con-aviso' : 'fila-envio'}>
                  <span className="numero-envio" aria-hidden="true">{n}</span>
                  <label>Toneladas <Req />
                    <input aria-required="true" {...campo(`t-${f.clave}`, `Toneladas del envío ${n}`)} inputMode="decimal" value={f.toneladas}
                      onChange={(e) => actualizar(filas.map((x) => (x.clave === f.clave ? { ...x, toneladas: e.target.value } : x)))} />
                    {aviso(`t-${f.clave}`) ?? (t > 0 && <span className="ayuda-campo">≈ {plural(camionesDe(t), 'camión', 'camiones')}</span>)}
                  </label>
                  <label>Entrega <Req />
                    <input aria-required="true" {...campo(`e-${f.clave}`, `Fecha de entrega del envío ${n}`)} type="date" value={f.entrega}
                      onChange={(e) => actualizar(filas.map((x) => (x.clave === f.clave ? { ...x, entrega: e.target.value } : x)))} />
                    {aviso(`e-${f.clave}`)}
                  </label>
                  <label>Carga en fábrica
                    <input {...campo(`c-${f.clave}`, `Fecha de carga del envío ${n}`)} type="date" value={f.carga}
                      onChange={(e) => actualizar(filas.map((x) => (x.clave === f.clave ? { ...x, carga: e.target.value } : x)))} />
                    {aviso(`c-${f.clave}`)}
                  </label>
                  <button type="button" className="boton-texto" aria-label={`Quitar el envío ${n}`}
                    onClick={() => actualizar(filas.filter((x) => x.clave !== f.clave))}>Quitar</button>
                  {alerta && <p className="aviso-fila" role="status">⚠ Envío {n}: {alerta}</p>}
                </li>
              );
            })}
          </ol>
        )}
        <div className="pie-envios">
          <button type="button" className="boton-texto verde" onClick={() => actualizar([...filas, nueva({ toneladas: numero(porEnvio) || undefined })])}>
            + Agregar un envío
          </button>
        </div>
        {pideCausa && (
          <label className="causa-plazo">Causa de la entrega después de la fecha límite <Req />
            <textarea aria-required="true" id="causa-plazo" rows={2} maxLength={300} value={causaPlazo} onChange={(e) => { setCausaPlazo(e.target.value); setCambiado(true); }}
              placeholder="Por ejemplo: el cliente pidió recibir el último envío en abril (correo del 05/12)." />
            <span className="ayuda-campo">Queda guardada en el envío. Si la fecha es un error, corríjala en la fila.</span>
          </label>
        )}
        {mensaje && <div role="status" className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'}>{mensaje.texto}
          {cambioAjeno && <> <button type="button" className="boton-texto" onClick={() => window.location.reload()}>Recargar ahora</button></>}</div>}
        <div className="botones-programa">
          {cambiado && <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar programa'}</button>}
          {!cambiado && filas.length > 0 && pedidoConfirmado && (
            <button type="button" className="boton dorado" disabled={pendiente} onClick={() => setRevisando(true)} aria-expanded={revisando}>
              {`Confirmar programa (${plural(filas.length, 'envío', 'envíos')})`}
            </button>
          )}
        </div>
        {revisando && !cambiado && (
          <div className="confirmar-programa" role="dialog" aria-labelledby="titulo-confirmar">
            <h3 id="titulo-confirmar">¿Confirmar el programa?</h3>
            <p>Se {filas.length === 1 ? 'compromete 1 envío' : `comprometen ${filas.length} envíos`}{cliente ? ` ante ${cliente}` : ''}. Desde ahora, cambiar una fecha pide causa.</p>
            <ul>
              {filas.map((f, i) => {
                const fuera = !!entregaHasta && !!f.entrega && f.entrega > entregaHasta;
                return (
                  <li key={f.clave} className={fuera ? 'fuera-plazo' : undefined}>
                    Envío {numeroInicial + i} · {formatoToneladas(numero(f.toneladas))}{f.carga ? ` · carga ${ddmm(f.carga)}` : ' · sin fecha de carga'} · entrega {f.entrega ? ddmm(f.entrega) : '—'}
                    {fuera ? ` · después del plazo (${ddmm(entregaHasta!)})` : ''}
                  </li>
                );
              })}
            </ul>
            <p className="ayuda">Total {formatoToneladas(planificadas)} · {plural(camionesDe(planificadas), 'camión', 'camiones')} de {TONELADAS_POR_CAMION} t</p>
            <div className="botones">
              <button type="button" className="boton secundario" onClick={() => setRevisando(false)}>Volver</button>
              <button type="button" className="boton dorado" disabled={pendiente} onClick={confirmar}>
                {pendiente ? 'Confirmando…' : `Confirmar ${plural(filas.length, 'envío', 'envíos')}`}
              </button>
            </div>
          </div>
        )}
        {!cambiado && filas.length > 0 && (
          <p className="ayuda">
            {pedidoConfirmado
              ? 'Al confirmar el programa, cada fecha de entrega queda como compromiso con el cliente y solo se cambia con «Reprogramar» y su causa.'
              : 'El programa queda planificado. Se confirma después de confirmar el pedido.'}
          </p>
        )}
      </form>
    </div>
  );
}
