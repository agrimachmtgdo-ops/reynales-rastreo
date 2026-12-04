'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import { descuentoComercial, kg, pct } from '@/lib/recepciones';

export interface ProductorOpcion { id: string; codigo: string; nombre: string; zona: string | null; entregasMes: number }
export interface SiloOpcion { id: string; codigo: string; nombre: string | null; capacidadKg: number | null; saldoKg: number }
export interface EntregaPrevia { productorId: string; lote: string; netoKg: number; humedad: number }

const num = (t: string) => {
  const n = Number(t.replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};

/** Nueva recepción de soya (diseño «Nueva recepción - v1»): tres tarjetas y resumen a la derecha. */
export default function FormularioRecepcionPlanta({
  accion, productoId, productoNombre, productores, silos, entregas, codigoSugerido, ahora, humedadBase, impurezasBase,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  productoId: string; productoNombre: string;
  productores: ProductorOpcion[]; silos: SiloOpcion[]; entregas: EntregaPrevia[];
  codigoSugerido: string; ahora: string; humedadBase: number; impurezasBase: number;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [productor, setProductor] = useState('');
  const [bruto, setBruto] = useState('');
  const [tara, setTara] = useState('');
  const [humedad, setHumedad] = useState('');
  const [impurezas, setImpurezas] = useState('');
  const [silo, setSilo] = useState(silos.length === 1 ? silos[0]!.id : '');
  const [codigo, setCodigo] = useState('');

  const b = leerKg(bruto);
  const t = leerKg(tara);
  const neto = b != null && t != null && Number.isFinite(b) && Number.isFinite(t) && b > t ? b - t : null;
  const h = num(humedad);
  const i = num(impurezas);
  const descuento = neto != null && h != null && i != null ? descuentoComercial(neto, h, i, humedadBase, impurezasBase) : null;
  const p = productores.find((x) => x.id === productor);
  const s = silos.find((x) => x.id === silo);
  const previas = entregas.filter((e) => e.productorId === productor).slice(0, 3);
  const llenado = (x: SiloOpcion) => (x.capacidadKg ? `${Math.round((x.saldoKg / x.capacidadKg) * 100)} % lleno` : x.saldoKg > 0 ? kg(x.saldoKg) : 'vacío');

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-form">
      <input type="hidden" name="producto_id" value={productoId} />
      <div className="rp-columna">
        <div className="rp-tipos" role="radiogroup" aria-label="Qué llega">
          <div className="rp-tipo activo" role="radio" aria-checked="true">
            <span className="rp-tipo-icono" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></svg>
            </span>
            <span><strong>Soya en grano</strong><small>De un productor. Entra como materia prima disponible.</small></span>
          </div>
          <div className="rp-tipo inactivo" role="radio" aria-checked="false" aria-disabled="true">
            <span className="rp-tipo-icono oro" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M12 3l8 4v10l-8 4-8-4V7z" /><path d="M4 7l8 4 8-4M12 11v10" /></svg>
            </span>
            <span><strong>Aditivo</strong><small>Expeller de maní, sésamo, poroto. Llega en la próxima entrega.</small></span>
          </div>
        </div>

        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num verde">1</span><span><strong>Quién trae</strong><small>Productor, guía y camión</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Productor <span className="obligatorio" aria-hidden="true">*</span></span>
              <select name="productor_id" required value={productor} onChange={(e) => setProductor(e.target.value)}>
                <option value="">— Elija el productor —</option>
                {productores.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
              </select>
              {p ? <small className="rp-ayuda verde">{[p.zona, `${p.entregasMes} ${p.entregasMes === 1 ? 'entrega' : 'entregas'} este mes`].filter(Boolean).join(' · ')}</small>
                : <small className="rp-ayuda">¿No está? Agréguelo en <Link href="/catalogos/planta?seccion=productores">Catálogos → Planta</Link>.</small>}
            </label>
            <label className="rp-campo rp-fecha"><span>Fecha y hora <span className="obligatorio" aria-hidden="true">*</span></span>
              <input type="datetime-local" name="fecha" required defaultValue={ahora} />
              <small className="rp-ayuda">Hora de La Paz; hasta 7 días atrás.</small>
            </label>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>N.º de guía</span><input name="guia" maxLength={30} autoComplete="off" /></label>
            <label className="rp-campo rp-crece"><span>Placa <span className="obligatorio" aria-hidden="true">*</span></span>
              <input name="placa" required maxLength={15} autoComplete="off" placeholder="Ej. 2847-KTR" style={{ textTransform: 'uppercase' }} /></label>
            <label className="rp-campo rp-crece"><span>Chofer</span><input name="chofer" maxLength={80} placeholder="Opcional" /></label>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num oro">2</span><span><strong>Pesos de báscula</strong><small>El neto físico es el saldo del lote</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Peso bruto <span className="obligatorio" aria-hidden="true">*</span></span>
              <span className="rp-peso"><input name="bruto_kg" required inputMode="decimal" placeholder="38.420" value={bruto} onChange={(e) => setBruto(e.target.value)} /><b>kg</b></span>
              <small className="rp-ayuda">Camión lleno</small>
            </label>
            <label className="rp-campo rp-crece"><span>Tara <span className="obligatorio" aria-hidden="true">*</span></span>
              <span className="rp-peso"><input name="tara_kg" required inputMode="decimal" placeholder="14.180" value={tara} onChange={(e) => setTara(e.target.value)} /><b>kg</b></span>
              <small className="rp-ayuda">Camión vacío</small>
            </label>
            <div className="rp-campo rp-crece" aria-live="polite">
              <span className="verde">Neto físico</span>
              <span className="rp-peso rp-neto"><output>{neto == null ? '—' : neto.toLocaleString('es-BO')}</output><b>kg</b></span>
              <small className="rp-ayuda verde"><strong>{neto == null ? 'Se calcula solo' : `= ${(neto / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t · calculado`}</strong></small>
            </div>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Calidad y destino</strong><small>Determinador de humedad y silo donde se descarga</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Humedad <span className="obligatorio" aria-hidden="true">*</span></span>
              <span className="rp-unidad"><input name="humedad_pct" required inputMode="decimal" placeholder="13,0" value={humedad} onChange={(e) => setHumedad(e.target.value)} /><b>%</b></span>
              <small className={`rp-ayuda ${h != null && h > humedadBase ? 'oro' : ''}`}>{h != null && h > humedadBase ? `Sobre la base de ${humedadBase} %` : `Base ${humedadBase} %`}</small>
            </label>
            <label className="rp-campo rp-crece"><span>Impurezas <span className="obligatorio" aria-hidden="true">*</span></span>
              <span className="rp-unidad"><input name="impurezas_pct" required inputMode="decimal" placeholder="1,0" value={impurezas} onChange={(e) => setImpurezas(e.target.value)} /><b>%</b></span>
              <small className={`rp-ayuda ${i != null && i > impurezasBase ? 'oro' : ''}`}>{i != null && i > impurezasBase ? `Sobre la base de ${impurezasBase} %` : `Base ${impurezasBase} %`}</small>
            </label>
            <label className="rp-campo rp-crece"><span>Grano dañado</span>
              <span className="rp-unidad"><input name="danado_pct" inputMode="decimal" placeholder="Opcional" /><b>%</b></span>
            </label>
          </div>
          <div className="rp-campo" role="radiogroup" aria-labelledby="rp-silo-titulo">
            <span id="rp-silo-titulo">Silo de destino <span className="obligatorio" aria-hidden="true">*</span></span>
            {silos.length === 0 ? (
              <p className="mensaje-error">No hay silos para soya. Agréguelos en <Link href="/catalogos/planta?seccion=silos">Catálogos → Planta → Silos</Link>.</p>
            ) : (
              <div className="rp-silos">
                {silos.map((x) => (
                  <label key={x.id} className={`rp-silo ${silo === x.id ? 'activo' : ''}`}>
                    <input type="radio" name="silo_id" value={x.id} checked={silo === x.id} onChange={() => setSilo(x.id)} required />
                    <strong>{x.codigo}</strong><small>{llenado(x)}</small>
                  </label>
                ))}
              </div>
            )}
            <small className="rp-ayuda">Solo aparecen los silos que aceptan {productoNombre.toLowerCase()}.</small>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Observaciones</span>
              <textarea name="observaciones" rows={2} maxLength={500} placeholder="Ej. grano con vainas, llegó con lluvia" /></label>
            <label className="rp-campo rp-fecha"><span>N.º de lote</span>
              <input name="codigo" maxLength={40} autoComplete="off" placeholder={codigoSugerido} value={codigo} onChange={(e) => setCodigo(e.target.value.toUpperCase())} />
              <small className="rp-ayuda">Vacío: {codigoSugerido}</small>
            </label>
          </div>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className="rp-resumen-cabeza">
            <small>Lote de materia prima</small>
            <strong>{codigo || codigoSugerido}</strong>
            <span>{productoNombre}{p ? ` · ${p.nombre}` : ''}</span>
          </div>
          <div className="rp-resumen-neto"><small>Entra al saldo (neto físico)</small><strong>{neto == null ? '—' : kg(neto)}</strong></div>
          <dl className="rp-resumen-datos">
            <div><dt>Silo</dt><dd>{s?.codigo ?? '—'}</dd></div>
            <div><dt>Humedad · impurezas</dt><dd>{pct(h)} · {pct(i)}</dd></div>
            <div><dt>Queda como</dt><dd><span className="rp-pildora verde">Disponible</span></dd></div>
          </dl>
          <div className="rp-resumen-descuento">
            <div><span>Descuento comercial</span><strong>{descuento == null ? '—' : kg(descuento)}</strong></div>
            <small>Solo para liquidar al productor. No baja el saldo del lote.</small>
          </div>
          <div className="rp-resumen-botones">
            <button className="boton" disabled={pendiente || silos.length === 0}>{pendiente ? 'Registrando…' : 'Registrar recepción'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
        {previas.length > 0 && (
          <div className="rp-previas">
            <small>Últimas entregas de este productor</small>
            {previas.map((e) => (
              <div key={e.lote}><strong>{e.lote}</strong><span>{kg(e.netoKg)} · {pct(e.humedad)}</span></div>
            ))}
          </div>
        )}
      </aside>
    </form>
  );
}
