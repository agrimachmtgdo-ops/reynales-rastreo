'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import { alertasSalida, descuentoRecepcion, kg, pct, sugerenciaMiles, type TablaDescuento, type TaraHabitual } from '@/lib/recepciones';

const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

export interface DatosSalida {
  tipo: 'soya' | 'aditivo'; placa: string; brutoKg: number; humedad: number; impurezas: number | null;
  producto: string; codigoLote: string; silo: { codigo: string; capacidadKg: number | null; saldoKg: number } | null;
}

/**
 * Salida del camión, 2ª pesada (diseño «Recepción - v4 salida (2ª pesada)»): tara grande junto a la tara habitual
 * de la placa, aviso «¿Quiso decir…?» cuando falta el punto de miles, ticket de salida y hora automática. Si hay
 * alertas (tara, neto o silo) se confirman antes de cerrar. Al cerrar se crea el lote con el neto.
 */
export default function FormularioSalidaRecepcion({
  accion, datos, habitual, tolerancia, tabla, humedadBase, impurezasBase,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  datos: DatosSalida; habitual: TaraHabitual | null; tolerancia: number;
  tabla: TablaDescuento; humedadBase: number; impurezasBase: number;
}) {
  const soya = datos.tipo === 'soya';
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [tara, setTara] = useState('');
  const [descartada, setDescartada] = useState<string | null>(null);
  const [confirmado, setConfirmado] = useState(false);

  const t = leerKg(tara);
  const valida = t != null && Number.isFinite(t) && t > 0;
  const errorTara = valida && t >= datos.brutoKg ? `La tara debe ser menor que el bruto (${kg(datos.brutoKg)}).` : null;
  const neto = valida && !errorTara ? Math.round((datos.brutoKg - Math.round(t * 10) / 10) * 10) / 10 : null;
  const sugerida = valida && descartada !== tara ? sugerenciaMiles(t, datos.brutoKg, soya) : null;
  const alertas = neto != null ? alertasSalida({ tipo: datos.tipo, placa: datos.placa, bruto: datos.brutoKg, tara: t!, habitual, tolerancia, silo: datos.silo }) : [];
  const conTabla = tabla.humedad.length > 0 || tabla.impurezas.length > 0;
  const calc = neto != null && (soya || conTabla) ? descuentoRecepcion(neto, datos.humedad, datos.impurezas, soya, tabla, humedadBase, impurezasBase) : null;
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
              <span className="rp-peso rp-peso-grande"><input name="tara_kg" required inputMode="decimal" autoFocus placeholder={soya ? '14.180' : '650'} value={tara}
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
              <input name="ticket" required maxLength={30} autoComplete="off" placeholder="Ej. 004513" />
              <small className="rp-ayuda">Número impreso en el ticket de la 2ª pesada</small>
            </label>
            <div className="rp-campo rp-crece">
              <span>Hora de salida</span>
              <span className="rp-peso rp-neto"><output>Automática</output></span>
              <small className="rp-ayuda">Se guarda la hora de La Paz al cerrar</small>
            </div>
          </div>
        </fieldset>

        {alertas.length > 0 && (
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
          {(soya || conTabla) && (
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
            <button className="boton" disabled={pendiente || !!errorTara || (alertas.length > 0 && !confirmado)}>{pendiente ? 'Cerrando…' : 'Cerrar recepción'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Volver sin cerrar</Link>
          </div>
        </div>
      </aside>
    </form>
  );
}
