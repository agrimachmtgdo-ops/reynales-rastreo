'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import { descuentoComercial, kg, pct } from '@/lib/recepciones';

export interface ProductorOpcion { id: string; codigo: string; nombre: string; zona: string | null; entregasMes: number }
export interface ProductoOpcion { id: string; nombre: string; alergeno: string }
export interface SiloOpcion { id: string; codigo: string; nombre: string | null; capacidadKg: number | null; productoId: string | null; admiteAlergeno: boolean; saldoKg: number }
export interface EntregaPrevia { origen: string; lote: string; netoKg: number; humedad: number }

const num = (t: string) => {
  const n = Number(t.replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;

/**
 * Nueva recepción (diseño «Nueva recepción - v1»): soya de un productor o aditivo de un proveedor,
 * tres tarjetas y resumen a la derecha. La soya entra disponible; el aditivo, en cuarentena.
 */
export default function FormularioRecepcionPlanta({
  accion, tipo, productos, productores, proveedores, silos, entregas, codigoSugerido, ahora, humedadBase, impurezasBase,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  tipo: 'soya' | 'aditivo';
  productos: ProductoOpcion[]; productores: ProductorOpcion[]; proveedores: string[]; silos: SiloOpcion[]; entregas: EntregaPrevia[];
  codigoSugerido: string; ahora: string; humedadBase: number; impurezasBase: number;
}) {
  const soya = tipo === 'soya';
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [productor, setProductor] = useState('');
  const [proveedor, setProveedor] = useState('');
  const [producto, setProducto] = useState(productos.length === 1 ? productos[0]!.id : '');
  const [bruto, setBruto] = useState('');
  const [tara, setTara] = useState('');
  const [humedad, setHumedad] = useState('');
  const [impurezas, setImpurezas] = useState('');
  const [silo, setSilo] = useState('');
  const [codigo, setCodigo] = useState('');

  const b = leerKg(bruto);
  const t = leerKg(tara);
  const neto = b != null && t != null && Number.isFinite(b) && Number.isFinite(t) && b > t ? b - t : null;
  const h = num(humedad);
  const i = num(impurezas);
  const descuento = soya && neto != null && h != null && i != null ? descuentoComercial(neto, h, i, humedadBase, impurezasBase) : null;
  const pr = productos.find((x) => x.id === producto);
  const p = productores.find((x) => x.id === productor);
  // Silos libres o de este producto; con alérgeno, solo los que lo admiten.
  const silosValidos = silos.filter((x) => (!x.productoId || x.productoId === producto) && (!pr || pr.alergeno === 'ninguno' || x.admiteAlergeno));
  const siloElegido = silosValidos.find((x) => x.id === silo) ?? (silosValidos.length === 1 ? silosValidos[0] : undefined);
  const origen = soya ? p?.nombre : proveedor.trim();
  const previas = origen ? entregas.filter((e) => e.origen === (soya ? productor : origen)).slice(0, 3) : [];
  const llenado = (x: SiloOpcion) => (x.capacidadKg ? `${Math.round((x.saldoKg / x.capacidadKg) * 100)} % lleno` : x.saldoKg > 0 ? kg(x.saldoKg) : 'vacío');
  const vacioProductos = productos.length === 0;

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-form">
      <input type="hidden" name="tipo" value={tipo} />
      {productos.length === 1 && <input type="hidden" name="producto_id" value={productos[0]!.id} />}
      <div className="rp-columna">
        <nav className="rp-tipos" aria-label="Qué llega">
          <Link href="/produccion/recepciones/nueva" className={`rp-tipo ${soya ? 'activo' : ''}`} aria-current={soya ? 'page' : undefined}>
            <span className="rp-tipo-icono" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></svg>
            </span>
            <span><strong>Soya en grano</strong><small>De un productor. Entra como materia prima disponible.</small></span>
          </Link>
          <Link href="/produccion/recepciones/nueva?tipo=aditivo" className={`rp-tipo ${soya ? '' : 'activo oro'}`} aria-current={soya ? undefined : 'page'}>
            <span className="rp-tipo-icono oro" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M12 3l8 4v10l-8 4-8-4V7z" /><path d="M4 7l8 4 8-4M12 11v10" /></svg>
            </span>
            <span><strong>Aditivo</strong><small>Expeller de maní, sésamo, poroto. Entra en cuarentena.</small></span>
          </Link>
        </nav>

        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
        {vacioProductos && (
          <div className="mensaje-error">{soya
            ? 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'
            : 'No hay aditivos activos. Créelos en Catálogos → Productos con Tipo de material «Aditivo» y su alérgeno.'}</div>
        )}

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num verde">1</span><span><strong>Quién trae</strong><small>{soya ? 'Productor, guía y camión' : 'Proveedor, aditivo y camión'}</small></span></legend>
          <div className="rp-fila">
            {soya ? (
              <label className="rp-campo rp-crece"><span>Productor <Req /></span>
                <select name="productor_id" required value={productor} onChange={(e) => setProductor(e.target.value)}>
                  <option value="">— Elija el productor —</option>
                  {productores.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
                </select>
                {p ? <small className="rp-ayuda verde">{[p.zona, `${p.entregasMes} ${p.entregasMes === 1 ? 'entrega' : 'entregas'} este mes`].filter(Boolean).join(' · ')}</small>
                  : <small className="rp-ayuda">¿No está? Agréguelo en <Link href="/catalogos/planta?seccion=productores">Catálogos → Planta</Link>.</small>}
              </label>
            ) : (
              <label className="rp-campo rp-crece"><span>Proveedor <Req /></span>
                <input name="proveedor" required maxLength={120} list="rp-proveedores" placeholder="Ej. Aceitera El Sol" value={proveedor} onChange={(e) => setProveedor(e.target.value)} />
                <datalist id="rp-proveedores">{proveedores.map((x) => <option key={x} value={x} />)}</datalist>
              </label>
            )}
            <label className="rp-campo rp-fecha"><span>Fecha y hora <Req /></span>
              <input type="datetime-local" name="fecha" required defaultValue={ahora} />
              <small className="rp-ayuda">Hora de La Paz; hasta 7 días atrás.</small>
            </label>
          </div>
          {productos.length > 1 && (
            <div className="rp-fila">
              <label className="rp-campo rp-crece"><span>{soya ? 'Materia prima' : 'Aditivo'} <Req /></span>
                <select name="producto_id" required value={producto} onChange={(e) => { setProducto(e.target.value); setSilo(''); }}>
                  <option value="">— Elija —</option>
                  {productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}{x.alergeno !== 'ninguno' ? ` (contiene ${x.alergeno === 'mani' ? 'maní' : 'sésamo'})` : ''}</option>)}
                </select>
              </label>
            </div>
          )}
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>N.º de guía</span><input name="guia" maxLength={30} autoComplete="off" /></label>
            <label className="rp-campo rp-crece"><span>Placa <Req /></span>
              <input name="placa" required maxLength={15} autoComplete="off" placeholder="Ej. 2847-KTR" style={{ textTransform: 'uppercase' }} /></label>
            <label className="rp-campo rp-crece"><span>Chofer</span><input name="chofer" maxLength={80} placeholder="Opcional" /></label>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num oro">2</span><span><strong>Pesos de báscula</strong><small>El neto físico es el saldo del lote</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Peso bruto <Req /></span>
              <span className="rp-peso"><input name="bruto_kg" required inputMode="decimal" placeholder="38.420" value={bruto} onChange={(e) => setBruto(e.target.value)} /><b>kg</b></span>
              <small className="rp-ayuda">Camión lleno</small>
            </label>
            <label className="rp-campo rp-crece"><span>Tara <Req /></span>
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
          <legend className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Calidad y destino</strong><small>{soya ? 'Determinador de humedad y silo donde se descarga' : 'Humedad al recibir y almacén donde queda en cuarentena'}</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Humedad <Req /></span>
              <span className="rp-unidad"><input name="humedad_pct" required inputMode="decimal" placeholder={soya ? '13,0' : '9,5'} value={humedad} onChange={(e) => setHumedad(e.target.value)} /><b>%</b></span>
              {soya && <small className={`rp-ayuda ${h != null && h > humedadBase ? 'oro' : ''}`}>{h != null && h > humedadBase ? `Sobre la base de ${humedadBase} %` : `Base ${humedadBase} %`}</small>}
            </label>
            <label className="rp-campo rp-crece"><span>Impurezas {soya && <Req />}</span>
              <span className="rp-unidad"><input name="impurezas_pct" required={soya} inputMode="decimal" placeholder={soya ? '1,0' : 'Opcional'} value={impurezas} onChange={(e) => setImpurezas(e.target.value)} /><b>%</b></span>
              {soya && <small className={`rp-ayuda ${i != null && i > impurezasBase ? 'oro' : ''}`}>{i != null && i > impurezasBase ? `Sobre la base de ${impurezasBase} %` : `Base ${impurezasBase} %`}</small>}
            </label>
            {soya && (
              <label className="rp-campo rp-crece"><span>Grano dañado</span>
                <span className="rp-unidad"><input name="danado_pct" inputMode="decimal" placeholder="Opcional" /><b>%</b></span>
              </label>
            )}
          </div>
          <div className="rp-campo" role="radiogroup" aria-labelledby="rp-silo-titulo">
            <span id="rp-silo-titulo">{soya ? 'Silo de destino' : 'Almacén o silo'} <Req /></span>
            {silosValidos.length === 0 ? (
              <p className="mensaje-error">No hay silos que acepten {pr ? pr.nombre.toLowerCase() : 'este producto'}{pr && pr.alergeno !== 'ninguno' ? ' (marcados para alérgenos)' : ''}. Agréguelos en <Link href="/catalogos/planta?seccion=silos">Catálogos → Planta → Silos</Link>.</p>
            ) : (
              <div className="rp-silos">
                {silosValidos.map((x) => (
                  <label key={x.id} className={`rp-silo ${siloElegido?.id === x.id ? 'activo' : ''}`}>
                    <input type="radio" name="silo_id" value={x.id} checked={siloElegido?.id === x.id} onChange={() => setSilo(x.id)} required />
                    <strong>{x.codigo}</strong><small>{llenado(x)}</small>
                  </label>
                ))}
              </div>
            )}
            <small className="rp-ayuda">{pr && pr.alergeno !== 'ninguno' ? 'Contiene alérgeno: solo aparecen los almacenes marcados para alérgenos.' : 'Solo aparecen los silos libres o reservados para este producto.'}</small>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Observaciones</span>
              <textarea name="observaciones" rows={2} maxLength={500} placeholder={soya ? 'Ej. grano con vainas, llegó con lluvia' : 'Ej. sacos húmedos, olor extraño'} /></label>
            <label className="rp-campo rp-fecha"><span>N.º de lote</span>
              <input name="codigo" maxLength={40} autoComplete="off" placeholder={codigoSugerido} value={codigo} onChange={(e) => setCodigo(e.target.value.toUpperCase())} />
              <small className="rp-ayuda">Vacío: {codigoSugerido}</small>
            </label>
          </div>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className={`rp-resumen-cabeza ${soya ? '' : 'oro'}`}>
            <small>{soya ? 'Lote de materia prima' : 'Lote de aditivo'}</small>
            <strong>{codigo || codigoSugerido}</strong>
            <span>{pr?.nombre ?? (soya ? 'Soya en grano' : 'Aditivo')}{origen ? ` · ${origen}` : ''}</span>
          </div>
          <div className="rp-resumen-neto"><small>Entra al saldo (neto físico)</small><strong>{neto == null ? '—' : kg(neto)}</strong></div>
          <dl className="rp-resumen-datos">
            <div><dt>Silo</dt><dd>{siloElegido?.codigo ?? '—'}</dd></div>
            <div><dt>{soya ? 'Humedad · impurezas' : 'Humedad'}</dt><dd>{soya ? `${pct(h)} · ${pct(i)}` : pct(h)}</dd></div>
            <div><dt>Queda como</dt><dd><span className={`rp-pildora ${soya ? 'verde' : 'oro'}`}>{soya ? 'Disponible' : 'En cuarentena'}</span></dd></div>
          </dl>
          {soya ? (
            <div className="rp-resumen-descuento">
              <div><span>Descuento comercial</span><strong>{descuento == null ? '—' : kg(descuento)}</strong></div>
              <small>Solo para liquidar al productor. No baja el saldo del lote.</small>
            </div>
          ) : (
            <div className="rp-resumen-descuento">
              <div><span>Antes de usarlo</span></div>
              <small>Cargue su análisis (humedad y, si es maní, aflatoxinas) y libérelo, o recházelo con motivo.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className="boton" disabled={pendiente || vacioProductos || silosValidos.length === 0}>{pendiente ? 'Registrando…' : 'Registrar recepción'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
        {previas.length > 0 && (
          <div className="rp-previas">
            <small>Últimas entregas de este {soya ? 'productor' : 'proveedor'}</small>
            {previas.map((e) => (
              <div key={e.lote}><strong>{e.lote}</strong><span>{kg(e.netoKg)} · {pct(e.humedad)}</span></div>
            ))}
          </div>
        )}
      </aside>
    </form>
  );
}
