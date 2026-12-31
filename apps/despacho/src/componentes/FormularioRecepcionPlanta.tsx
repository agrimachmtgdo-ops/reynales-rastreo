'use client';
import CampoHora from '@/componentes/CampoHora';
import Link from 'next/link';
import { startTransition, useActionState, useEffect, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerKg } from '@/lib/pesos';
import {
  avisoHumedad, ayudaRubro, decisionVigente, descuentoRecepcion, esMateriaPrima, esRubroFijo, faltaParaDescargar, gradoMuestra, kg, limitesRecepcion, pct,
  castigoRubro, leerSacos, pesoLiquido, problemasMuestra, problemasRubros, RUBROS, rubrosPorOmision, sobreMaximoAceptar, sobreTope, textoGrado, textoRango, totalPesadas,
  type CastigoPropio, type CastigoRubro, type ClaseProducto, type DecisionCamion as Decision, type RubroRecepcion, type TablaDescuento, type TaraHabitual, type TipoRecepcion, type Valores,
} from '@/lib/recepciones';
import { errorHoraBoleta, errorPlaca, guiaUsada, horaBoleta, placaNormal, ticketUsado, type NumerosUsados } from '@/lib/boletaRecepcion';
import DecisionCamion from './DecisionCamion';
import type { Autoriza } from './FormularioSalidaRecepcion';

export interface ProveedorOpcion { id: string; codigo: string; nombre: string; zona: string | null; entregasMes: number }
export interface ProductoOpcion {
  id: string; nombre: string; tabla: TablaDescuento; castigos: CastigoRubro[];
  /** Fase 0 · D: rubros de la muestra, clases o calibres y si se recibe en báscula de plataforma (sacos). */
  rubros?: RubroRecepcion[]; clases?: ClaseProducto[]; plataforma?: boolean;
  /** Castigos de rubros propios del producto (por ejemplo, aflatoxina), con su máximo. */
  castigosPropios?: CastigoPropio[];
}
export interface SiloOpcion { id: string; codigo: string; nombre: string | null; tipo: string; capacidadKg: number | null; productoId: string | null; saldoKg: number; productosDentro: string[] }
export interface EntregaPrevia { origen: string; productoId: string; lote: string; netoKg: number; humedad: number }

