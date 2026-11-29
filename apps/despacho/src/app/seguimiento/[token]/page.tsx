import type { Metadata } from 'next';
import { createClient } from '@supabase/supabase-js';
import { ETIQUETA_ETAPA, esInternacional, nombreZonaHoraria, type Etapa } from '@reynales/shared';
import BarraEtapas from '@/componentes/BarraEtapas';
import DocumentosCliente from '@/componentes/DocumentosCliente';
import MapaSeguimiento from '@/componentes/MapaSeguimiento';
import RefrescoPeriodico from '@/componentes/RefrescoPeriodico';
import { enlaceWhatsApp, FACTOR_CARRETERA, formatoHora, haceCuanto } from '@/lib/tipos';

export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Seguimiento de su carga · Industrias Reynales',
  robots: { index: false, follow: false },
  referrer: 'strict-origin-when-cross-origin',
};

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
}

/** «Paso fronterizo Desaguadero (Desaguadero)» → «Paso fronterizo Desaguadero»: no repite la ciudad. */
function sinCiudadRepetida(lugar: string): string {
  const m = lugar.match(/^(.*) \((.*)\)$/);
  const [, nombre = '', ciudad = ''] = m ?? [];
  return m && nombre.toLowerCase().includes(ciudad.toLowerCase()) ? nombre : lugar;
}
const toneladas = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t`;
/** 2026-11-30 → 30/11/2026 */
const fechaCorta = (iso: string) => iso.slice(0, 10).split('-').reverse().join('/');

// Rango de llegada: velocidad promedio optimista y prudente de un camión cargado (km/h).
const VELOCIDAD_RAPIDA = 55;
const VELOCIDAD_LENTA = 35;
// Con datos más viejos que esto no se estima la llegada.
const MAX_HORAS_SIN_DATOS = 2;

/** Rango estimado de llegada (o null si no hay datos recientes). */
function rangoLlegada(c: CamionPublico): { desde: string; hasta: string } | null {
  if (c.km_al_destino === null || !c.hora_posicion) return null;
  const base = new Date(c.hora_posicion).getTime();
  if (Date.now() - base > MAX_HORAS_SIN_DATOS * 3600_000) return null;
  const km = c.km_al_destino * FACTOR_CARRETERA;
  return {
    desde: new Date(base + (km / VELOCIDAD_RAPIDA) * 3600_000).toISOString(),
    hasta: new Date(base + (km / VELOCIDAD_LENTA) * 3600_000).toISOString(),
  };
}

/** Qué documentos hay para el cliente (los documentos en sí se piden con PIN). */
interface ResumenDocumentos {
  pin: boolean;
  bloqueado_hasta: string | null;
  documentos: number;
  entregas: number;
  presentacion: string | null;
}

async function consultar(token: string): Promise<{ s: Seguimiento; pedido: PedidoPublico | null; docs: ResumenDocumentos | null } | null> {
  // Cliente anónimo sin sesión ni cookies: solo puede llamar a las consultas públicas.
  const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const [{ data, error }, ped, res] = await Promise.all([
    supabase.rpc('seguimiento_publico', { p_token: token }),
    // Si una función aún no existe en la base (migración pendiente), la página sigue sin esos datos.
    supabase.rpc('seguimiento_pedido_publico', { p_token: token }),
    supabase.rpc('seguimiento_documentos_resumen', { p_token: token }),
  ]);
  if (error || !data) return null;
  return {
    s: data as Seguimiento,
    pedido: ped.error ? null : ((ped.data as PedidoPublico | null) ?? null),
    docs: res.error ? null : ((res.data as ResumenDocumentos | null) ?? null),
  };
}

function Encabezado() {
  return (
    <header className="seg-encabezado">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo.png" alt="Industrias Reynales" />
      <span>Seguimiento de su carga</span>
    </header>
  );
}

export default async function PaginaSeguimiento({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const r = await consultar(token);

  if (!r) {
    return (
      <main className="seg-pagina">
        <Encabezado />
        <section className="tarjeta">
          <h1>Este enlace ya no está disponible</h1>
          <p>
            El seguimiento termina 48 horas después de la entrega, o cuando Industrias Reynales anula el enlace.
            Si necesita información sobre su envío, comuníquese con su contacto en Industrias Reynales.
          </p>
        </section>
      </main>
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

  return (
    <main className="seg-pagina">
      <RefrescoPeriodico segundos={120} />
      <Encabezado />

      <section className="tarjeta">
        {s.cliente && <p className="seg-cliente">{s.cliente}</p>}
        <div className="seg-titulo">
          <h1>
            {pedido ? (pedido.orden_compra ? `Orden de compra ${pedido.orden_compra}` : `Pedido ${pedido.pedido}`) : `Envío ${s.codigo}`}
          </h1>
          <span className={`etiqueta ${parcial ? 'en_ruta' : s.etapa}`}>
            {parcial ? `Entregado parcialmente (${entregados} de ${s.camiones.length})` : ETIQUETA_ETAPA[s.etapa]}
          </span>
        </div>
        <p className="seg-referencia">
          {pedido && <>Envío {pedido.envio_numero} de {pedido.envios_total}{pedido.orden_compra ? ` · Pedido ${pedido.pedido}` : ''} · </>}
          <span className="sin-corte">Ref. {s.codigo}</span>
        </p>
        <p className="seg-ruta">{sinCiudadRepetida(s.origen)} → {sinCiudadRepetida(s.destino)}</p>
        {pedido?.entrega_comprometida && (
          <p className="seg-compromiso">
            {pedido.hito === 'carga' ? 'Carga comprometida' : 'Entrega comprometida'}: <strong>{fechaCorta(pedido.entrega_comprometida)}</strong>
          </p>
        )}
        <BarraEtapas etapa={s.etapa} destinoPais={s.destino_pais} horas={horas} zona={zona} />
        <p className="seg-zona">Todas las horas están en {nombreZona}.</p>
        <dl className="seg-datos">
          {s.tipo_carga && <><dt>Carga</dt><dd>{s.tipo_carga}{docs?.presentacion ? ` · ${docs.presentacion}` : ''}</dd></>}
          <dt>Este envío</dt>
          <dd>
            {totalTn > 0 ? `${toneladas(totalTn)} cargadas en fábrica` : 'Por pesar en fábrica'}
            {' · '}{s.camiones.length} {s.camiones.length === 1 ? 'camión' : 'camiones'}
            {(pedido?.envio_toneladas ?? s.tonelaje_objetivo) ? <span className="seg-nota"> (programadas {toneladas(Number(pedido?.envio_toneladas ?? s.tonelaje_objetivo))})</span> : null}
          </dd>
          {pedido && pedido.pedido_toneladas > 0 && (
            <>
              <dt>Su pedido</dt>
              <dd>
                {toneladas(pedido.pedido_entregadas)} de {toneladas(pedido.pedido_toneladas)} entregadas
                {' '}({Math.min(100, Math.round((pedido.pedido_entregadas / pedido.pedido_toneladas) * 100))} %)
                <span className="seg-progreso" role="img"
                  aria-label={`${Math.min(100, Math.round((pedido.pedido_entregadas / pedido.pedido_toneladas) * 100))} % del pedido entregado`}>
                  <span style={{ width: `${Math.min(100, (pedido.pedido_entregadas / pedido.pedido_toneladas) * 100)}%` }} />
                </span>
              </dd>
            </>
          )}
          {s.factura && <><dt>Factura</dt><dd>{s.factura}</dd></>}
          {s.guia && <><dt>Guía</dt><dd>{s.guia}</dd></>}
          {s.dex && <><dt>DEX</dt><dd>{s.dex}</dd></>}
        </dl>
      </section>

      {conMapa && (
        <section className="tarjeta">
          <h2>Dónde está su carga</h2>
          <p className="ayuda">
            Ubicación aproximada, con {s.retraso_min} minutos de retraso por seguridad de la carga.
            {s.camiones.some((c) => c.parado && c.lat !== null) && ' Si un camión está detenido, se muestra solo la zona donde se encuentra.'}
          </p>
          <MapaSeguimiento
            camiones={s.camiones.map((c) => ({ nombre: c.nombre, etapa: c.etapa, parado: c.parado, lat: c.lat, lon: c.lon }))}
            destino={{ lat: s.destino_lat, lon: s.destino_lon, nombre: s.destino }}
          />
        </section>
      )}

      <section className="tarjeta">
        <h2>Camiones</h2>
        <ul className="seg-camiones">
          {s.camiones.map((c, i) => {
            const rango = enViaje(c.etapa) && !c.espera ? rangoLlegada(c) : null;
            return (
              <li key={`${c.nombre}-${i}`}>
                <div className="seg-titulo">
                  <strong>{c.nombre}</strong>
                  <span className={`etiqueta ${c.etapa}`}>{ETIQUETA_ETAPA[c.etapa]}</span>
                </div>
                {c.toneladas !== null && <div>{toneladas(c.toneladas)} cargadas</div>}
                {c.etapa === 'programado' && <div>Aún no inicia el viaje.</div>}
                {c.etapa === 'entregado' && <div>Entregado el {formatoHora(c.entregado_en, zona)}</div>}
                {enViaje(c.etapa) && (
                  <>
                    {c.parado && c.zona && <div>Detenido {c.zona}.</div>}
                    {c.km_al_destino !== null && <div>A unos {Math.round(c.km_al_destino * FACTOR_CARRETERA)} km del destino por carretera (aprox.).</div>}
                    {c.espera ? (
                      <div>La carga continuará su viaje en breve. La hora de llegada se mostrará cuando el camión reanude la marcha.</div>
                    ) : rango ? (
                      <div>
                        Llegada estimada: <strong>entre {formatoHora(rango.desde, zona)} y {formatoHora(rango.hasta, zona)}</strong>
                        {esInternacional(s.destino_pais) && (c.etapa === 'cargado' || c.etapa === 'en_ruta' || c.etapa === 'en_frontera') && ' (sin contar la espera en frontera)'}
                      </div>
                    ) : (
                      <div className="ayuda" style={{ margin: 0 }}>
                        {c.hora_posicion
                          ? `El camión pasa por una zona sin cobertura; última actualización ${haceCuanto(c.hora_posicion)}. La información se actualizará cuando recupere señal.`
                          : 'Todavía no hay ubicación disponible para este camión.'}
                      </div>
                    )}
                  </>
                )}
              </li>
            );
          })}
        </ul>
      </section>

      {docs && (
        <DocumentosCliente token={token} hayPin={docs.pin} cantidad={docs.documentos} entregas={docs.entregas} cliente={s.cliente} zona={zona} />
      )}

      <section className="tarjeta seg-contacto">
        {whatsapp ? (
          <a className="boton" href={whatsapp} target="_blank" rel="noreferrer">Escribir al coordinador por WhatsApp</a>
        ) : (
          <p>Para consultas, comuníquese con su contacto en Industrias Reynales.</p>
        )}
        <p className="ayuda">
          Actualizado: {formatoHora(s.consultado_en, zona)} ({nombreZona}). Esta página se actualiza sola cada 2 minutos.
        </p>
      </section>

      {/* En celular el contacto queda siempre a mano, abajo de la pantalla. */}
      {whatsapp && (
        <div className="seg-barra-whatsapp">
          <a className="boton" href={whatsapp} target="_blank" rel="noreferrer">Escribir por WhatsApp</a>
        </div>
      )}
    </main>
  );
}
