'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import {
  avisoHumedad, ayudaRubro, descuentoRecepcion, gradoMuestra, kg, limitesRecepcion, NOMBRE_RUBRO, pct, pesoLiquido, problemasMuestra, RUBROS, textoGrado, textoRango,
  type CastigoRubro, type Rubro, type TablaDescuento, type TaraHabitual, type Valores,
} from '@/lib/recepciones';

export interface ProveedorOpcion { id: string; codigo: string; nombre: string; zona: string | null; entregasMes: number }
export interface ProductoOpcion { id: string; nombre: string; tabla: TablaDescuento; castigos: CastigoRubro[] }
export interface SiloOpcion { id: string; codigo: string; nombre: string | null; tipo: string; capacidadKg: number | null; productoId: string | null; saldoKg: number; productosDentro: string[] }
export interface EntregaPrevia { origen: string; productoId: string; lote: string; netoKg: number; humedad: number }

const num = (t: string) => {
  const n = Number(t.replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

/**
 * Entrada de camión, 1ª pesada (diseño «Recepción - v4 entrada (1ª pesada)»): soya o aditivo de un proveedor del
 * catálogo, guía y ticket obligatorios, peso bruto con hora automática, análisis y silo. El camión queda «En planta»;
 * el lote se crea al pesar la tara en la salida. El neto y el descuento se estiman con la tara habitual de la placa.
 */
export default function FormularioRecepcionPlanta({
  accion, tipo, productos, proveedores, silos, entregas, codigos, uid, placasHoy, guiasHoy, placasEnPlanta, taras, humedadBase, impurezasBase,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  tipo: 'soya' | 'aditivo';
  productos: ProductoOpcion[]; proveedores: ProveedorOpcion[]; silos: SiloOpcion[]; entregas: EntregaPrevia[];
  codigos: Record<string, string>; uid: string; placasHoy: string[]; guiasHoy: string[];
  /** Placas que ya están en planta esperando la tara (no pueden entrar otra vez). */
  placasEnPlanta: string[];
  /** Tara habitual por placa (mediana de sus últimas 10 taras). */
  taras: Record<string, TaraHabitual>;
  humedadBase: number; impurezasBase: number;
}) {
  const soya = tipo === 'soya';
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [proveedor, setProveedor] = useState('');
  const [producto, setProducto] = useState(productos.length === 1 ? productos[0]!.id : '');
  const [bruto, setBruto] = useState('');
  const [med, setMed] = useState<Record<Rubro, string>>({ humedad: '', impurezas: '', danado: '', inmaduro: '', partido: '', calor: '', otros_colores: '', enfermedades: '' });
  const [olor, setOlor] = useState<'normal' | 'moho' | 'otro'>('normal');
  const [insectos, setInsectos] = useState(false);
  const humedad = med.humedad;
  const impurezas = med.impurezas;
  const setHumedad = (v: string) => setMed((m) => ({ ...m, humedad: v }));
  const setImpurezas = (v: string) => setMed((m) => ({ ...m, impurezas: v }));
  const [silo, setSilo] = useState('');
  const [placa, setPlaca] = useState('');
  const [guia, setGuia] = useState('');

  const b = leerKg(bruto);
  const placaMay = placa.trim().toUpperCase();
  const habitual = placaMay ? taras[placaMay] : undefined;
  const enPlanta = placaMay !== '' && placasEnPlanta.includes(placaMay);
  // Neto y descuento estimados con la tara habitual de la placa (el real sale al pesar la tara).
  const t = habitual?.mediana ?? null;
  const neto = b != null && t != null && Number.isFinite(b) && b > t ? Math.round(b * 10) / 10 - t : null;
  const lim = limitesRecepcion(tipo);
  // Error al momento (antes de enviar): bruto fuera de rango.
  const errorBruto = b != null && Number.isFinite(b) && bruto.trim() !== '' && (b < lim.brutoMin || b > lim.brutoMax)
    ? `El bruto va de ${lim.brutoMin.toLocaleString('es-BO')} a ${lim.brutoMax.toLocaleString('es-BO')} kg. ¿Escribió el punto de miles? (ej. 38.420)` : null;
  const placaRepetida = !enPlanta && placaMay !== '' && placasHoy.includes(placaMay);
  const guiaRepetida = guia.trim() !== '' && guiasHoy.includes(guia.trim().toUpperCase());
  const h = num(humedad);
  const i = num(impurezas);
  const pr = productos.find((x) => x.id === producto);
  const tabla = pr?.tabla;
  const conTabla = !!tabla && (tabla.humedad.length > 0 || tabla.impurezas.length > 0);
  // Tabla local de Santa Cruz: grado = 100 − suma de castigos; peso líquido = neto × grado / 100.
  const castigos = soya ? pr?.castigos ?? [] : [];
  const valores: Valores = Object.fromEntries(RUBROS.map((r) => [r, num(med[r])]));
  const g = castigos.length && h != null && i != null ? gradoMuestra(castigos, valores) : null;
  const problemas = soya ? problemasMuestra(g, insectos, olor) : [];
  const avisoH = soya && castigos.length ? avisoHumedad(castigos, h) : null;
  const liq = g && neto != null ? pesoLiquido(neto, g.grado) : null;
  const calc = !castigos.length && neto != null && h != null && (soya ? i != null : true) && tabla && (soya || conTabla)
    ? descuentoRecepcion(neto, h, i, soya, tabla, humedadBase, impurezasBase) : null;
  const descuento = calc?.kg ?? null;
  const sobreTopeH = !castigos.length && tabla?.humedadTope != null && h != null && h > tabla.humedadTope;
  const sobreTopeI = !castigos.length && tabla?.impurezasTope != null && i != null && i > tabla.impurezasTope;
  const codigoSugerido = (producto && codigos[producto]) || (productos.length ? codigos[productos[0]!.id] ?? '…' : '…');
  // Ayuda bajo humedad o impurezas: rango de la tabla del tipo, o la base de siempre (soya sin tabla).
  const ayuda = (f: 'humedad' | 'impurezas', v: number | null, base: number) => {
    if (castigos.length) return ayudaRubro(castigos.find((c) => c.rubro === f), v);
    const rangos = tabla?.[f] ?? [];
    const tope = f === 'humedad' ? tabla?.humedadTope : tabla?.impurezasTope;
    if (tope != null && v != null && v > tope) return { texto: `Sobre el tope de ${n1(tope)} %: rechazar o negociar`, clase: 'rojo' };
    if (rangos.length) {
      const t = textoRango(rangos, v);
      return { texto: t, clase: t.startsWith('Sin') ? '' : 'oro' };
    }
    if (!soya) return null;
    return v != null && v > base ? { texto: `Sobre la base de ${base} %`, clase: 'oro' } : { texto: `Base ${base} %`, clase: '' };
  };
  const ayudaH = ayuda('humedad', h, humedadBase);
  const ayudaI = ayuda('impurezas', i, impurezasBase);
  const p = proveedores.find((x) => x.id === proveedor);
  // Silos libres o de este producto; con alérgeno, solo los que lo admiten.
  // Un silo con saldo de otro tipo no se ofrece; el aditivo en cuarentena va a un silo vacío o a un almacén de sacos.
  const silosValidos = pr ? silos.filter((x) => (!x.productoId || x.productoId === producto)
    && x.productosDentro.every((d) => d === producto) && (soya || x.tipo === 'almacen' || x.saldoKg <= 0)) : [];
  const siloElegido = silosValidos.find((x) => x.id === silo) ?? (silosValidos.length === 1 ? silosValidos[0] : undefined);
  const origen = p?.nombre;
  const previas = p ? entregas.filter((e) => e.origen === p.id && (!producto || e.productoId === producto)).slice(0, 3) : [];
  const libre = (x: SiloOpcion) => (x.capacidadKg == null ? null : Math.max(0, x.capacidadKg - x.saldoKg));
  const noEntra = (x: SiloOpcion) => { const l = libre(x); return l != null && neto != null && neto > l; };
  const llenado = (x: SiloOpcion) => {
    const l = libre(x);
    if (l == null) return x.saldoKg > 0 ? kg(x.saldoKg) : 'vacío';
    return noEntra(x) ? `Caben ${kg(l)} · no entra` : `Caben ${kg(l)}`;
  };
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
      <input type="hidden" name="uid" value={uid} />
      <div className="rp-columna">
        <nav className="rp-tipos" aria-label="Qué llega">
          <Link href="/produccion/recepciones/nueva" className={`rp-tipo ${soya ? 'activo' : ''}`} aria-current={soya ? 'page' : undefined}>
            <span className="rp-tipo-icono" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></svg>
            </span>
            <span><strong>Soya en grano</strong><small>De un proveedor de soya. Entra como materia prima disponible.</small></span>
          </Link>
          <Link href="/produccion/recepciones/nueva?tipo=aditivo" className={`rp-tipo ${soya ? '' : 'activo oro'}`} aria-current={soya ? undefined : 'page'}>
            <span className="rp-tipo-icono oro" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2"><path d="M12 3l8 4v10l-8 4-8-4V7z" /><path d="M4 7l8 4 8-4M12 11v10" /></svg>
            </span>
            <span><strong>Aditivo</strong><small>Expeller de maní, poroto, sésamo y otros. Entra en cuarentena.</small></span>
          </Link>
        </nav>

        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
        {vacioProductos && (
          <div className="mensaje-error">{soya
            ? 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'
            : 'No hay aditivos activos. Créelos en Catálogos → Productos con Tipo de material «Aditivo» y su alérgeno.'}</div>
        )}

        {!vacioProductos && (
          <fieldset className="rp-tarjeta rp-tipo-producto">
            <legend className="rp-tipo-producto-titulo"><strong>{soya ? 'Tipo de soya' : 'Tipo de aditivo'} <Req /></strong>
              <small>Se configura en <Link href="/catalogos/planta/materias">Catálogos → Planta → Materias primas</Link></small></legend>
            <div className="rp-opciones-producto" role="radiogroup" aria-label={soya ? 'Tipo de soya' : 'Tipo de aditivo'}>
              {productos.map((x) => {
                const tiene = x.tabla.humedad.length > 0 || x.tabla.impurezas.length > 0;
                return (
                  <label key={x.id} className={`rp-opcion-producto ${producto === x.id ? 'activo' : ''}`}>
                    <input type="radio" name="producto_id" value={x.id} required checked={producto === x.id}
                      onChange={() => { setProducto(x.id); setSilo(''); }} />
                    <span><strong>{x.nombre}</strong>
                      <small>{[`Lotes ${(codigos[x.id] ?? '').split('-')[0] || '—'}`,
                        x.castigos.length ? 'tabla de castigos' : tiene ? 'su propia tabla de descuentos' : soya ? 'descuento sobre la base general' : 'sin descuento'].filter(Boolean).join(' · ')}</small></span>
                  </label>
                );
              })}
            </div>
          </fieldset>
        )}

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num verde">1</span><span><strong>Quién trae</strong><small>{soya ? 'Proveedor del catálogo, guía y camión' : 'Proveedor del catálogo, aditivo y camión'}</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Proveedor <Req /></span>
              <select name="proveedor_id" required value={proveedor} onChange={(e) => setProveedor(e.target.value)}>
                <option value="">{proveedores.length ? '— Elija el proveedor —' : '— No hay proveedores de este tipo —'}</option>
                {proveedores.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
              </select>
              {p ? <small className="rp-ayuda verde">{[p.zona, `${p.entregasMes} ${p.entregasMes === 1 ? 'entrega' : 'entregas'} este mes`].filter(Boolean).join(' · ')}</small>
                : <small className="rp-ayuda">¿No está? Agréguelo en <Link href="/catalogos/planta?seccion=proveedores">Catálogos → Planta → Proveedores</Link> con el tipo {soya ? '«Productor de soya»' : '«Aditivos»'}.</small>}
            </label>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>N.º de guía <Req /></span><input name="guia" required maxLength={30} autoComplete="off" value={guia} onChange={(e) => setGuia(e.target.value)} aria-describedby={guiaRepetida ? 'rp-guia-aviso' : undefined} />
              {guiaRepetida && <small id="rp-guia-aviso" className="rp-ayuda oro" role="status">Esta guía ya se registró hoy. Revise que no sea el mismo camión.</small>}</label>
            <label className="rp-campo rp-crece"><span>Placa <Req /></span>
              <input name="placa" required maxLength={15} autoComplete="off" placeholder="Ej. 2847-KTR" style={{ textTransform: 'uppercase' }}
                value={placa} onChange={(e) => setPlaca(e.target.value)} aria-invalid={enPlanta ? true : undefined} aria-describedby="rp-placa-aviso" />
              <small id="rp-placa-aviso" className={`rp-ayuda ${enPlanta ? 'rojo' : placaRepetida ? 'oro' : habitual ? 'verde' : ''}`} role={enPlanta ? 'alert' : undefined}>
                {enPlanta ? 'Este camión ya está en planta esperando la tara. Registre su salida antes de otra entrada.'
                  : placaRepetida ? 'Esta placa ya entregó hoy. Si es un segundo viaje, continúe.'
                  : habitual ? `Tara habitual ${kg(habitual.mediana)} (${habitual.viajes} ${habitual.viajes === 1 ? 'viaje' : 'viajes'})`
                  : placaMay ? 'Primera vez en planta: sin tara habitual' : 'La tara se pesa a la salida'}</small></label>
            <label className="rp-campo rp-crece"><span>Chofer</span><input name="chofer" maxLength={80} placeholder="Opcional" /></label>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num oro">2</span><span><strong>Peso de entrada</strong><small>Camión lleno en la báscula. La tara se pesa cuando sale vacío.</small></span></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Peso bruto <Req /></span>
              <span className="rp-peso"><input name="bruto_kg" required inputMode="decimal" placeholder={soya ? '38.420' : '1.250'} value={bruto} onChange={(e) => setBruto(e.target.value)}
                aria-invalid={errorBruto ? true : undefined} aria-describedby="rp-bruto-ayuda" /><b>kg</b></span>
              <small id="rp-bruto-ayuda" className={`rp-ayuda ${errorBruto ? 'rojo' : ''}`} role={errorBruto ? 'alert' : undefined}>{errorBruto ?? 'Camión lleno'}</small>
            </label>
            <label className="rp-campo rp-crece"><span>Ticket de balanza <Req /></span>
              <input name="ticket" required maxLength={30} autoComplete="off" placeholder="Ej. 004512" />
              <small className="rp-ayuda">Número impreso en el ticket de la 1ª pesada</small>
            </label>
            <div className="rp-campo rp-crece">
              <span>Hora de entrada</span>
              <span className="rp-peso rp-neto"><output>Automática</output></span>
              <small className="rp-ayuda">Se guarda la hora de La Paz al registrar</small>
            </div>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta">
          <legend className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Calidad y destino</strong><small>{soya ? 'Determinador de humedad y silo donde se descarga' : 'Humedad al recibir y almacén donde queda en cuarentena'}</small></span></legend>
          {soya ? (
            <div className="rp-muestra">
              <div className="rp-rubros">
                {RUBROS.map((r) => {
                  const c = castigos.find((x) => x.rubro === r);
                  const obligatorio = r === 'humedad' || r === 'impurezas' || !!c?.obligatorio;
                  const v = num(med[r]);
                  const ay = r === 'humedad' ? ayudaH : r === 'impurezas' ? ayudaI : ayudaRubro(c, v);
                  return (
                    <label key={r} className="rp-campo"><span>{NOMBRE_RUBRO[r]} {obligatorio && <Req />}</span>
                      <span className="rp-unidad"><input name={`${r}_pct`} required={obligatorio} inputMode="decimal"
                        placeholder={r === 'humedad' ? '13,0' : r === 'impurezas' ? '1,0' : '0'} value={med[r]}
                        onChange={(e) => setMed((m) => ({ ...m, [r]: e.target.value }))} /><b>%</b></span>
                      {ay && <small className={`rp-ayuda ${ay.clase}`}>{ay.texto}</small>}
                    </label>
                  );
                })}
              </div>
              <div className="rp-muestra-pie">
                <div className="rp-campo" role="radiogroup" aria-label="Olor">
                  <span>Olor</span>
                  <span className="rp-segmentos">
                    {(['normal', 'moho', 'otro'] as const).map((o) => (
                      <label key={o} className={olor === o ? 'activo' : ''}><input type="radio" name="olor" value={o} checked={olor === o} onChange={() => setOlor(o)} />
                        {o === 'normal' ? 'Normal' : o === 'moho' ? 'Moho' : 'Otro'}</label>
                    ))}
                  </span>
                </div>
                <div className="rp-campo" role="radiogroup" aria-label="Insectos vivos">
                  <span>Insectos vivos</span>
                  <span className="rp-segmentos">
                    <label className={!insectos ? 'activo' : ''}><input type="radio" name="insectos_vivos" value="false" checked={!insectos} onChange={() => setInsectos(false)} />No</label>
                    <label className={insectos ? 'activo rojo' : ''}><input type="radio" name="insectos_vivos" value="true" checked={insectos} onChange={() => setInsectos(true)} />Sí</label>
                  </span>
                </div>
                {g ? (
                  <div className={`rp-grado ${problemas.length ? 'rojo' : ''}`} role="status">
                    <strong>Grado estimado {textoGrado(g.grado)} · castigo {textoGrado(100 - g.grado)} %</strong>
                    <small>{problemas.length
                      ? `${problemas.join(', ')}: la salida pide «Aceptar con condición» o «Rechazar».`
                      : 'Ningún rubro pasa su máximo. Si uno lo pasa, la salida pide «Aceptar con condición» o «Rechazar».'}</small>
                  </div>
                ) : problemas.length > 0 && (
                  <div className="rp-grado rojo" role="status"><strong>{problemas.join(', ')}</strong>
                    <small>La salida pide «Aceptar con condición» o «Rechazar».</small></div>
                )}
                {avisoH && <div className="rp-grado" role="status"><strong>Sin secadora</strong><small>{avisoH}</small></div>}
              </div>
            </div>
          ) : (
            <div className="rp-fila">
              <label className="rp-campo rp-crece"><span>Humedad <Req /></span>
                <span className="rp-unidad"><input name="humedad_pct" required inputMode="decimal" placeholder={soya ? '13,0' : '9,5'} value={humedad} onChange={(e) => setHumedad(e.target.value)} /><b>%</b></span>
                {ayudaH && <small className={`rp-ayuda ${ayudaH.clase}`}>{ayudaH.texto}</small>}
              </label>
              <label className="rp-campo rp-crece"><span>Impurezas {soya && <Req />}</span>
                <span className="rp-unidad"><input name="impurezas_pct" required={soya} inputMode="decimal" placeholder={soya ? '1,0' : 'Opcional'} value={impurezas} onChange={(e) => setImpurezas(e.target.value)} /><b>%</b></span>
                {ayudaI && <small className={`rp-ayuda ${ayudaI.clase}`}>{ayudaI.texto}</small>}
              </label>
            </div>
          )}
          <div className="rp-campo" role="radiogroup" aria-labelledby="rp-silo-titulo">
            <span id="rp-silo-titulo">{soya ? 'Silo de destino' : 'Almacén o silo'} <Req /></span>
            {!pr ? (
              <p className="rp-ayuda">Elija primero el {soya ? 'tipo de soya' : 'tipo de aditivo'}: cada silo guarda un solo tipo.</p>
            ) : silosValidos.length === 0 ? (
              <p className="mensaje-error">No hay silos libres para {pr ? pr.nombre.toLowerCase() : 'este producto'}{soya ? '' : ' (en cuarentena va a un silo vacío o a un almacén de sacos)'}. Revíselos en <Link href="/catalogos/planta?seccion=silos">Catálogos → Planta → Silos</Link>.</p>
            ) : (
              <div className="rp-silos">
                {silosValidos.map((x) => (
                  <label key={x.id} className={`rp-silo ${siloElegido?.id === x.id ? 'activo' : ''} ${noEntra(x) ? 'no-entra' : ''}`}>
                    <input type="radio" name="silo_id" value={x.id} checked={siloElegido?.id === x.id} onChange={() => setSilo(x.id)} required />
                    <strong>{x.codigo}</strong><small>{llenado(x)}</small>
                  </label>
                ))}
              </div>
            )}
            <small className="rp-ayuda">{soya ? `Solo aparecen los silos libres o de ${pr ? pr.nombre : 'este producto'} (cada silo guarda un solo tipo).` : 'En cuarentena: solo silos vacíos o almacenes de sacos, para no mezclarlo antes de liberarlo.'}</small>
          </div>
          <div className="rp-fila">
            <label className="rp-campo rp-crece"><span>Observaciones</span>
              <textarea name="observaciones" rows={2} maxLength={500} placeholder={soya ? 'Ej. grano con vainas, llegó con lluvia' : 'Ej. sacos húmedos, olor extraño'} /></label>
          </div>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className={`rp-resumen-cabeza ${soya ? '' : 'oro'}`}>
            <small>Lote que se creará al cerrar</small>
            <strong>{codigoSugerido}</strong>
            <span>{pr?.nombre ?? (soya ? 'Soya en grano' : 'Aditivo')}{origen ? ` · ${origen}` : ''}</span>
          </div>
          <div className="rp-resumen-neto"><small>Neto estimado</small><strong>{neto == null ? '—' : kg(neto)}</strong>
            <span className="rp-ayuda">{habitual ? `Con la tara habitual de ${placaMay}. El real sale al pesar la tara.` : 'Sin tara habitual: el neto sale al pesar la tara.'}</span></div>
          <dl className="rp-resumen-datos">
            <div><dt>Silo</dt><dd>{siloElegido?.codigo ?? '—'}</dd></div>
            <div><dt>{soya ? 'Humedad · impurezas' : 'Humedad'}</dt><dd>{soya ? `${pct(h)} · ${pct(i)}` : pct(h)}</dd></div>
            <div><dt>Queda como</dt><dd><span className="rp-pildora oro">En planta · falta la tara</span></dd></div>
            <div><dt>Al cerrar</dt><dd><span className={`rp-pildora ${soya ? 'verde' : 'oro'}`}>{soya ? 'Disponible' : 'En cuarentena'}</span></dd></div>
          </dl>
          {g && (
            <div className="rp-resumen-descuento">
              <div><span>Grado estimado</span><strong>{textoGrado(g.grado)}{liq ? ` · ≈ ${kg(liq.castigoKg)} de castigo` : ''}</strong></div>
              <small>{liq ? `Peso líquido ≈ ${kg(liq.liquido)} con la tara habitual. ` : ''}Tabla de castigos de este tipo. Solo para liquidar al proveedor: no baja el saldo del lote.</small>
            </div>
          )}
          {(sobreTopeH || sobreTopeI) && (
            <div className="rp-resumen-alerta" role="status">
              {sobreTopeH ? `Humedad sobre el tope de ${n1(tabla!.humedadTope!)} %` : ''}{sobreTopeH && sobreTopeI ? ' · ' : ''}
              {sobreTopeI ? `Impurezas sobre el tope de ${n1(tabla!.impurezasTope!)} %` : ''}: rechazar o negociar con el proveedor.
            </div>
          )}
          {(soya || conTabla) && !castigos.length && (
            <div className="rp-resumen-descuento">
              <div><span>Descuento estimado</span><strong>{descuento == null ? '—' : kg(descuento)}</strong></div>
              <small>{calc && (calc.pctHumedad != null || calc.pctImpurezas != null) && neto != null
                ? `${[calc.pctHumedad != null ? `Humedad ${n1(calc.pctHumedad)} %` : '', calc.pctImpurezas != null ? `impurezas ${n1(calc.pctImpurezas)} %` : ''].filter(Boolean).join(' + ')}, según la tabla de este tipo. `
                : ''}Solo para liquidar al proveedor. No baja el saldo del lote.</small>
            </div>
          )}
          {!soya && (
            <div className="rp-resumen-descuento">
              <div><span>Antes de usarlo</span></div>
              <small>Cargue su análisis (humedad y, si es maní, aflatoxinas) y libérelo, o recházelo con motivo.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className="boton" disabled={pendiente || vacioProductos || silosValidos.length === 0 || enPlanta}>{pendiente ? 'Guardando…' : 'Guardar entrada'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
        {previas.length > 0 && (
          <div className="rp-previas">
            <small>Últimas entregas de este proveedor{pr ? ' (este tipo)' : ''}</small>
            {previas.map((e) => (
              <div key={e.lote}><strong>{e.lote}</strong><span>{kg(e.netoKg)} · {pct(e.humedad)}</span></div>
            ))}
          </div>
        )}
      </aside>
    </form>
  );
}