const num = (t: string) => {
  const n = Number(t.replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
type FilaPesada = { bruto: string; tara: string; sacos: string };
const PESADA_VACIA: FilaPesada = { bruto: '', tara: '', sacos: '' };

/**
 * Entrada de camión, 1ª pesada (diseño «Recepción - v7 entrada corregida»): soya o aditivo de un proveedor del
 * catálogo, guía y ticket obligatorios, peso bruto con hora automática, análisis y silo. El camión queda «En planta»;
 * el lote se crea al pesar la tara en la salida. El neto y el descuento se estiman con la tara habitual de la placa.
 * C2 (diseño «Recepción - decisión antes de descargar (tableta)»): en soya la decisión (aceptar, con condición o
 * rechazar) se toma aquí, después de la muestra y antes de elegir el silo. Rechazado: no se pide silo ni se descarga.
 */
export default function FormularioRecepcionPlanta({
  accion, tipo, materia = 'soya', productos, proveedores, silos, entregas, codigos, uid, hoy, placasHoy, usados, placasEnPlanta, taras, humedadBase, impurezasBase, autorizan = [], conCalidad = false,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  tipo: TipoRecepcion;
  /** Cómo se llama la materia prima en los textos («soya» en Yacuiba; «materia prima» si hay de varias clases). */
  materia?: string;
  productos: ProductoOpcion[]; proveedores: ProveedorOpcion[]; silos: SiloOpcion[]; entregas: EntregaPrevia[];
  codigos: Record<string, string>; uid: string; hoy: string; placasHoy: string[];
  /** Tickets y guías de los últimos seis meses: no se pueden repetir. */
  usados: NumerosUsados;
  /** Placas que ya están en planta esperando la tara (no pueden entrar otra vez). */
  placasEnPlanta: string[];
  /** Tara habitual por placa (mediana de sus últimas 10 taras). */
  taras: Record<string, TaraHabitual>;
  humedadBase: number; impurezasBase: number;
  /** Quién puede autorizar «Aceptar con condición» o «Rechazar». */
  autorizan?: Autoriza[];
  /** La base ya tiene el módulo de Calidad: Báscula puede dejarle la muestra y la decisión, una sola vez. */
  conCalidad?: boolean;
}) {
  const soya = esMateriaPrima(tipo);
  const Materia = materia.replace(/^./, (c) => c.toUpperCase());
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [proveedor, setProveedor] = useState('');
  const [producto, setProducto] = useState(productos.length === 1 ? productos[0]!.id : '');
  const [bruto, setBruto] = useState('');
  const [med, setMed] = useState<Record<string, string>>({ humedad: '', impurezas: '', danado: '', inmaduro: '', partido: '', calor: '', otros_colores: '', enfermedades: '' });
  // Fase 0 · D: báscula de plataforma (entrega chica en sacos) con una o varias pesadas; clase o calibre; sacos.
  const [pesaje, setPesaje] = useState<'camion' | 'plataforma'>('camion');
  const [filasPesada, setFilasPesada] = useState<FilaPesada[]>([PESADA_VACIA]);
  const [sacosTxt, setSacosTxt] = useState('');
  const [clase, setClase] = useState('');
  const [confirmaSilo, setConfirmaSilo] = useState(false);
  const [olor, setOlor] = useState<'' | 'normal' | 'moho' | 'otro'>('');
  // Sin respuesta puesta: quien toma la muestra dice si hay insectos y cómo es el olor.
  const [insectos, setInsectos] = useState<boolean | null>(null);
  const [paraCalidad, setParaCalidad] = useState(false);
  const humedad = med.humedad ?? '';
  const impurezas = med.impurezas ?? '';
  const [silo, setSilo] = useState('');
  const [eleccion, setEleccion] = useState<Decision>('');
  const [autoriza, setAutoriza] = useState('');
  const [motivo, setMotivo] = useState('');
  const [placa, setPlaca] = useState('');
  const [placaEscrita, setPlacaEscrita] = useState(false);
  const [guia, setGuia] = useState('');
  const [ticket, setTicket] = useState('');
  // Hora real de entrada: la que imprime la boleta (el registro puede hacerse después).
  const [fechaEntrada, setFechaEntrada] = useState(hoy);
  const [horaEntrada, setHoraEntrada] = useState('');
  // Báscula de plataforma: hora de La Paz, en vivo; la pone la base al registrar.
  const [hora, setHora] = useState('');
  useEffect(() => {
    const poner = () => setHora(new Date().toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' }));
    poner();
    const id = setInterval(poner, 30_000);
    return () => clearInterval(id);
  }, []);

  const pr = productos.find((x) => x.id === producto);
  const plat = !!pr?.plataforma && pesaje === 'plataforma';
  // Una sola evaluación por camión: la toma Báscula ahora o la deja a Calidad. En plataforma la entrega se cierra en el mismo paso.
  const evaluaCalidad = soya && !plat && conCalidad && paraCalidad;
  const pesadas = filasPesada.map((x) => ({ bruto: x.bruto.trim() ? leerKg(x.bruto) : null, tara: x.tara.trim() ? leerKg(x.tara) : null,
    sacos: leerSacos(x.sacos) }));
  const totPesadas = totalPesadas(pesadas);
  const b = plat ? totPesadas.bruto : leerKg(bruto);
  const placaMay = placa.trim().toUpperCase();
  const placaN = placaNormal(placa);
  const habitual = placaN && !plat ? taras[placaN] : undefined;
  const enPlanta = placaN !== '' && placasEnPlanta.includes(placaN);
  const malaPlaca = errorPlaca(placa, guia, ticket);
  // El aviso sale al dejar el campo, no mientras se escribe.
  const avisoPlaca = placaEscrita ? malaPlaca : null;
  // Neto y descuento estimados con la tara habitual de la placa (el real sale al pesar la tara). En plataforma, el neto es exacto.
  const t = habitual?.mediana ?? null;
  const neto = plat ? (totPesadas.error ? null : totPesadas.neto)
    : b != null && t != null && Number.isFinite(b) && b > t ? Math.round(b * 10) / 10 - t : null;
  const lim = limitesRecepcion(tipo);
  // Error al momento (antes de enviar): bruto fuera de rango.
  const errorBruto = !plat && b != null && Number.isFinite(b) && bruto.trim() !== '' && (b < lim.brutoMin || b > lim.brutoMax)
    ? `El bruto va de ${lim.brutoMin.toLocaleString('es-BO')} a ${lim.brutoMax.toLocaleString('es-BO')} kg. ¿Escribió el punto de miles? (ej. 38.420)` : null;
  const placaRepetida = !enPlanta && placaN !== '' && placasHoy.includes(placaN);
  const guiaEn = guiaUsada(usados, guia, proveedor);
  const ticketEn = ticketUsado(usados, ticket, plat ? 'plataforma' : 'camion');
  const errorHora = plat || !horaEntrada ? null : errorHoraBoleta(horaBoleta(fechaEntrada, horaEntrada), 'entrada');
  const h = num(humedad);
  const i = num(impurezas);
  // Rubros de la muestra del producto elegido (los de siempre del tipo mientras no se elige).
  const rubrosVista = pr?.rubros?.length ? pr.rubros : rubrosPorOmision(tipo, pr?.tabla.humedadTope ?? null, pr?.tabla.impurezasTope ?? null);
  const clases = pr?.clases ?? [];
  const tabla = pr?.tabla;
  const conTabla = !!tabla && (tabla.humedad.length > 0 || tabla.impurezas.length > 0);
  // Tabla local de Santa Cruz: grado = 100 − suma de castigos; peso líquido = neto × grado / 100.
  const castigos = soya ? pr?.castigos ?? [] : [];
  const valores: Valores = Object.fromEntries(RUBROS.map((r) => [r, num(med[r] ?? '')]));
  const valorRubro = (r: string) => num(med[r] ?? '');
  // Rubros propios con castigo (por ejemplo, aflatoxina): también restan del grado y tienen su máximo.
  const propios = soya ? pr?.castigosPropios ?? [] : [];
  const g0 = castigos.length && h != null && i != null ? gradoMuestra(castigos, valores) : null;
  const castigoPropios = propios.reduce((s, c) => s + castigoRubro(c.tramos, valorRubro(c.rubro)), 0);
  const g = g0 ? { ...g0, grado: Math.max(Math.round((g0.grado - castigoPropios) * 100) / 100, 0) } : null;
  // Lo que impide «Aceptar» (igual que la base): máximos de la tabla de castigos y máximos para aceptar de los rubros.
  const problemas = soya ? [...problemasMuestra(g, insectos, olor), ...problemasRubros(rubrosVista, valorRubro, propios, g?.sobreMaximo ?? [])] : [];
  const avisoH = soya && castigos.length ? avisoHumedad(castigos, h) : null;
  // Si la muestra cambia y aparece un problema, «Aceptar» deja de valer y hay que volver a decidir.
  const decision = evaluaCalidad ? '' : decisionVigente(eleccion, problemas);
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
    !pr && (soya ? `tipo de ${materia}` : 'tipo de aditivo'),
    !plat && !placaMay && 'placa',
    malaPlaca && 'corregir la placa',
    !proveedor && 'proveedor',
    !plat && !guia.trim() && 'guía',
    guiaEn && 'corregir la guía',
    !plat && (b == null || !Number.isFinite(b)) && 'peso bruto',
    plat && totPesadas.error && 'pesadas',
    !plat && !ticket.trim() && 'ticket',
    ticketEn && 'corregir el ticket',
    !plat && (!horaEntrada || errorHora) && 'hora de entrada',
    ...(evaluaCalidad ? [] : rubrosVista).filter((r) => r.obligatorio && num(med[r.rubro] ?? '') == null).map((r) => r.nombre.toLowerCase()),
    soya && !evaluaCalidad && !olor && 'olor',
    soya && !evaluaCalidad && insectos === null && 'insectos vivos',
    !soya && pr && !siloElegido && 'almacén o silo',
    plat && !rechaza && siloElegido && noEntra(siloElegido) && !confirmaSilo && 'confirmar el silo',
  ].filter(Boolean) as string[];
  // Soya: lo que falta para autorizar la descarga (decisión y silo; quién autoriza y motivo si no es «Aceptar»).
  const faltaDescargar = soya ? faltaParaDescargar({ decision, autoriza, motivo, silo: !!siloElegido, evaluaCalidad }) : [];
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
      <input type="hidden" name="pesaje" value={plat ? 'plataforma' : 'camion'} />
      <input type="hidden" name="uid" value={uid} />
      <div className="rp-columna">
        {soya && !vacioProductos && (
          <div className={`rp-falta-descargar ${faltaDescargar.length ? '' : 'listo'}`} role="status">
            <strong>{evaluaCalidad ? (faltaDescargar.length ? 'Falta para guardar' : 'Descarga cuando Calidad lo evalúe') : faltaDescargar.length ? 'Falta para descargar' : rechaza ? 'Listo para registrar el rechazo' : 'Listo para autorizar la descarga'}</strong>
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
              <Link href="/produccion/recepciones/nueva" className={soya ? 'activo' : ''} aria-current={soya ? 'page' : undefined}>{Materia}</Link>
              <Link href="/produccion/recepciones/nueva?tipo=aditivo" className={soya ? '' : 'activo'} aria-current={soya ? undefined : 'page'}>Aditivo</Link>
            </nav>
          </legend>
          {!vacioProductos && (
            <div className="rp-opciones-producto" role="radiogroup" aria-label={soya ? `Tipo de ${materia}` : 'Tipo de aditivo'}>
              {productos.map((x) => {
                const tiene = x.tabla.humedad.length > 0 || x.tabla.impurezas.length > 0;
                return (
                  <label key={x.id} className={`rp-opcion-producto ${producto === x.id ? 'activo' : ''}`}>
                    <input type="radio" name="producto_id" value={x.id} required checked={producto === x.id}
                      onChange={() => { setProducto(x.id); setSilo(''); setClase(''); if (!x.plataforma) setPesaje('camion'); }} />
                    <span><strong>{x.nombre}</strong>
                      <small>{[`Lotes ${(codigos[x.id] ?? '').split('-')[0] || '—'}`,
                        x.castigos.length ? 'tabla de castigos' : tiene ? 'su propia tabla de descuentos' : soya ? 'descuento sobre la base general' : 'entra en cuarentena'].join(' · ')}</small></span>
                  </label>
                );
              })}
            </div>
          )}
          {pr?.plataforma && (
            <div className="rp-campo" role="radiogroup" aria-label="Báscula">
              <span>Báscula</span>
              <span className="rp-segmentos">
                <label className={!plat ? 'activo' : ''}><input type="radio" name="pesaje_elegido" value="camion" checked={!plat} onChange={() => setPesaje('camion')} />Camión (2 pesadas)</label>
                <label className={plat ? 'activo' : ''}><input type="radio" name="pesaje_elegido" value="plataforma" checked={plat} onChange={() => setPesaje('plataforma')} />Plataforma (sacos)</label>
              </span>
            </div>
          )}
          {clases.length > 0 && (
            <label className="rp-campo"><span>Clase o calibre</span>
              <select name="clase_id" value={clase} onChange={(e) => setClase(e.target.value)} className={clase ? '' : 'rp-vacio'}>
                <option value="">Sin clasificar</option>
                {clases.map((c) => <option key={c.id} value={c.id}>{c.nombre ? `${c.codigo} · ${c.nombre}` : c.codigo}</option>)}
              </select>
              {clases.find((c) => c.id === clase)?.regla && <small className="rp-ayuda">{clases.find((c) => c.id === clase)!.regla}</small>}
            </label>
          )}
          <small className="rp-ayuda">¿Ya estaba en planta? No es un camión: <Link href="/produccion/materia-prima#apertura">cárguelo como lote de apertura</Link>.</small>
          <small className="rp-ayuda">{soya ? `Tipos de ${materia}` : 'Tipos de aditivo'} en <Link href="/catalogos/planta/materias">Catálogos → Planta → Materias primas</Link></small>
        </fieldset>

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>{plat ? '2 · Proveedor y entrega' : '2 · Camión, proveedor y guía'}</strong></legend>
          <div className="rp-fila rp-fila-camion">
            <label className="rp-campo rp-placa"><span>Placa {!plat && <Req />}</span>
              <input name="placa" required={!plat} maxLength={15} autoComplete="off" placeholder={plat ? 'Opcional' : 'Ej. 2847-KTR'} className="rp-mayusculas"
                value={placa} onChange={(e) => setPlaca(e.target.value)} onBlur={() => setPlacaEscrita(true)} aria-invalid={enPlanta || avisoPlaca ? true : undefined} aria-describedby="rp-placa-aviso" />
              <small id="rp-placa-aviso" className={`rp-ayuda ${enPlanta || avisoPlaca ? 'rojo' : placaRepetida ? 'oro' : habitual ? 'verde' : ''}`} role={enPlanta || avisoPlaca ? 'alert' : undefined}>
                {enPlanta ? 'Ya está en planta esperando la tara. Registre su salida antes de otra entrada.'
                  : avisoPlaca ? avisoPlaca
                  : placaRepetida ? 'Ya entregó hoy. Si es otro viaje, continúe.'
                  : habitual ? `Tara habitual ${kg(habitual.mediana)}`
                  : plat ? 'Si llegó en vehículo' : placaMay ? 'Primera vez: sin tara habitual' : 'La tara se pesa a la salida'}</small></label>
            <label className="rp-campo rp-crece"><span>Proveedor <Req /></span>
              <select name="proveedor_id" required value={proveedor} onChange={(e) => setProveedor(e.target.value)} className={proveedor ? '' : 'rp-vacio'}>
                <option value="">{proveedores.length ? 'Elija el proveedor' : 'No hay proveedores de este tipo'}</option>
                {proveedores.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
              </select>
              {p ? <small className="rp-ayuda verde">{[p.zona, `${p.entregasMes} ${p.entregasMes === 1 ? 'entrega' : 'entregas'} este mes`].filter(Boolean).join(' · ')}</small>
                : <small className="rp-ayuda">¿No está? Agréguelo en <Link href="/catalogos/planta?seccion=proveedores">Catálogos → Planta → Proveedores</Link></small>}
            </label>
            <label className="rp-campo rp-corto"><span>N.º de guía {!plat && <Req />}</span>
              <input name="guia" required={!plat} maxLength={30} autoComplete="off" placeholder="Ej. 1001553" value={guia} onChange={(e) => setGuia(e.target.value)} aria-invalid={guiaEn ? true : undefined} aria-describedby={guiaEn ? 'rp-guia-aviso' : undefined} />
              {guiaEn && <small id="rp-guia-aviso" className="rp-ayuda rojo" role="alert">Ya está en {guiaEn}. Revise el número.</small>}</label>
            <label className="rp-campo rp-corto"><span>Chofer</span><input name="chofer" maxLength={80} placeholder="Opcional" /></label>
          </div>
        </fieldset>

        {plat ? (
          <fieldset className="rp-tarjeta rp-seccion">
            <legend className="rp-seccion-titulo"><strong>3 · Pesadas en la báscula de plataforma</strong>
              <small>Una fila por pesada. La tara es el envase o la tarima (vacío = 0).</small></legend>
            <input type="hidden" name="pesadas" value={JSON.stringify(filasPesada)} />
            <div className="md-fila md-encabezado" aria-hidden="true"><span>Peso kg</span><span>Tara kg</span><span>Sacos</span><span /></div>
            {filasPesada.map((x, k) => (
              <div key={k} className="md-fila">
                <input name={`pesada_${k}`} inputMode="decimal" aria-label={`Pesada ${k + 1}: peso en kg`} placeholder="Ej. 520,5" value={x.bruto}
                  onChange={(e) => setFilasPesada(filasPesada.map((y, j) => (j === k ? { ...y, bruto: e.target.value } : y)))} />
                <input inputMode="decimal" aria-label={`Pesada ${k + 1}: tara en kg`} placeholder="0" value={x.tara}
                  onChange={(e) => setFilasPesada(filasPesada.map((y, j) => (j === k ? { ...y, tara: e.target.value } : y)))} />
                <input inputMode="numeric" aria-label={`Pesada ${k + 1}: sacos`} placeholder="Opcional" value={x.sacos}
                  onChange={(e) => setFilasPesada(filasPesada.map((y, j) => (j === k ? { ...y, sacos: e.target.value } : y)))} />
                <button type="button" className="boton-texto" aria-label={`Quitar la pesada ${k + 1}`} disabled={filasPesada.length === 1}
                  onClick={() => setFilasPesada(filasPesada.filter((_, j) => j !== k))}>Quitar</button>
              </div>
            ))}
            <button type="button" className="boton-texto verde md-agregar" disabled={filasPesada.length >= 200}
              onClick={() => setFilasPesada([...filasPesada, PESADA_VACIA])}>+ Agregar pesada</button>
            <p className={`rp-ayuda ${totPesadas.error && filasPesada.some((x) => x.bruto.trim()) ? 'rojo' : ''}`} role="status">
              {totPesadas.error && filasPesada.some((x) => x.bruto.trim()) ? totPesadas.error
                : `Total: ${kg(totPesadas.bruto)} − tara ${kg(totPesadas.tara)} = neto ${kg(totPesadas.neto)}${totPesadas.sacos != null ? ` · ${totPesadas.sacos} sacos` : ''}`}</p>
            <div className="rp-fila">
              <label className="rp-campo rp-corto"><span>Sacos en total</span>
                <input name="sacos" inputMode="numeric" maxLength={7} placeholder={totPesadas.sacos != null ? String(totPesadas.sacos) : 'Opcional'} value={sacosTxt} onChange={(e) => setSacosTxt(e.target.value)} />
                <small className="rp-ayuda">Vacío: la suma de las pesadas</small></label>
              <label className="rp-campo rp-corto"><span>Ticket de balanza</span>
                <input name="ticket" maxLength={30} autoComplete="off" placeholder="Opcional" value={ticket} onChange={(e) => setTicket(e.target.value)} />
                {ticketEn && <small className="rp-ayuda rojo" role="alert">Ya está en {ticketEn}. Revise el número.</small>}</label>
              <div className="rp-campo rp-crece">
                <span>Hora</span>
                <span className="rp-hora"><strong>{hora ? `Hoy ${hora}` : 'Hoy'}</strong><small>automática</small></span>
                <small className="rp-ayuda">Se registra y se cierra en un solo paso</small>
              </div>
            </div>
          </fieldset>
        ) : (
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
                <input name="ticket" required maxLength={30} autoComplete="off" placeholder="Ej. 004512" value={ticket} onChange={(e) => setTicket(e.target.value)} className="rp-alto"
                  aria-invalid={ticketEn ? true : undefined} aria-describedby="rp-ticket-aviso" />
                <small id="rp-ticket-aviso" className={`rp-ayuda ${ticketEn ? 'rojo' : ''}`} role={ticketEn ? 'alert' : undefined}>
                  {ticketEn ? `Ya está en ${ticketEn}. Revise el número.` : 'N.º impreso en el ticket de la 1ª pesada'}</small>
              </label>
              {pr?.plataforma && (
                <label className="rp-campo rp-corto"><span>Sacos</span>
                  <input name="sacos" inputMode="numeric" maxLength={7} placeholder="Opcional" value={sacosTxt} onChange={(e) => setSacosTxt(e.target.value)} /></label>
              )}
              <label className="rp-campo rp-corto"><span>Fecha de entrada <Req /></span>
                <input type="date" name="fecha_entrada" required max={hoy} value={fechaEntrada} onChange={(e) => setFechaEntrada(e.target.value)} /></label>
              <label className="rp-campo rp-corto"><span>Hora de entrada <Req /></span>
                <CampoHora name="hora_entrada" required value={horaEntrada} onChange={setHoraEntrada}
                  aria-invalid={errorHora ? true : undefined} aria-describedby="rp-hora-aviso" />
                <small id="rp-hora-aviso" className={`rp-ayuda ${errorHora ? 'rojo' : ''}`} role={errorHora ? 'alert' : undefined}>{errorHora ?? 'La que imprime la boleta'}</small></label>
            </div>
          </fieldset>
        )}

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>4 · {soya ? 'Análisis de la muestra' : 'Humedad al recibir'}</strong>
            {soya && <small>{pr ? `Tabla de castigos de ${pr.nombre} · vacío = sin medir` : `Elija el tipo de ${materia} para ver su tabla de castigos`}</small>}</legend>
          <input type="hidden" name="rubros" value={JSON.stringify(rubrosVista)} />
          {soya && !plat && conCalidad && (
            <div className="rp-campo" role="radiogroup" aria-label="Quién evalúa la muestra">
              <span>¿Quién evalúa la muestra?</span>
              <span className="rp-segmentos">
                <label className={!evaluaCalidad ? 'activo' : ''}><input type="radio" name="evalua_calidad" value="0" checked={!evaluaCalidad} onChange={() => setParaCalidad(false)} />Báscula, ahora</label>
                <label className={evaluaCalidad ? 'activo' : ''}><input type="radio" name="evalua_calidad" value="1" checked={evaluaCalidad} onChange={() => setParaCalidad(true)} />Calidad</label>
              </span>
              <small className="rp-ayuda">{evaluaCalidad ? 'Calidad registra la muestra y la decisión. El camión no descarga hasta entonces.' : 'Se evalúa una sola vez: Calidad ve este resultado y no lo repite.'}</small>
            </div>
          )}
          {evaluaCalidad ? null : soya ? (
            <div className="rp-muestra">
              <div className="rp-rubros">
                {rubrosVista.map((rb) => {
                  const r = rb.rubro;
                  const fijo = esRubroFijo(r);
                  const c = fijo ? castigos.find((x) => x.rubro === r) : undefined;
                  const cp = fijo ? undefined : propios.find((x) => x.rubro === r);
                  const obligatorio = rb.obligatorio || !!c?.obligatorio || !!cp?.obligatorio;
                  const v = num(med[r] ?? '');
                  const tope = sobreTope(rb, v);
                  const sobreTabla = (fijo ? c?.maximo : cp?.maximo) != null && v != null && v > (fijo ? c!.maximo! : cp!.maximo!);
                  const sobreAceptar = !sobreTabla && !!sobreMaximoAceptar(rb, v);
                  const xp = cp && v != null ? castigoRubro(cp.tramos, v) : 0;
                  const ay = r === 'humedad' ? ayudaH : r === 'impurezas' ? ayudaI
                    : sobreAceptar ? { texto: 'Sobre el máximo para aceptar: con condición o rechazo', clase: 'rojo' as const }
                    : fijo ? ayudaRubro(c, v)
                    : sobreTabla ? { texto: 'Sobre su máximo: con condición o rechazo', clase: 'rojo' as const }
                    : tope ? { texto: tope, clase: 'rojo' as const }
                    : xp > 0 ? { texto: `Castigo ${textoGrado(xp)}`, clase: 'oro' as const } : null;
                  return (
                    <label key={r} className="rp-campo"><span>{rb.nombre} {rb.unidad} {obligatorio && <Req />}</span>
                      <span className="rp-unidad"><input name={fijo ? `${r}_pct` : `calidad_${r}`} required={obligatorio} inputMode="decimal"
                        placeholder={obligatorio ? 'Medido' : fijo ? 'Sin medir' : 'Opcional'} value={med[r] ?? ''}
                        onChange={(e) => setMed((m) => ({ ...m, [r]: e.target.value }))} /><b>{rb.unidad}</b></span>
                      {ay && <small className={`rp-ayuda ${ay.clase}`}>{ay.texto}</small>}
                    </label>
                  );
                })}
              </div>
              <div className="rp-muestra-pie">
                <div className="rp-campo" role="radiogroup" aria-label="Olor" aria-required="true">
                  <span>Olor <Req /></span>
                  <span className="rp-segmentos">
                    {(['normal', 'moho', 'otro'] as const).map((o) => (
                      <label key={o} className={olor === o ? 'activo' : ''}><input type="radio" name="olor" value={o} checked={olor === o} onChange={() => setOlor(o)} />
                        {o === 'normal' ? 'Normal' : o === 'moho' ? 'Moho' : 'Otro'}</label>
                    ))}
                  </span>
                </div>
                <div className="rp-campo" role="radiogroup" aria-label="Insectos vivos" aria-required="true">
                  <span>Insectos vivos <Req /></span>
                  <span className="rp-segmentos">
                    <label className={insectos === false ? 'activo' : ''}><input type="radio" name="insectos_vivos" value="false" checked={insectos === false} onChange={() => setInsectos(false)} />No</label>
                    <label className={insectos ? 'activo rojo' : ''}><input type="radio" name="insectos_vivos" value="true" checked={insectos === true} onChange={() => setInsectos(true)} />Sí</label>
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
              {rubrosVista.map((rb) => {
                const r = rb.rubro;
                const fijo = esRubroFijo(r);
                const v = num(med[r] ?? '');
                const tope = sobreTope(rb, v);
                const ay = r === 'humedad' ? ayudaH : r === 'impurezas' ? ayudaI : tope ? { texto: tope, clase: 'rojo' } : null;
                return (
                  <label key={r} className="rp-campo rp-crece"><span>{rb.nombre} {rb.unidad} {rb.obligatorio && <Req />}</span>
                    <span className="rp-unidad"><input name={fijo ? `${r}_pct` : `calidad_${r}`} required={rb.obligatorio} inputMode="decimal"
                      placeholder={rb.obligatorio ? 'Medido' : 'Opcional'} value={med[r] ?? ''}
                      onChange={(e) => setMed((m) => ({ ...m, [r]: e.target.value }))} /><b>{rb.unidad}</b></span>
                    {ay && <small className={`rp-ayuda ${ay.clase}`}>{ay.texto}</small>}
                  </label>
                );
              })}
            </div>
          )}
        </fieldset>

        {soya && !evaluaCalidad && (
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
          <legend className="rp-seccion-titulo" id="rp-silo-titulo"><strong>{soya ? `${evaluaCalidad ? 5 : 6} · Silo de descarga` : '5 · Almacén o silo'} y observaciones</strong>
            <small>{!pr ? 'Cada silo guarda un solo tipo' : soya ? `Solo silos libres o de ${pr.nombre}` : 'En cuarentena: silos vacíos o almacenes de sacos'}</small></legend>
          <div className="rp-campo" role="radiogroup" aria-labelledby="rp-silo-titulo">
            {rechaza ? (
              <p className="rp-ayuda">Camión rechazado: no se elige silo ni se descarga.</p>
            ) : !pr ? (
              <p className="rp-ayuda">Elija primero el {soya ? `tipo de ${materia}` : 'tipo de aditivo'} en el paso 1.</p>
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
            <span>{pr?.nombre ?? (soya ? `Elija el tipo de ${materia}` : 'Elija el tipo de aditivo')}{origen ? ` · ${origen}` : ''}</span>
          </div>
          <dl className="rp-resumen-datos">
            {plat ? (<>
              <div><dt>Entrega</dt><dd>{[`${filasPesada.length} ${filasPesada.length === 1 ? 'pesada' : 'pesadas'}`,
                (sacosTxt.trim() || totPesadas.sacos != null) && `${sacosTxt.trim() || totPesadas.sacos} sacos`, placaMay].filter(Boolean).join(' · ')}</dd></div>
              <div><dt>Neto</dt><dd className={neto == null ? 'falta' : ''}>{neto == null ? 'Faltan las pesadas' : kg(neto)}</dd></div>
            </>) : (<>
              <div><dt>Camión</dt><dd className={placaMay ? '' : 'falta'}>{placaMay ? [placaMay, guia.trim()].filter(Boolean).join(' · ') : 'Falta la placa'}</dd></div>
              <div><dt>Peso bruto</dt><dd className={b != null && Number.isFinite(b) ? '' : 'falta'}>{b != null && Number.isFinite(b) ? kg(b) : 'Falta'}</dd></div>
              <div><dt>Neto estimado</dt><dd className={neto == null ? 'falta' : ''}>{neto == null ? 'Al pesar la tara' : `≈ ${kg(neto)}`}</dd></div>
            </>)}
            {soya && !evaluaCalidad && castigos.length > 0 && (
              <div><dt>Grado estimado</dt><dd className={g ? (problemas.length ? 'rojo' : 'oro') : 'falta'}>{g ? `${textoGrado(g.grado)}${liq ? ` · ≈ ${kg(liq.castigoKg)} de castigo` : ''}` : 'Falta la muestra'}</dd></div>
            )}
            {!soya && <div><dt>Humedad</dt><dd className={h == null ? 'falta' : ''}>{h == null ? 'Falta' : pct(h)}</dd></div>}
            {evaluaCalidad && <div><dt>Decisión</dt><dd className="oro">La toma Calidad</dd></div>}
            {soya && !evaluaCalidad && <div><dt>Decisión</dt><dd className={decision ? (rechaza ? 'rojo' : decision === 'condicion' ? 'oro' : '') : 'falta'}>
              {decision === 'aceptar' ? 'Aceptar' : decision === 'condicion' ? 'Aceptar con condición' : rechaza ? 'Rechazar' : 'Sin elegir'}</dd></div>}
            {!rechaza && <div><dt>Silo</dt><dd className={siloElegido ? '' : 'falta'}>{siloElegido?.codigo ?? 'Sin elegir'}</dd></div>}
            {!rechaza && <div><dt>Al cerrar</dt><dd><span className={`rp-pildora ${soya ? 'verde' : 'oro'}`}>{soya ? 'Disponible' : 'En cuarentena'}</span></dd></div>}
          </dl>
          {neto != null && !plat && <p className="rp-resumen-nota">Estimado con la tara habitual de la placa. El neto real sale con la tara de salida.</p>}
          {plat && !rechaza && siloElegido && noEntra(siloElegido) && (
            <label className="rp-resumen-alerta casilla">
              <input type="checkbox" name="confirmar_alertas" checked={confirmaSilo} onChange={(e) => setConfirmaSilo(e.target.checked)} />
              {` El neto no cabe en ${siloElegido.codigo}: confirmo que se descarga igual.`}
            </label>
          )}
          {(() => {
            const topes = rubrosVista.filter((r) => !esRubroFijo(r.rubro)).map((r) => sobreTope(r, num(med[r.rubro] ?? ''))).filter(Boolean);
            return topes.length > 0 && <div className="rp-resumen-alerta" role="status">{topes.join(' · ')}: rechazar o negociar con el proveedor.</div>;
          })()}
          {(sobreTopeH || sobreTopeI) && (
            <div className="rp-resumen-alerta" role="status">
              {sobreTopeH ? `Humedad sobre el tope de ${n1(tabla!.humedadTope!)} %` : ''}{sobreTopeH && sobreTopeI ? ' · ' : ''}
              {sobreTopeI ? `Impurezas sobre el tope de ${n1(tabla!.impurezasTope!)} %` : ''}: rechazar o negociar con el proveedor.
            </div>
          )}
          {pr && soya && !evaluaCalidad && !castigos.length && (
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
              <small>Cargue su análisis: sin él no se puede liberar. Si no sirve, recházelo con motivo.</small>
            </div>
          )}
          {faltanTodo.length > 0 && (
            <div className="rp-faltan" role="status">
              <strong>{soya ? (rechaza ? 'Para registrar el rechazo falta:' : evaluaCalidad ? 'Para guardar falta:' : 'Para autorizar la descarga falta:') : 'Para guardar falta:'}</strong>
              <small>{faltanTodo.join(', ').replace(/^./, (c) => c.toUpperCase())}.</small>
            </div>
          )}
          <div className="rp-resumen-botones">
            <button className={`boton ${rechaza ? 'peligro' : ''}`}
              disabled={pendiente || vacioProductos || (!rechaza && !!pr && silosValidos.length === 0) || enPlanta || !!malaPlaca || !!guiaEn || !!ticketEn || !!errorHora || ((soya || plat) && faltanTodo.length > 0)}>
              {pendiente ? 'Guardando…' : plat && !rechaza ? 'Registrar y cerrar' : !soya || evaluaCalidad ? 'Guardar entrada' : rechaza ? 'Registrar rechazo' : 'Autorizar descarga'}</button>
            <Link href="/produccion/recepciones" className="boton-cancelar">Cancelar</Link>
            <small className="rp-ayuda rp-centro">{rechaza ? (plat ? 'La entrega no se descarga. No crea lote ni inventario.' : 'El camión sale sin descargar. No crea lote ni inventario.')
              : plat ? 'Las pesadas ya dan el neto: se crea el lote al registrar.' : evaluaCalidad ? 'El camión queda en planta a la espera de Calidad.' : 'El camión pasa a «Camiones en planta» para descargar y pesar la tara.'}</small>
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
