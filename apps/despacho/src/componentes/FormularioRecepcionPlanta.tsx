'use client';
import Link from 'next/link';
import { startTransition, useActionState, useEffect, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import {
  avisoHumedad, ayudaRubro, decisionVigente, descuentoRecepcion, faltaParaDescargar, gradoMuestra, kg, limitesRecepcion, NOMBRE_RUBRO, pct, pesoLiquido, problemasMuestra, RUBROS, textoGrado, textoRango,
  type CastigoRubro, type DecisionCamion as Decision, type Rubro, type TablaDescuento, type TaraHabitual, type Valores,
} from '@/lib/recepciones';
import DecisionCamion from './DecisionCamion';
import type { Autoriza } from './FormularioSalidaRecepcion';

export interface ProveedorOpcion { id: string; codigo: string; nombre: string; zona: string | null; entregasMes: number }
export interface ProductoOpcion { id: string; nombre: string; tabla: TablaDescuento; castigos: CastigoRubro[] }
export interface SiloOpcion { id: string; codigo: string; nombre: string | null; tipo: string; capacidadKg: number | null; productoId: string | null; saldoKg: number; productosDentro: string[] }
export interface EntregaPrevia { origen: string; productoId: string; lote: string; netoKg: number; humedad: number }

const num = (t: string) => {
  const n = Number(t.replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

/**
 * Entrada de camión, 1ª pesada (diseño «Recepción - v7 entrada corregida»): soya o aditivo de un proveedor del
 * catálogo, guía y ticket obligatorios, peso bruto con hora automática, análisis y silo. El camión queda «En planta»;
 * el lote se crea al pesar la tara en la salida. El neto y el descuento se estiman con la tara habitual de la placa.
 * C2 (diseño «Recepción - decisión antes de descargar (tableta)»): en soya la decisión (aceptar, con condición o
 * rechazar) se toma aquí, después de la muestra y antes de elegir el silo. Rechazado: no se pide silo ni se descarga.
 */
export default function FormularioRecepcionPlanta({
  accion, tipo, productos, proveedores, silos, entregas, codigos, uid, placasHoy, guiasHoy, placasEnPlanta, taras, humedadBase, impurezasBase, autorizan = [],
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
  /** Quién puede autorizar «Aceptar con condición» o «Rechazar». */
  autorizan?: Autoriza[];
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
  const [eleccion, setEleccion] = useState<Decision>('');
  const [autoriza, setAutoriza] = useState('');
  const [motivo, setMotivo] = useState('');
  const [placa, setPlaca] = useState('');
  const [guia, setGuia] = useState('');
  const [ticket, setTicket] = useState('');
  // Hora de entrada que se guardará (La Paz): se muestra en vivo; la real la pone la base al registrar.
  const [hora, setHora] = useState('');
  useEffect(() => {
    const poner = () => setHora(new Date().toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' }));
    poner();
    const id = setInterval(poner, 30_000);
    return () => clearInterval(id);
  }, []);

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
  // Si la muestra cambia y aparece un problema, «Aceptar» deja de valer y hay que volver a decidir.
  const decision = decisionVigente(eleccion, problemas);
  const rechaza = soya && decision === 'rechazar';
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
  const lleno = (x: SiloOpcion) => (x.capacidadKg ? Math.min(100, Math.round((x.saldoKg / x.capacidadKg) * 100)) : null);
  // Lo que falta para guardar, en el orden del formulario.
  const faltan = [
    !pr && (soya ? 'tipo de soya' : 'tipo de aditivo'),
    !placaMay && 'placa',
    !proveedor && 'proveedor',
    !guia.trim() && 'guía',
    (b == null || !Number.isFinite(b)) && 'peso bruto',
    !ticket.trim() && 'ticket',
    h == null && 'humedad',
    soya && i == null && 'impurezas',
    !soya && pr && !siloElegido && 'almacén o silo',
  ].filter(Boolean) as string[];
  // Soya: lo que falta para autorizar la descarga (decisión y silo; quién autoriza y motivo si no es «Aceptar»).
  const faltaDescargar = soya ? faltaParaDescargar({ decision, autoriza, motivo, silo: !!siloElegido }) : [];
  const faltanTodo = [...faltan, ...faltaDescargar];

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
        {soya && !vacioProductos && (
          <div className={`rp-falta-descargar ${faltaDescargar.length ? '' : 'listo'}`} role="status">
            <strong>{faltaDescargar.length ? 'Falta para descargar' : rechaza ? 'Listo para registrar el rechazo' : 'Listo para autorizar la descarga'}</strong>
            {faltaDescargar.length > 0 && <span>{faltaDescargar.join(' · ').replace(/^./, (c) => c.toUpperCase())}</span>}
          </div>
        )}
        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
        {vacioProductos && (
          <div className="mensaje-error">{soya
            ? 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'
            : 'No hay aditivos activos. Créelos en Catálogos → Productos con Tipo de material «Aditivo».'}</div>
        )}

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>1 · Qué llega</strong>
            <nav className="rp-que-llega" aria-label="Qué llega">
              <Link href="/produccion/recepciones/nueva" className={soya ? 'activo' : ''} aria-current={soya ? 'page' : undefined}>Soya</Link>
              <Link href="/produccion/recepciones/nueva?tipo=aditivo" className={soya ? '' : 'activo'} aria-current={soya ? undefined : 'page'}>Aditivo</Link>
            </nav>
          </legend>
          {!vacioProductos && (
            <div className="rp-opciones-producto" role="radiogroup" aria-label={soya ? 'Tipo de soya' : 'Tipo de aditivo'}>
              {productos.map((x) => {
                const tiene = x.tabla.humedad.length > 0 || x.tabla.impurezas.length > 0;
                return (
                  <label key={x.id} className={`rp-opcion-producto ${producto === x.id ? 'activo' : ''}`}>
                    <input type="radio" name="producto_id" value={x.id} required checked={producto === x.id}
                      onChange={() => { setProducto(x.id); setSilo(''); }} />
                    <span><strong>{x.nombre}</strong>
                      <small>{[`Lotes ${(codigos[x.id] ?? '').split('-')[0] || '—'}`,
                        x.castigos.length ? 'tabla de castigos' : tiene ? 'su propia tabla de descuentos' : soya ? 'descuento sobre la base general' : 'entra en cuarentena'].join(' · ')}</small></span>
                  </label>
                );
              })}
            </div>
          )}
          <small className="rp-ayuda">{soya ? 'Tipos de soya' : 'Tipos de aditivo'} en <Link href="/catalogos/planta/materias">Catálogos → Planta → Materias primas</Link></small>
        </fieldset>

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>2 · Camión, proveedor y guía</strong></legend>
          <div className="rp-fila rp-fila-camion">
            <label className="rp-campo rp-placa"><span>Placa <Req /></span>
              <input name="placa" required maxLength={15} autoComplete="off" placeholder="Ej. 2847-KTR" className="rp-mayusculas"
                value={placa} onChange={(e) => setPlaca(e.target.value)} aria-invalid={enPlanta ? true : undefined} aria-describedby="rp-placa-aviso" />
              <small id="rp-placa-aviso" className={`rp-ayuda ${enPlanta ? 'rojo' : placaRepetida ? 'oro' : habitual ? 'verde' : ''}`} role={enPlanta ? 'alert' : undefined}>
                {enPlanta ? 'Ya está en planta esperando la tara. Registre su salida antes de otra entrada.'
                  : placaRepetida ? 'Ya entregó hoy. Si es otro viaje, continúe.'
                  : habitual ? `Tara habitual ${kg(habitual.mediana)}`
                  : placaMay ? 'Primera vez: sin tara habitual' : 'La tara se pesa a la salida'}</small></label>
            <label className="rp-campo rp-crece"><span>Proveedor <Req /></span>
              <select name="proveedor_id" required value={proveedor} onChange={(e) => setProveedor(e.target.value)} className={proveedor ? '' : 'rp-vacio'}>
                <option value="">{proveedores.length ? 'Elija el proveedor' : 'No hay proveedores de este tipo'}</option>
                {proveedores.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
              </select>
              {p ? <small className="rp-ayuda verde">{[p.zona, `${p.entregasMes} ${p.entregasMes === 1 ? 'entrega' : 'entregas'} este mes`].filter(Boolean).join(' · ')}</small>
                : <small className="rp-ayuda">¿No está? Agréguelo en <Link href="/catalogos/planta?seccion=proveedores">Catálogos → Planta → Proveedores</Link></small>}
            </label>
            <label className="rp-campo rp-corto"><span>N.º de guía <Req /></span>
              <input name="guia" required maxLength={30} autoComplete="off" placeholder="Ej. 1001553" value={guia} onChange={(e) => setGuia(e.target.value)} aria-describedby={guiaRepetida ? 'rp-guia-aviso' : undefined} />
              {guiaRepetida && <small id="rp-guia-aviso" className="rp-ayuda oro" role="status">Esta guía ya se registró hoy.</small>}</label>
            <label className="rp-campo rp-corto"><span>Chofer</span><input name="chofer" maxLength={80} placeholder="Opcional" /></label>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>3 · Peso bruto (camión lleno)</strong></legend>
          <div className="rp-fila">
            <label className="rp-campo rp-bruto"><span>Peso bruto <Req /></span>
              <span className="rp-peso"><input name="bruto_kg" required inputMode="decimal" placeholder={soya ? 'Ej. 38.420' : 'Ej. 1.250'} value={bruto} onChange={(e) => setBruto(e.target.value)}
                aria-invalid={errorBruto ? true : undefined} aria-describedby="rp-bruto-ayuda" /><b>kg</b></span>
              <small id="rp-bruto-ayuda" className={`rp-ayuda ${errorBruto ? 'rojo' : ''}`} role={errorBruto ? 'alert' : undefined}>
                {errorBruto ?? `Entre ${lim.brutoMin.toLocaleString('es-BO')} y ${lim.brutoMax.toLocaleString('es-BO')} kg · use punto para los miles`}</small>
            </label>
            <label className="rp-campo rp-corto"><span>Ticket de balanza <Req /></span>
              <input name="ticket" required maxLength={30} autoComplete="off" placeholder="Ej. 004512" value={ticket} onChange={(e) => setTicket(e.target.value)} className="rp-alto" />
              <small className="rp-ayuda">N.º impreso en el ticket de la 1ª pesada</small>
            </label>
            <div className="rp-campo rp-crece">
              <span>Hora de entrada</span>
              <span className="rp-hora"><strong>{hora ? `Hoy ${hora}` : 'Hoy'}</strong><small>automática</small></span>
              <small className="rp-ayuda">Se guarda la hora de La Paz al registrar</small>
            </div>
          </div>
        </fieldset>

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>4 · {soya ? 'Análisis de la muestra' : 'Humedad al recibir'}</strong>
            {soya && <small>{pr ? `Tabla de castigos de ${pr.nombre} · vacío = 0` : 'Elija el tipo de soya para ver su tabla de castigos'}</small>}</legend>
          {soya ? (
            <div className="rp-muestra">
              <div className="rp-rubros">
                {RUBROS.map((r) => {
                  const c = castigos.find((x) => x.rubro === r);
                  const obligatorio = r === 'humedad' || r === 'impurezas' || !!c?.obligatorio;
                  const v = num(med[r]);
                  const ay = r === 'humedad' ? ayudaH : r === 'impurezas' ? ayudaI : ayudaRubro(c, v);
                  return (
                    <label key={r} className="rp-campo"><span>{NOMBRE_RUBRO[r]} % {obligatorio && <Req />}</span>
                      <span className="rp-unidad"><input name={`${r}_pct`} required={obligatorio} inputMode="decimal"
                        placeholder={r === 'humedad' ? 'Ej. 13,0' : r === 'impurezas' ? 'Ej. 1,0' : '0'} value={med[r]}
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
                      ? `${problemas.join(', ')}: elija «Aceptar con condición» o «Rechazar» en el paso 5.`
                      : 'Ningún rubro pasa su máximo. Si uno lo pasa, solo se puede «Aceptar con condición» o «Rechazar».'}</small>
                  </div>
                ) : problemas.length > 0 ? (
                  <div className="rp-grado rojo" role="status"><strong>{problemas.join(', ')}</strong>
                    <small>Elija «Aceptar con condición» o «Rechazar» en el paso 5.</small></div>
                ) : castigos.length > 0 && (
                  <div className="rp-grado sin-datos"><strong>Grado estimado: falta humedad e impurezas</strong>
                    <small>Al escribirlas se calcula el grado con la tabla de castigos del tipo elegido.</small></div>
                )}
                {avisoH && <div className="rp-grado" role="status"><strong>Sin secadora</strong><small>{avisoH}</small></div>}
              </div>
            </div>
          ) : (
            <div className="rp-fila">
              <label className="rp-campo rp-crece"><span>Humedad % <Req /></span>
                <span className="rp-unidad"><input name="humedad_pct" required inputMode="decimal" placeholder="Ej. 9,5" value={humedad} onChange={(e) => setHumedad(e.target.value)} /><b>%</b></span>
                {ayudaH && <small className={`rp-ayuda ${ayudaH.clase}`}>{ayudaH.texto}</small>}
              </label>
              <label className="rp-campo rp-crece"><span>Impurezas %</span>
                <span className="rp-unidad"><input name="impurezas_pct" inputMode="decimal" placeholder="Opcional" value={impurezas} onChange={(e) => setImpurezas(e.target.value)} /><b>%</b></span>
                {ayudaI && <small className={`rp-ayuda ${ayudaI.clase}`}>{ayudaI.texto}</small>}
              </label>
            </div>
          )}
        </fieldset>

        {soya && (
          <fieldset className="rp-tarjeta rp-seccion" id="rp-decision">
            <legend className="rp-seccion-titulo"><strong>5 · ¿Qué hacemos con este camión?</strong>
              <small>Se decide antes de descargar. Rechazado: no se elige silo ni se descarga.</small></legend>
            <DecisionCamion decision={decision} onDecision={setEleccion} problemas={problemas} autorizan={autorizan}
              autoriza={autoriza} onAutoriza={setAutoriza} motivo={motivo} onMotivo={setMotivo}
              textoAceptar={g ? `Todos los rubros bajo su máximo. Grado ${textoGrado(g.grado)}.` : 'La muestra está dentro de lo permitido.'}
              textoRechazar="El camión no descarga. Queda registrado con su motivo; no crea lote ni inventario." />
          </fieldset>
        )}

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo" id="rp-silo-titulo"><strong>{soya ? '6 · Silo de descarga' : '5 · Almacén o silo'} y observaciones</strong>
            <small>{!pr ? 'Cada silo guarda un solo tipo' : soya ? `Solo silos libres o de ${pr.nombre}` : 'En cuarentena: silos vacíos o almacenes de sacos'}</small></legend>
          <div className="rp-campo" role="radiogroup" aria-labelledby="rp-silo-titulo">
            {rechaza ? (
              <p className="rp-ayuda">Camión rechazado: no se elige silo ni se descarga.</p>
            ) : !pr ? (
              <p className="rp-ayuda">Elija primero el {soya ? 'tipo de soya' : 'tipo de aditivo'} en el paso 1.</p>
            ) : silosValidos.length === 0 ? (
              <p className="mensaje-error">No hay silos libres para {pr.nombre.toLowerCase()}. Revíselos en <Link href="/catalogos/planta?seccion=silos">Catálogos → Planta → Silos</Link>.</p>
            ) : (
              <div className="rp-silos-tarjetas">
                {silosValidos.map((x) => {
                  const pctLleno = lleno(x);
                  const vacio = x.saldoKg <= 0;
                  return (
                    <label key={x.id} className={`rp-silo-tarjeta ${siloElegido?.id === x.id ? 'activo' : ''} ${noEntra(x) ? 'no-entra' : ''} ${vacio ? 'libre' : ''}`}>
                      <input type="radio" name="silo_id" value={x.id} checked={siloElegido?.id === x.id} onChange={() => setSilo(x.id)} required />
                      <span className="rp-silo-cabeza"><strong>{x.codigo}{vacio ? ' · libre' : ''}</strong><small>{vacio && x.capacidadKg == null ? 'Vacío' : llenado(x)}</small></span>
                      {pctLleno != null && !vacio && <span className="rp-silo-barra"><span style={{ width: `${pctLleno}%` }} /></span>}
                      <small>{vacio ? 'Al elegirlo queda asignado a este tipo.'
                        : pctLleno != null ? `${pctLleno} % lleno · ${Math.round(x.saldoKg).toLocaleString('es-BO')} de ${kg(x.capacidadKg!)}` : `${kg(x.saldoKg)} dentro`}</small>
                    </label>
                  );
                })}
              </div>
            )}
          </div>
          <label className="rp-campo"><span>Observaciones</span>
            <textarea name="observaciones" rows={2} maxLength={500} placeholder={soya ? 'Ej. grano con vainas, llegó con lluvia' : 'Ej. sacos húmedos, olor extraño'} /></label>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className={`rp-resumen-cabeza ${soya ? '' : 'oro'}`}>
            <small>Lote que se creará al cerrar</small>
            <strong>{codigoSugerido}</strong>
            <span>{pr?.nombre ?? (soya ? 'Elija el tipo de soya' : 'Elija el tipo de aditivo')}{origen ? ` · ${origen}` : ''}</span>
          </div>
          <dl className="rp-resumen-datos">
            <div><dt>Camión</dt><dd className={placaMay ? '' : 'falta'}>{placaMay ? [placaMay, guia.trim()].filter(Boolean).join(' · ') : 'Falta la placa'}</dd></div>
            <div><dt>Peso bruto</dt><dd className={b != null && Number.isFinite(b) ? '' : 'falta'}>{b != null && Number.isFinite(b) ? kg(b) : 'Falta'}</dd></div>
            <div><dt>Neto estimado</dt><dd className={neto == null ? 'falta' : ''}>{neto == null ? 'Al pesar la tara' : `≈ ${kg(neto)}`}</dd></div>
            {soya && castigos.length > 0 && (
              <div><dt>Grado estimado</dt><dd className={g ? (problemas.length ? 'rojo' : 'oro') : 'falta'}>{g ? `${textoGrado(g.grado)}${liq ? ` · ≈ ${kg(liq.castigoKg)} de castigo` : ''}` : 'Falta la muestra'}</dd></div>
            )}
            {!soya && <div><dt>Humedad</dt><dd className={h == null ? 'falta' : ''}>{h == null ? 'Falta' : pct(h)}</dd></div>}
            {soya && <div><dt>Decisión</dt><dd className={decision ? (rechaza ? 'rojo' : decision === 'condicion' ? 'oro' : '') : 'falta'}>
              {decision === 'aceptar' ? 'Aceptar' : decision === 'condicion' ? 'Aceptar con condición' : rechaza ? 'Rechazar' : 'Sin elegir'}</dd></div>}
            {!rechaza && <div><dt>Silo</dt><dd className={siloElegido ? '' : 'falta'}>{siloElegido?.codigo ?? 'Sin elegir'}</dd></div>}
            {!rechaza && <div><dt>Al cerrar</dt><dd><span className={`rp-pildora ${soya ? 'verde' : 'oro'}`}>{soya ? 'Disponible' : 'En cuarentena'}</span></dd></div>}
          </dl>
          {neto != null && <p className="rp-resumen-nota">Estimado con la tara habitual de la placa. El neto real sale con la tara de salida.</p>}
          {(sobreTopeH || sobreTopeI) && (
            <div className="rp-resumen-alerta" role="status">
              {sobreTopeH ? `Humedad sobre el tope de ${n1(tabla!.humedadTope!)} %` : ''}{sobreTopeH && sobreTopeI ? ' · ' : ''}
              {sobreTopeI ? `Impurezas sobre el tope de ${n1(tabla!.impurezasTope!)} %` : ''}: rechazar o negociar con el proveedor.
            </div>
          )}
          {pr && soya && !castigos.length && (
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
              <small>Cargue su análisis y libérelo, o recházelo con motivo.</small>
            </div>
          )}
          {faltanTodo.length > 0 && (
            <div className="rp-faltan" role="status">
              <strong>{soya ? (rechaza ? 'Para registrar el rechazo falta:' : 'Para autorizar la descarga falta:') : 'Para guardar falta:'}</strong>
              <small>{faltanTodo.join(', ').replace(/^./, (c) => c.toUpperCase())}.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className={`boton ${rechaza ? 'peligro' : ''}`}
              disabled={pendiente || vacioProductos || (!rechaza && !!pr && silosValidos.length === 0) || enPlanta || (soya && faltanTodo.length > 0)}>
              {pendiente ? 'Guardando…' : !soya ? 'Guardar entrada' : rechaza ? 'Registrar rechazo' : 'Autorizar descarga'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Cancelar</Link>
            <small className="rp-ayuda rp-centro">{rechaza ? 'El camión sale sin descargar. No crea lote ni inventario.' : 'El camión pasa a «Camiones en planta» para descargar y pesar la tara.'}</small>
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
