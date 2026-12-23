'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import {
  alertasSalida, avisoHumedad, descuentoRecepcion, gradoMuestra, kg, NOMBRE_RUBRO, pct, pesoLiquido, problemasMuestra, RUBROS, sugerenciaMiles, textoGrado,
  textoRelacion, NOMBRE_DECISION, type CastigoRubro, type TablaDescuento, type TaraHabitual, type Valores,
  esMateriaPrima, type TipoRecepcion,
} from '@/lib/recepciones';
import { errorHoraBoleta, horaBoleta, taraImposible } from '@/lib/boletaRecepcion';
import DecisionCamion from './DecisionCamion';
import FotoBoleta from './FotoBoleta';

const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

export interface DatosSalida {
  tipo: TipoRecepcion; placa: string; brutoKg: number; humedad: number; impurezas: number | null;
  producto: string; codigoLote: string; silo: { codigo: string; capacidadKg: number | null; saldoKg: number } | null;
  /** Los 8 rubros medidos en la entrada, olor e insectos vivos (soya). */
  valores: Valores; olor: string | null; insectos: boolean | null;
  /** Hora de entrada de la boleta (null si la puso el sistema: no se compara con la salida). */
  entradaBoleta: string | null;
}
export interface Autoriza { id: string; nombre: string; perfil: string }
/** C2 · Decisión tomada en la entrada (antes de descargar): en la salida solo se muestra. */
export interface DecisionTomada { decision: 'aceptada' | 'condicion' | 'rechazada'; motivo: string | null; autorizo: string | null; en: string | null }

/**
 * Salida del camión, 2ª pesada (diseño «Recepción - v4 salida (2ª pesada)»): tara grande junto a la tara habitual
 * de la placa, aviso «¿Quiso decir…?» cuando falta el punto de miles, ticket de salida y hora automática. Si hay
 * alertas (tara, neto o silo) se confirman antes de cerrar. Al cerrar se crea el lote con el neto.
 */
