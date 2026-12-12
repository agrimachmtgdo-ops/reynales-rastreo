import type { Metadata } from 'next';
import { createClient } from '@supabase/supabase-js';
import { ErrorConsulta } from '@/lib/errores';
import { ETIQUETA_ETAPA, nombreZonaHoraria, type Etapa } from '@reynales/shared';
import DocumentosCliente from '@/componentes/DocumentosCliente';
import MapaSeguimiento from '@/componentes/MapaSeguimiento';
import RefrescoPeriodico from '@/componentes/RefrescoPeriodico';
import EtapasCliente, { fechaHoraCorta } from '@/componentes/EtapasCliente';
import IconoSeguimiento from '@/componentes/IconoSeguimiento';
import { avancePedido, type EnvioAvance } from '@/lib/pedidos';
import { enlaceWhatsApp, haceCuanto } from '@/lib/tipos';
import { ETA_FIJA, FACTOR_CARRETERA, fronteraPendiente, rangoEta, type ParametrosEta } from '@reynales/shared';
import { LogoEmpresa, NombreEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';

export const dynamic = 'force-dynamic';

export async function generateMetadata(): Promise<Metadata> {
  return {
    title: tituloPagina(await empresaPublica(), 'Seguimiento de su carga'),
    robots: { index: false, follow: false },
    referrer: 'strict-origin-when-cross-origin',
  };
}

interface CamionPublico {
  nombre: string;
  etapa: Etapa;
  toneladas: number | null;
  parado: boolean;
  /** Carga detenida a la espera de continuar el viaje (sin hora estimada). */
  espera?: boolean;
  lat: number | null;
  lon: number | null;
  zona: string | null;
  hora_posicion: string | null;
  km_al_destino: number | null;
  entregado_en: string | null;
}

interface Seguimiento {
  codigo: string;
  etapa: Etapa;
  cliente: string | null;
  origen: string;
  destino: string;
  destino_pais: string;
  destino_lat: number;
  destino_lon: number;
  zona_horaria: string;
  factura: string | null;
  guia: string | null;
  dex: string | null;
  tipo_carga: string | null;
  tonelaje_objetivo: number | null;
  /** Total pesado en fábrica (no cambia aunque la carga pase a otros camiones). */
  toneladas_fabrica?: number | null;
  telefono_contacto: string | null;
  retraso_min: number;
  camiones: CamionPublico[];
  hitos: { etapa: Etapa; hora: string }[];
  consultado_en: string;
}

/** Datos del pedido del cliente (null si la misión no viene de un pedido). */
interface PedidoPublico {
  pedido: string;
  orden_compra: string | null;
  envio_numero: number;
  envios_total: number;
  envio_toneladas: number;
  entrega_comprometida: string | null;
  hito: 'carga' | 'entrega';
  pedido_toneladas: number;
  pedido_entregadas: number;
  /** Envíos del pedido con sus camiones (desde 20270204000100); sin ellos se usa solo este envío. */
  envios?: EnvioAvance[];
}

/** «Paso fronterizo Desaguadero (Desaguadero)» → «Paso fronterizo Desaguadero»: no repite la ciudad. */
function sinCiudadRepetida(lugar: string): string {
  const m = lugar.match(/^(.*) \((.*)\)$/);
  const [, nombre = '', ciudad = ''] = m ?? [];
  return m && nombre.toLowerCase().includes(ciudad.toLowerCase()) ? nombre : lugar;
}
const toneladas = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t`;

// Con datos más viejos que esto no se estima la llegada.
const MAX_HORAS_SIN_DATOS = 2;

/**
 * Rango estimado de llegada (o null si no hay datos recientes). Usa la velocidad real de los
 * viajes anteriores a este destino y la espera habitual en frontera (entrega 6).
 */
function rangoLlegada(c: CamionPublico, eta: ParametrosEta, pais: string) {
  if (c.km_al_destino === null || !c.hora_posicion) return null;
  if (Date.now() - new Date(c.hora_posicion).getTime() > MAX_HORAS_SIN_DATOS * 3600_000) return null;
  return rangoEta(c.km_al_destino * FACTOR_CARRETERA, c.hora_posicion, eta, fronteraPendiente(pais, c.etapa));
}

/** Qué documentos hay para el cliente (los documentos en sí se piden con PIN). */
interface ResumenDocumentos {
  pin: boolean;
  bloqueado_hasta: string | null;
  documentos: number;
  entregas: number;
  presentacion: string | null;
}

async function consultar(token: string): Promise<{ s: Seguimiento; pedido: PedidoPublico | null; docs: ResumenDocumentos | null; eta: ParametrosEta } | null> {
  // Cliente anónimo sin sesión ni cookies: solo puede llamar a las consultas públicas.
  const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const [{ data, error }, ped, res, eta] = await Promise.all([
    supabase.rpc('seguimiento_publico', { p_token: token }),
    // Si una función aún no existe en la base (migración pendiente), la página sigue sin esos datos.
    supabase.rpc('seguimiento_pedido_publico', { p_token: token }),
    supabase.rpc('seguimiento_documentos_resumen', { p_token: token }),
    supabase.rpc('seguimiento_eta_publico', { p_token: token }),
  ]);
  // Un fallo de la consulta (corte, servidor) no es «enlace vencido»: se muestra la pantalla de error con «Reintentar».
  if (error) throw new ErrorConsulta('el seguimiento', error);
  if (!data) return null;
  return {
    s: data as Seguimiento,
    pedido: ped.error ? null : ((ped.data as PedidoPublico | null) ?? null),
    docs: res.error ? null : ((res.data as ResumenDocumentos | null) ?? null),
    eta: (!eta.error && (eta.data as ParametrosEta | null)) || ETA_FIJA,
  };
}

/** «jue 3 dic» en la zona del destino. */
function diaCorto(iso: string, zona: string): string {
  return new Intl.DateTimeFormat('es-BO', { weekday: 'short', day: 'numeric', month: 'short', timeZone: zona })
    .format(new Date(iso)).replace(/\./g, '').replace(',', '');
}
const horaCorta = (iso: string, zona: string) =>
  new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: zona }).format(new Date(iso));
/** Fecha calendario (AAAA-MM-DD) de un instante en la zona dada. */
const diaIso = (iso: string, zona: string) =>
  new Intl.DateTimeFormat('en-CA', { year: 'numeric', month: '2-digit', day: '2-digit', timeZone: zona }).format(new Date(iso));
/** 2026-12-04 → «vie 4 dic 2026» (la fecha comprometida no tiene hora). */
function fechaCompromiso(fecha: string): string {
  const d = new Date(`${fecha.slice(0, 10)}T12:00:00Z`);
  return new Intl.DateTimeFormat('es-BO', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })
    .format(d).replace(/\./g, '').replace(/,/g, '').replace(/ de /g, ' ');
}
/** Redondea un rango a la media hora (el inicio hacia abajo y el fin hacia arriba): una estimación no lleva minutos exactos. */
function redondear(r: { desde: string; hasta: string }): { desde: string; hasta: string } {
  const media = 30 * 60_000;
  return {
    desde: new Date(Math.floor(new Date(r.desde).getTime() / media) * media).toISOString(),
    hasta: new Date(Math.ceil(new Date(r.hasta).getTime() / media) * media).toISOString(),
  };
}
const diaMes = (iso: string, zona: string) =>
  new Intl.DateTimeFormat('es-BO', { day: 'numeric', month: 'short', timeZone: zona }).format(new Date(iso)).replace(/\./g, '');
const diaSemana = (iso: string, zona: string) =>
  new Intl.DateTimeFormat('es-BO', { weekday: 'short', timeZone: zona }).format(new Date(iso)).replace(/\./g, '');
/** Rango de llegada legible: «jue 3 dic» + «entre 14:00 y 18:00», o «2 al 3 dic» + «entre mié 14:00 y jue 02:00». */
function textoRango(r: { desde: string; hasta: string }, zona: string): { dia: string; horas: string; corto: string } {
  const { desde, hasta } = redondear(r);
  if (diaIso(desde, zona) === diaIso(hasta, zona)) {
    return { dia: diaCorto(desde, zona), horas: `entre ${horaCorta(desde, zona)} y ${horaCorta(hasta, zona)}`,
      corto: `${mayuscula(diaCorto(desde, zona))}, ${horaCorta(desde, zona)}–${horaCorta(hasta, zona)}` };
  }
  const mismoMes = diaIso(desde, zona).slice(0, 7) === diaIso(hasta, zona).slice(0, 7);
  const inicio = mismoMes ? diaMes(desde, zona).split(' ')[0] : diaMes(desde, zona);
  return { dia: `${inicio} al ${diaMes(hasta, zona)}`,
    horas: `entre ${diaSemana(desde, zona)} ${horaCorta(desde, zona)} y ${diaSemana(hasta, zona)} ${horaCorta(hasta, zona)}`,
    corto: `${mayuscula(diaCorto(desde, zona))} ${horaCorta(desde, zona)} a ${diaSemana(hasta, zona)} ${horaCorta(hasta, zona)}` };
}
/** Primera letra en mayúscula («jue 3 dic» → «Jue 3 dic»). */
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);

function Encabezado({ whatsapp, actualizado }: { whatsapp?: string | null; actualizado?: string }) {
  return (
    <header className="cabecera-sgc">
      <div className="cabecera-sgc-interior">
        <div className="marca-cabecera-sgc">
          <LogoEmpresa />
          <span className="separador-sgc" aria-hidden="true" />
          <span className="titulo-cabecera-sgc">
            <strong>Seguimiento de envío</strong>
            <span>Portal de clientes</span>
          </span>
        </div>
        <div className="acciones-cabecera-sgc">
          {actualizado && <span className="pildora-actualizado"><span className="punto-vivo" aria-hidden="true" />Actualizado {actualizado}</span>}
          {whatsapp && (
            <a className="boton boton-whatsapp-sgc" href={whatsapp} target="_blank" rel="noreferrer">
              <IconoSeguimiento nombre="mensaje" />Escribir al coordinador
            </a>
          )}
        </div>
      </div>
    </header>
  );
}

export default async function PaginaSeguimiento({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const r = await consultar(token);

  if (!r) {
    return (
      <div className="sgc">
        <Encabezado />
        <main className="contenido-sgc">
          <section className="tarjeta-sgc">
            <h1>Este enlace ya no está disponible</h1>
            <p className="ayuda">
              El seguimiento termina 48 horas después de la entrega, o cuando <NombreEmpresa /> anula el enlace.
              Si necesita información sobre su envío, comuníquese con su contacto en <NombreEmpresa />.
            </p>
          </section>
        </main>
      </div>
    );
  }

  const { s, pedido, docs } = r;
  const zona = s.zona_horaria;
  const nombreZona = nombreZonaHoraria(zona);
  const horas: Partial<Record<Etapa, string>> = {};
  for (const h of s.hitos) horas[h.etapa] = h.hora;
  const entregados = s.camiones.filter((c) => c.etapa === 'entregado').length;
  const todosEntregados = s.camiones.length > 0 && entregados === s.camiones.length;
  // El envío se entrega cuando llega el ÚLTIMO camión (el hito guarda el primero).
  if (s.etapa === 'entregado' && todosEntregados) {
    const ultima = s.camiones.map((c) => c.entregado_en).filter((x): x is string => !!x).sort().at(-1);
    if (ultima) horas.entregado = ultima;
  }
  const parcial = s.etapa !== 'entregado' && entregados > 0;
  const enViaje = (e: Etapa) => e === 'cargado' || e === 'en_ruta' || e === 'en_frontera' || e === 'cruzo_frontera';
  const conMapa = s.camiones.some((c) => enViaje(c.etapa));
  const totalTn = s.toneladas_fabrica ?? s.camiones.reduce((t, c) => t + (c.toneladas ?? 0), 0);
  const whatsapp = enlaceWhatsApp(
    s.telefono_contacto,
    `Hola, le escribo por el envío ${s.codigo}${pedido?.orden_compra ? ` (orden de compra ${pedido.orden_compra})` : ''}${s.cliente ? ` de ${s.cliente}` : ''}.`,
  );

  // Llegada estimada de cada camión en viaje; la del envío es la del último en llegar.
  const rangos = new Map<number, ReturnType<typeof rangoLlegada>>();
  s.camiones.forEach((c, i) => rangos.set(i, enViaje(c.etapa) && !c.espera ? rangoLlegada(c, r.eta, s.destino_pais) : null));
  const pendientes = s.camiones.map((c, i) => ({ c, i })).filter(({ c }) => enViaje(c.etapa));
  const rangosPendientes = pendientes.map(({ i }) => rangos.get(i));
  const etaEnvio = pendientes.length > 0 && rangosPendientes.every(Boolean)
    ? rangosPendientes.reduce((a, b) => (new Date(b!.hasta) > new Date(a!.hasta) ? b : a))!
    : null;
  const kmFaltan = pendientes.map(({ c }) => c.km_al_destino).filter((k): k is number => k !== null);
  const kmEnvio = kmFaltan.length ? Math.round(Math.max(...kmFaltan) * FACTOR_CARRETERA) : null;

  // Compromiso: solo se compara la llegada si el compromiso es de entrega (no de carga en fábrica).
  const compromiso = pedido?.entrega_comprometida ?? null;
  const estadoCompromiso: 'a_tiempo' | 'en_riesgo' | null =
    compromiso && pedido?.hito === 'entrega' && etaEnvio && s.etapa !== 'entregado'
      ? diaIso(etaEnvio.hasta, zona) <= compromiso.slice(0, 10) ? 'a_tiempo' : 'en_riesgo'
      : null;

  // Avance del pedido completo (todos sus envíos), con el mismo cálculo que el panel.
  const enCamino = s.camiones.filter((c) => enViaje(c.etapa)).reduce((t, c) => t + (c.toneladas ?? 0), 0);
  const pedTotal = Number(pedido?.pedido_toneladas ?? 0);
  const avance = pedido?.envios?.length ? avancePedido(pedTotal, pedido.envios) : null;
  const pedEntregado = avance ? avance.entregado : Math.min(Number(pedido?.pedido_entregadas ?? 0), pedTotal);
  const pedCamino = avance ? avance.enCamino : Math.min(enCamino, Math.max(0, pedTotal - pedEntregado));
  const pedFalta = Math.max(0, pedTotal - pedEntregado - pedCamino);
  const caminoEsteEnvio = avance?.porEnvio.find((e) => e.numero === pedido?.envio_numero)?.enCamino ?? null;
  const variosEnvios = (pedido?.envios_total ?? 1) > 1;
  const pct = (n: number) => (pedTotal > 0 ? Math.min(100, (n / pedTotal) * 100) : 0);

  const titulo = pedido ? (pedido.orden_compra ? `Orden de compra ${pedido.orden_compra}` : `Pedido ${pedido.pedido}`) : `Envío ${s.codigo}`;
  const estadoTexto = parcial ? `Entregado parcialmente (${entregados} de ${s.camiones.length})` : ETIQUETA_ETAPA[s.etapa];
  const llegada = etaEnvio ? textoRango(etaEnvio, zona) : null;
  const programadas = pedido?.envio_toneladas ?? s.tonelaje_objetivo;

  const datos: [string, string][] = [];
  if (s.tipo_carga) datos.push(['Producto', `${s.tipo_carga}${docs?.presentacion ? ` · ${docs.presentacion}` : ''}`]);
  datos.push(['Peso en fábrica', `${totalTn > 0 ? toneladas(totalTn) : 'Por pesar'}${programadas ? ` de ${toneladas(Number(programadas))} programadas` : ''}`]);
  if (s.factura) datos.push(['Factura', s.factura]);
  if (s.guia) datos.push(['Guía de remisión', s.guia]);
  if (s.dex) datos.push(['DEX', s.dex]);

  return (
    <div className="sgc">
      <RefrescoPeriodico segundos={120} />
      <Encabezado whatsapp={whatsapp} actualizado={horaCorta(s.consultado_en, zona)} />

      <main className="contenido-sgc">
        <section className="tarjeta-sgc estado-sgc" aria-labelledby="titulo-envio">
          <div className="titulo-estado-sgc">
            <div>
              {s.cliente && <p className="cliente-sgc">{s.cliente}</p>}
              <h1 id="titulo-envio">{titulo}</h1>
              <p className="referencia-sgc">
                {pedido && <>Envío {pedido.envio_numero} de {pedido.envios_total}{pedido.orden_compra ? ` · Pedido ${pedido.pedido}` : ''} · </>}
                <span className="sin-corte">Ref. {s.codigo}</span>
              </p>
            </div>
            <span className={`estado-pildora-sgc e-${parcial ? 'en_ruta' : s.etapa}`}>
              <IconoSeguimiento nombre={s.etapa === 'entregado' ? 'check' : s.etapa === 'programado' ? 'reloj' : 'camion'} />{estadoTexto}
            </span>
          </div>

          <dl className="franja-sgc">
            <div className="dato-franja-sgc principal">
              {s.etapa === 'entregado' && horas.entregado ? (
                <><dt>Entregado</dt><dd className="valor">{mayuscula(diaCorto(horas.entregado, zona))}</dd><dd className="nota">a las {horaCorta(horas.entregado, zona)}</dd></>
              ) : llegada ? (
                <><dt>Llegada estimada</dt><dd className="valor">{mayuscula(llegada.dia)}</dd><dd className="nota">{llegada.horas}</dd></>
              ) : (
                <><dt>Llegada estimada</dt><dd className="valor">Por calcular</dd>
                  <dd className="nota">{s.etapa === 'programado' ? 'Se calcula cuando el camión sale de fábrica' : 'Se calcula con la próxima ubicación del camión'}</dd></>
              )}
            </div>
            {compromiso && (
              <div className="dato-franja-sgc">
                <dt>{pedido?.hito === 'carga' ? 'Carga comprometida' : 'Entrega comprometida'}</dt>
                <dd className="valor">{mayuscula(fechaCompromiso(compromiso))}</dd>
                {estadoCompromiso === 'a_tiempo' && <dd className="nota ok"><IconoSeguimiento nombre="check" />A tiempo</dd>}
                {estadoCompromiso === 'en_riesgo' && <dd className="nota riesgo"><IconoSeguimiento nombre="alerta" />Podría llegar después</dd>}
              </div>
            )}
            {s.etapa !== 'entregado' && (
              <div className="dato-franja-sgc">
                <dt>Faltan aprox.</dt>
                <dd className="valor">{kmEnvio !== null ? `${kmEnvio.toLocaleString('es-BO')} km` : '—'}</dd>
                <dd className="nota">por carretera</dd>
              </div>
            )}
            <div className="dato-franja-sgc">
              <dt>Carga</dt>
              <dd className="valor">{totalTn > 0 ? toneladas(totalTn) : 'Por pesar'}</dd>
              <dd className="nota">{s.tipo_carga ? `${s.tipo_carga} · ` : ''}{s.camiones.length} {s.camiones.length === 1 ? 'camión' : 'camiones'}</dd>
            </div>
          </dl>

          <div className="ruta-sgc">
            <div className="punto-ruta-sgc">
              <span className="marca-origen-sgc" aria-hidden="true" />
              <span><small>Origen</small>{sinCiudadRepetida(s.origen)}</span>
            </div>
            <span className="linea-ruta-sgc" aria-hidden="true" />
            <div className="punto-ruta-sgc">
              <IconoSeguimiento nombre="destino" className="marca-destino-sgc" />
              <span><small>Destino</small>{sinCiudadRepetida(s.destino)}</span>
            </div>
          </div>

          <EtapasCliente etapa={s.etapa} destinoPais={s.destino_pais} horas={horas} zona={zona}
            llegadaEstimada={etaEnvio ? diaCorto(etaEnvio.hasta, zona).replace(/^\S+ /, '') : null} />
        </section>

        <div className="columnas-sgc">
          <div className="columna-principal-sgc">
            {conMapa && (
              <section className="tarjeta-sgc" aria-labelledby="titulo-mapa">
                <div className="cabeza-tarjeta-sgc">
                  <h2 id="titulo-mapa">Dónde está su carga</h2>
                  <span className="pildora-gris-sgc"><IconoSeguimiento nombre="escudo" />Ubicación aproximada · {s.retraso_min} min de retraso</span>
                </div>
                <MapaSeguimiento
                  camiones={s.camiones.map((c) => ({ nombre: c.nombre, etapa: c.etapa, parado: c.parado, lat: c.lat, lon: c.lon }))}
                  destino={{ lat: s.destino_lat, lon: s.destino_lon, nombre: s.destino }}
                />
                <ul className="leyenda-sgc" aria-label="Leyenda del mapa">
                  <li><span className="punto-leyenda carga" />Su carga</li>
                  {s.camiones.some((c) => c.parado && c.lat !== null) && <li><span className="punto-leyenda zona" />Detenido (zona aproximada)</li>}
                  <li><span className="punto-leyenda destino" />Destino</li>
                </ul>
                <p className="ayuda">
                  Por seguridad de la carga, la posición se muestra con {s.retraso_min} minutos de retraso
                  {s.camiones.some((c) => c.parado && c.lat !== null) ? ' y, si el camión está detenido, solo la zona donde se encuentra.' : '.'}
                </p>
              </section>
            )}

            <section className="tarjeta-sgc" aria-labelledby="titulo-camiones">
              <div className="cabeza-tarjeta-sgc">
                <h2 id="titulo-camiones">{s.camiones.length === 1 ? 'Camión de este envío' : 'Camiones de este envío'}</h2>
                <span className="resumen-sgc">
                  {[pendientes.length > 0 && `${pendientes.length} en viaje`, entregados > 0 && `${entregados} ${entregados === 1 ? 'entregado' : 'entregados'}`,
                    s.camiones.length - pendientes.length - entregados > 0 && `${s.camiones.length - pendientes.length - entregados} por salir`]
                    .filter(Boolean).join(' · ')}
                </span>
              </div>
              <ul className="camiones-sgc">
                {s.camiones.map((c, i) => {
                  const rango = rangos.get(i);
                  const situacion = c.etapa === 'programado' ? 'Aún no inicia el viaje'
                    : c.etapa === 'entregado' ? c.entregado_en ? `Entregado el ${fechaHoraCorta(c.entregado_en, zona)}` : 'Entregado'
                    : c.espera ? 'La carga continuará su viaje en breve'
                    : c.parado ? `Detenido${c.zona ? ` ${c.zona}` : ''}`
                    : c.hora_posicion ? `En movimiento · ${haceCuanto(c.hora_posicion)}` : 'Sin ubicación todavía';
                  return (
                    <li key={`${c.nombre}-${i}`}>
                      <span className={`icono-camion-sgc e-${c.etapa}`}><IconoSeguimiento nombre={c.etapa === 'entregado' ? 'check' : 'camion'} /></span>
                      <div className="datos-camion-sgc">
                        <div className="fila-nombre-sgc">
                          <strong>{c.nombre}</strong>
                          <span className={`estado-mini-sgc e-${c.etapa}`}>{ETIQUETA_ETAPA[c.etapa]}</span>
                        </div>
                        <span>{c.toneladas !== null ? `${toneladas(c.toneladas)} cargadas · ` : ''}{situacion}</span>
                        {enViaje(c.etapa) && !c.espera && !rango && (
                          <span className="aviso-senal-sgc">
                            {c.hora_posicion
                              ? `Pasa por una zona sin cobertura; última actualización ${haceCuanto(c.hora_posicion)}. Se actualizará al recuperar señal.`
                              : 'Todavía no hay ubicación disponible para este camión.'}
                          </span>
                        )}
                      </div>
                      {rango && (
                        <div className="llegada-camion-sgc">
                          <small>Llegada estimada</small>
                          <strong>{textoRango(rango, zona).corto}</strong>
                          {c.km_al_destino !== null && <span>a ~{Math.round(c.km_al_destino * FACTOR_CARRETERA).toLocaleString('es-BO')} km del destino</span>}
                          {!rango.conFrontera && <span>sin contar la espera en frontera</span>}
                        </div>
                      )}
                    </li>
                  );
                })}
              </ul>
            </section>
          </div>

          <aside className="columna-lateral-sgc">
            {pedido && pedTotal > 0 && (
              <section className="tarjeta-sgc" aria-labelledby="titulo-pedido">
                <h2 id="titulo-pedido">Avance de su pedido</h2>
                <div className="cifra-pedido-sgc">
                  <strong>{toneladas(pedEntregado).replace(' t', '')} de {toneladas(pedTotal)}</strong>
                  <span>{Math.round(pct(pedEntregado))} % entregado</span>
                </div>
                <div className="barra-pedido-sgc" role="img"
                  aria-label={`${toneladas(pedEntregado)} entregadas, ${toneladas(pedCamino)} en camino y ${toneladas(pedFalta)} por despachar, de ${toneladas(pedTotal)}`}>
                  <span className="entregado" style={{ width: `${pct(pedEntregado)}%` }} />
                  <span className="camino" style={{ width: `${pct(pedCamino)}%` }} />
                </div>
                <dl className="partes-pedido-sgc">
                  <div><dt><span className="punto-leyenda entregado" />Entregado</dt><dd>{toneladas(pedEntregado)}</dd></div>
                  <div><dt><span className="punto-leyenda camino" />{avance ? 'En camino' : 'En camino (este envío)'}</dt><dd>{toneladas(pedCamino)}</dd></div>
                  {avance && variosEnvios && caminoEsteEnvio != null && caminoEsteEnvio > 0 && caminoEsteEnvio < pedCamino && (
                    <div className="detalle-envio-sgc"><dt>de este envío</dt><dd>{toneladas(caminoEsteEnvio)}</dd></div>
                  )}
                  <div><dt><span className="punto-leyenda falta" />Por despachar</dt><dd>{toneladas(pedFalta)}</dd></div>
                </dl>
              </section>
            )}

            <section className="tarjeta-sgc" aria-labelledby="titulo-datos">
              <h2 id="titulo-datos">Datos del envío</h2>
              <dl className="datos-sgc">
                {datos.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
              </dl>
            </section>

            {docs && (
              <DocumentosCliente token={token} hayPin={docs.pin} cantidad={docs.documentos} entregas={docs.entregas} cliente={s.cliente} zona={zona} />
            )}

            <section className="tarjeta-sgc contacto-sgc" aria-labelledby="titulo-contacto">
              <h2 id="titulo-contacto">¿Tiene una consulta?</h2>
              {whatsapp ? (
                <>
                  <p className="ayuda">Escriba al coordinador de su envío; el mensaje ya incluye la referencia.</p>
                  <a className="boton secundario boton-contacto-sgc" href={whatsapp} target="_blank" rel="noreferrer">
                    <IconoSeguimiento nombre="mensaje" />Escribir por WhatsApp
                  </a>
                </>
              ) : (
                <p className="ayuda">Comuníquese con su contacto en <NombreEmpresa />.</p>
              )}
            </section>
          </aside>
        </div>

        <footer className="pie-sgc">
          <span>Todas las horas están en {nombreZona} · Esta página se actualiza sola cada 2 minutos</span>
          <span><NombreEmpresa /></span>
        </footer>
      </main>

      {/* En celular el contacto queda siempre a mano, abajo de la pantalla. */}
      {whatsapp && (
        <div className="barra-whatsapp-sgc">
          <a className="boton" href={whatsapp} target="_blank" rel="noreferrer"><IconoSeguimiento nombre="mensaje" />Escribir al coordinador</a>
        </div>
      )}
    </div>
  );
}