export default function FormularioSalidaRecepcion({
  accion, datos, habitual, tolerancia, rangoNeto, hoy, tabla, humedadBase, impurezasBase, castigos, autorizan, tomada = null,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  datos: DatosSalida; habitual: TaraHabitual | null; tolerancia: number;
  /** Rango normal del neto de un camión de materia prima. */
  rangoNeto: { min: number; max: number };
  hoy: string;
  tabla: TablaDescuento; humedadBase: number; impurezasBase: number;
  /** Tabla de castigos del producto (vacía = rangos o fórmula). */
  castigos: CastigoRubro[];
  /** Quién puede autorizar «Aceptar con condición» o «Rechazar». */
  autorizan: Autoriza[];
  /** C2 · Decisión ya tomada en la entrada (null = camión antiguo que entró sin decisión: se decide aquí, como antes). */
  tomada?: DecisionTomada | null;
}) {
  const soya = esMateriaPrima(datos.tipo);
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [tara, setTara] = useState('');
  const [descartada, setDescartada] = useState<string | null>(null);
  const [confirmado, setConfirmado] = useState(false);
  const [fechaSalida, setFechaSalida] = useState(hoy);
  const [horaSalida, setHoraSalida] = useState('');
  const [foto, setFoto] = useState('');
  const [despues, setDespues] = useState(false);
  // Tabla local de Santa Cruz: grado, peso líquido y lo que impide aceptar sin condición.
  const g = soya ? gradoMuestra(castigos, datos.valores) : null;
  const problemas = soya ? problemasMuestra(g, datos.insectos, datos.olor) : [];
  const avisoH = soya && castigos.length ? avisoHumedad(castigos, datos.valores.humedad) : null;
  const [eleccion, setDecision] = useState<'' | 'aceptar' | 'condicion' | 'rechazar'>(problemas.length ? '' : 'aceptar');
  const [autoriza, setAutoriza] = useState('');
  const [motivo, setMotivo] = useState('');
  // Con decisión de la entrada, la salida solo pesa la tara (un rechazado en la entrada no llega aquí).
  const decision = tomada ? (tomada.decision === 'condicion' ? 'condicion' : 'aceptar') : eleccion;
  const rechaza = decision === 'rechazar';

  const t = leerKg(tara);
  const valida = t != null && Number.isFinite(t) && t > 0;
  const errorTara = !valida ? null : t >= datos.brutoKg ? `La tara debe ser menor que el bruto (${kg(datos.brutoKg)}).`
    : taraImposible(datos.brutoKg, t) ? `Un camión de ${kg(t)} no puede traer ${kg(datos.brutoKg - t)}. Revise la tara; un saldo que ya estaba en planta va como lote de apertura.` : null;
  const errorHora = horaSalida ? errorHoraBoleta(horaBoleta(fechaSalida, horaSalida), 'salida', datos.entradaBoleta) : null;
  const neto = valida && !errorTara ? Math.round((datos.brutoKg - Math.round(t * 10) / 10) * 10) / 10 : null;
  const sugerida = valida && descartada !== tara ? sugerenciaMiles(t, datos.brutoKg, soya) : null;
  const alertas = neto != null ? alertasSalida({ tipo: datos.tipo, placa: datos.placa, bruto: datos.brutoKg, tara: t!, habitual, tolerancia, silo: datos.silo, rangoNeto }) : [];
  const conTabla = tabla.humedad.length > 0 || tabla.impurezas.length > 0;
  const liq = g && neto != null ? pesoLiquido(neto, g.grado) : null;
  const conCastigo = g ? RUBROS.filter((r) => (g.castigos[r] ?? 0) > 0) : [];
  const calc = !g && neto != null && (soya || conTabla) ? descuentoRecepcion(neto, datos.humedad, datos.impurezas, soya, tabla, humedadBase, impurezasBase) : null;
  const descuento = calc ? Math.min(calc.kg, neto!) : null;
  const rango = habitual && habitual.viajes >= 2
    ? `${kg(Math.round(habitual.mediana * (1 - tolerancia / 100)))} a ${kg(Math.round(habitual.mediana * (1 + tolerancia / 100)))}` : null;
  const siloDespues = datos.silo && neto != null ? datos.silo.saldoKg + neto : null;

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const fd = new FormData(e.currentTarget);
    startTransition(() => enviar(fd));
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-form">
      <div className="rp-columna">
        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num oro">2</span><span><strong>Tara · camión vacío</strong><small>Pese el camión al salir, ya descargado</small></span></legend>
          <div className="rp-fila rp-salida-tara">
            <label className="rp-campo rp-crece"><span>Tara <Req /></span>
              <span className="rp-peso rp-peso-grande"><input name="tara_kg" required={!rechaza} inputMode="decimal" autoFocus placeholder={soya ? '14.180' : '650'} value={tara}
                onChange={(e) => { setTara(e.target.value); setConfirmado(false); }} aria-invalid={errorTara ? true : undefined} aria-describedby="rp-tara-ayuda" /><b>kg</b></span>
              <small id="rp-tara-ayuda" className={`rp-ayuda ${errorTara ? 'rojo' : ''}`} role={errorTara ? 'alert' : undefined}>{errorTara ?? 'Use el punto de miles: 14.180'}</small>
            </label>
            <div className="rp-campo rp-tara-habitual">
              <span>Tara habitual de {datos.placa}</span>
              <strong>{habitual ? kg(habitual.mediana) : '—'}</strong>
              <small className="rp-ayuda">{habitual
                ? habitual.viajes >= 2 ? `± ${tolerancia} % · de ${rango} · ${habitual.viajes} viajes` : 'Un solo viaje: todavía no se compara'
                : 'Primera vez en planta: sin tara habitual'}</small>
            </div>
          </div>
          {sugerida != null && (
            <div className="rp-sugerencia" role="status">
              <span>¿Quiso decir <strong>{kg(sugerida)}</strong>? Escribió {kg(t)}.</span>
              <span className="rp-sugerencia-botones">
                <button type="button" className="boton boton-chico" onClick={() => setTara(sugerida.toLocaleString('es-BO'))}>Usar {sugerida.toLocaleString('es-BO')}</button>
                <button type="button" className="boton secundario boton-chico" onClick={() => setDescartada(tara)}>Es correcto</button>
              </span>
            </div>
          )}
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Ticket de salida <Req /></span>
              <input name="ticket" required={!rechaza} maxLength={30} autoComplete="off" placeholder={rechaza ? 'Opcional si se rechaza' : 'Ej. 004513'} />
              <small className="rp-ayuda">Número impreso en el ticket de la 2ª pesada</small>
            </label>
            <label className="rp-campo rp-corto"><span>Fecha de salida {!rechaza && <Req />}</span>
              <input type="date" name="fecha_salida" required={!rechaza} max={hoy} value={fechaSalida} onChange={(e) => setFechaSalida(e.target.value)} /></label>
            <label className="rp-campo rp-corto"><span>Hora de salida {!rechaza && <Req />}</span>
              <input type="time" name="hora_salida" required={!rechaza} value={horaSalida} onChange={(e) => setHoraSalida(e.target.value)}
                aria-invalid={errorHora ? true : undefined} aria-describedby="rp-hora-salida" />
              <small id="rp-hora-salida" className={`rp-ayuda ${errorHora ? 'rojo' : ''}`} role={errorHora ? 'alert' : undefined}>{errorHora ?? 'La que imprime la boleta'}</small></label>
          </div>
          <div className="rp-fila">
            <FotoBoleta alCambiar={setFoto} obligatoria={!rechaza && !despues} />
            {!rechaza && !foto && (
              <label className="rp-confirmar"><input type="checkbox" name="foto_despues" checked={despues} onChange={(e) => setDespues(e.target.checked)} />
                <span>La subo después, desde la ficha (por ejemplo, con el celular).</span></label>
            )}
          </div>
        </fieldset>

        {soya && (
          <fieldset className="rp-tarjeta">
            <legend className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Decisión sobre el camión</strong>
              <small>{[...RUBROS.filter((r) => datos.valores[r] != null && (r === 'humedad' || r === 'impurezas' || (datos.valores[r] ?? 0) > 0))
                .map((r) => { const c = castigos.find((x) => x.rubro === r); return `${NOMBRE_RUBRO[r]} ${pct(datos.valores[r])}${c?.maximo != null ? ` (máx. ${pct(c.maximo)})` : ''}`; }),
                datos.insectos ? 'con insectos vivos' : 'sin insectos', `olor ${datos.olor === 'moho' ? 'a moho' : datos.olor === 'otro' ? 'anormal' : 'normal'}`].join(' · ')}</small></span></legend>
            {avisoH && <div className="rp-grado" role="status"><strong>Sin secadora</strong><small>{avisoH}</small></div>}
            {tomada ? (
              <div className={`rp-decision-tomada ${tomada.decision === 'condicion' ? 'oro' : 'verde'}`} role="status">
                <input type="hidden" name="decision_tomada" value="1" />
                <strong>{NOMBRE_DECISION[tomada.decision]} en la entrada, antes de descargar</strong>
                <small>{[tomada.autorizo ? `Autorizó ${tomada.autorizo}` : null, tomada.motivo].filter(Boolean).join(' · ') || 'La muestra estaba dentro de lo permitido.'}
                  {' '}Solo lectura. Si hay que cambiarla, lo hace administración, gerencia o producción con motivo («Cambiar la decisión», arriba).</small>
              </div>
            ) : (
              <>
                <p className="rp-ayuda">Este camión entró sin decisión (antes del cambio): decida aquí, como antes.</p>
                <DecisionCamion decision={eleccion} onDecision={setDecision} problemas={problemas} autorizan={autorizan}
                  autoriza={autoriza} onAutoriza={setAutoriza} motivo={motivo} onMotivo={setMotivo}
                  textoAceptar={g ? `Todos los rubros bajo su máximo. Grado ${textoGrado(g.grado)}. Crea el lote${datos.silo ? ` en ${datos.silo.codigo}` : ''}.` : `Crea el lote${datos.silo ? ` en ${datos.silo.codigo}` : ''}.`}
                  textoRechazar="Queda registrado con su motivo. No crea lote ni inventario. La tara es opcional." />
              </>
            )}
          </fieldset>
        )}

        {alertas.length > 0 && !rechaza && (
          <div className="rp-alertas-salida" role="status">
            <strong>Revise antes de cerrar</strong>
            <ul>{alertas.map((a) => <li key={a.tipo}>{a.texto}</li>)}</ul>
            <label className="rp-confirmar">
              <input type="checkbox" name="confirmar_alertas" required checked={confirmado} onChange={(e) => setConfirmado(e.target.checked)} />
              <span>Revisé el ticket y los datos son correctos. Cerrar igual.</span>
            </label>
          </div>
        )}
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className={`rp-resumen-cabeza ${soya ? '' : 'oro'}`}>
            <small>Lote que se creará</small>
            <strong>{datos.codigoLote}</strong>
            <span>{datos.producto}</span>
          </div>
          <div className="rp-resumen-neto"><small>Peso neto (entra al saldo)</small><strong>{neto == null ? '—' : kg(neto)}</strong></div>
          <dl className="rp-resumen-datos">
            <div><dt>Bruto (entrada)</dt><dd>{kg(datos.brutoKg)}</dd></div>
            <div><dt>Tara (salida)</dt><dd>{valida && !errorTara ? kg(Math.round(t * 10) / 10) : '—'}</dd></div>
            <div><dt>{soya ? 'Humedad · impurezas' : 'Humedad'}</dt><dd>{soya ? `${pct(datos.humedad)} · ${pct(datos.impurezas)}` : pct(datos.humedad)}</dd></div>
            <div><dt>Silo {datos.silo?.codigo ?? ''}</dt><dd className={alertas.some((a) => a.tipo === 'silo_lleno') ? 'rojo' : undefined}>
              {datos.silo?.capacidadKg && siloDespues != null
                ? `${Math.round((siloDespues / datos.silo.capacidadKg) * 100)} % lleno después`
                : datos.silo ? kg(datos.silo.saldoKg) : '—'}</dd></div>
          </dl>
          {g && (
            <div className="rp-resumen-descuento rp-castigos">
              {conCastigo.map((r) => {
                const c = castigos.find((x) => x.rubro === r)!;
                return <div key={r}><span>{NOMBRE_RUBRO[r]} {pct(datos.valores[r])} (tol. {pct(c.tramos[0]!.desde)} · {textoRelacion(c.tramos[0]!.relacion)})</span><strong>{textoGrado(g.castigos[r]!)}</strong></div>;
              })}
              <small>{castigos.length - conCastigo.length > 0 ? `${conCastigo.length ? 'Otros' : 'Los'} ${castigos.length - conCastigo.length} rubros dentro de tolerancia` : ''}</small>
              <div className="rp-castigo-total"><span>Grado 100 − {textoGrado(100 - g.grado)}</span><strong>{textoGrado(g.grado)}</strong></div>
              <div><span>Castigo en kilos</span><strong>{liq ? `− ${kg(liq.castigoKg)}` : '—'}</strong></div>
              <div className="rp-liquido"><span>Peso líquido</span><strong>{liq ? kg(liq.liquido) : '—'}</strong></div>
              <small>{liq ? `${kg(neto)} × ${textoGrado(g.grado)} / 100 · tabla de castigos de este tipo. ` : ''}Solo para liquidar al proveedor: al silo entra el neto físico.</small>
            </div>
          )}
          {!g && (soya || conTabla) && (
            <div className="rp-resumen-descuento">
              <div><span>Descuento comercial</span><strong>{descuento == null ? '—' : `− ${kg(descuento)}`}</strong></div>
              <small>{calc && (calc.pctHumedad != null || calc.pctImpurezas != null)
                ? `${[calc.pctHumedad != null ? `Humedad ${n1(calc.pctHumedad)} %` : '', calc.pctImpurezas != null ? `impurezas ${n1(calc.pctImpurezas)} %` : ''].filter(Boolean).join(' + ')}, según la tabla de este tipo.`
                : `Sobre la base de humedad ${n1(humedadBase)} % e impurezas ${n1(impurezasBase)} %.`}</small>
              <div><span>Peso a liquidar</span><strong>{neto == null || descuento == null ? '—' : kg(Math.round((neto - descuento) * 10) / 10)}</strong></div>
              <small>Solo para liquidar al proveedor. No baja el saldo del lote.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className={`boton ${rechaza ? 'peligro' : ''}`} disabled={pendiente || !!errorHora || (!rechaza && (!!errorTara || (!foto && !despues) || (alertas.length > 0 && !confirmado))) || decision === ''}>
              {pendiente ? 'Guardando…' : rechaza ? 'Registrar rechazo' : 'Cerrar recepción'}</button>
            {!rechaza && !foto && !despues && <small className="rp-ayuda">Falta la foto de la boleta.</small>}
            {decision === '' && <small className="rp-ayuda rojo">{problemas.join(', ')}: elija «Aceptar con condición» o «Rechazar».</small>}
            <Link href="/produccion/recepciones" className="boton-cancelar">Volver sin cerrar</Link>
          </div>
        </div>
      </aside>
    </form>
  );
}
