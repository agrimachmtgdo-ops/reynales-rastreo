import AvisoLectura from '@/componentes/AvisoLectura';
import ChipPagoPedido, { leerPagosPedidos } from '@/componentes/ChipPagoPedido';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { estadoCarga, type EstadoCarga } from '@/lib/inspeccion';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarEsperaAlmacen, fijarInspeccionObligatoria, registrarLlegadaFabrica } from '../acciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { salidasDeFabrica } from '@/lib/salidasServidor';
import { diaBo, ESPERA_AMARILLA_MIN, ESPERA_ROJA_MIN, formatoEspera, horaBo, llegadaEfectiva, minutosEntre } from '@/lib/patio';
import RelojEspera from '@/componentes/RelojEspera';
import { nombrePresentacion, TOLERANCIA_LOTES_PCT } from '@/lib/lotes';
import { TIPO_DOCUMENTO, type ItemExpediente } from '@/lib/documentos';

import TarjetaCamionAlmacen, { type CamionFabrica } from '@/componentes/TarjetaCamionAlmacen';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import { porPrioridad, rangoPrioridad } from '@/lib/pedidos';
import { textoLotes } from '@/lib/porteria';
import { leerAvisosCamion } from '@/lib/porteriaServidor';

export const dynamic = 'force-dynamic';

const ORDEN: EstadoCarga[] = ['rechazado', 'sin_inspeccion', 'liberado', 'cargando', 'cerrada'];

/** Grupos para los contadores y el filtro (camiones en planta). */
const GRUPOS = {
  pendientes: { titulo: 'Por inspeccionar', estados: ['sin_inspeccion', 'rechazado'] as EstadoCarga[] },
  cargando: { titulo: 'Cargando', estados: ['cargando', 'liberado'] as EstadoCarga[] },
  listos: { titulo: 'Listos para salir', estados: ['cerrada'] as EstadoCarga[] },
};
type Grupo = keyof typeof GRUPOS;

type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

type FilaFabrica = CamionFabrica & {
  llegada_fabrica: string | null;
  conductor: { nombre: string; telefono?: string | null } | null;
  solicitud: Uno<{ presentacion: string | null }>;
  mision: CamionFabrica['mision'] & { envio: Uno<{ pedido_id?: string | null; presentacion: string | null; fecha_carga_planificada: string | null }>; producto: Uno<{ nombre: string; presentacion: string | null }> };
};

type Salida = {
  id: string; llegada_fabrica: string | null; toneladas_cargadas: number | null;
  vehiculo: { placa: string } | null;
  mision: { codigo: string; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
};

const SELECT_FABRICA = 'id, mision_id, kg_lotes, toneladas_cargadas, ticket_balanza, peso_bruto_kg, llegada_fabrica, solicitud:solicitudes_camiones(presentacion), mision:misiones(codigo, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre), envio:programa_envios(pedido_id, presentacion, fecha_carga_planificada), producto:productos(nombre, presentacion)), vehiculo:vehiculos(placa), conductor:conductores(nombre, telefono), transportista:transportistas(razon_social)';

/** Hora de presentación del camión (la de su pedido al transportista o la del envío). */
function presentacionDe(c: FilaFabrica): string | null {
  return uno(c.solicitud)?.presentacion ?? uno(c.mision?.envio ?? null)?.presentacion ?? null;
}
/** Día en que se espera el camión (AAAA-MM-DD) o null si no tiene fecha. */
function diaEsperado(c: FilaFabrica): string | null {
  const p = presentacionDe(c);
  return p ? diaBo(p) : uno(c.mision?.envio ?? null)?.fecha_carga_planificada ?? null;
}
const numeroConfig = (filas: { clave: string; valor: unknown }[], clave: string, defecto: number) => {
  const v = Number(filas.find((f) => f.clave === clave)?.valor);
  return Number.isFinite(v) && v > 0 ? v : defecto;
};

/** Almacén (celular): resumen del día, camiones por llegar, en planta (con su reloj) y salidos hoy. */
export default async function PaginaAlmacen({ searchParams }: { searchParams: Promise<{ ver?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const [{ data: permisos }, { data }, { data: config }, sal] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('asignaciones').select(SELECT_FABRICA)
      .eq('etapa', 'programado').eq('tramo', 1).order('creado_en').limit(200),
    supabase.from('configuracion').select('clave, valor').in('clave', ['almacen_espera_amarilla_min', 'almacen_espera_roja_min', 'lotes_tolerancia_pct']),
    salidasDeFabrica(supabase, hoy, hoy),
  ]);
  const amarilla = numeroConfig((config ?? []) as { clave: string; valor: unknown }[], 'almacen_espera_amarilla_min', ESPERA_AMARILLA_MIN);
  const roja = numeroConfig((config ?? []) as { clave: string; valor: unknown }[], 'almacen_espera_roja_min', ESPERA_ROJA_MIN);
  const tolerancia = numeroConfig((config ?? []) as { clave: string; valor: unknown }[], 'lotes_tolerancia_pct', TOLERANCIA_LOTES_PCT);
  const camiones = (data ?? []) as unknown as FilaFabrica[];
  const ids = camiones.map((c) => c.id);
  const idsMision = [...new Set(camiones.map((c) => c.mision_id))];
  const [{ inspecciones, cierres, obligatoria }, { data: lotesData }, expedientes] = await Promise.all([
    cargarInspecciones(supabase, ids),
    ids.length ? supabase.from('cargas_lote').select('asignacion_id, presentacion, unidades, producto:productos(nombre)').in('asignacion_id', ids) : Promise.resolve({ data: [] }),
    Promise.all(idsMision.map(async (m) => {
      const { data: exp, error } = await supabase.rpc('expediente_mision', { p_mision: m });
      return [m, error ? [] : ((exp ?? []) as ItemExpediente[])] as const;
    })),
  ]);
  const expedienteDe = new Map(expedientes);
  type LoteFila = { asignacion_id: string; presentacion: string; unidades: number | null; producto: Uno<{ nombre: string }> };
  const lotes = (lotesData ?? []) as unknown as LoteFila[];
  /** Producto y presentación (de los lotes cargados o, si aún no hay, de la misión) y sacos cargados. */
  const cargaDe = (c: FilaFabrica) => {
    const propios = lotes.filter((l) => l.asignacion_id === c.id);
    const nombres = [...new Set(propios.map((l) => uno(l.producto)?.nombre).filter(Boolean))];
    const presentaciones = [...new Set(propios.map((l) => nombrePresentacion(l.presentacion)))];
    const prodMision = uno(c.mision?.producto ?? null);
    const producto = nombres.length
      ? `${nombres.join(', ')}${presentaciones.length === 1 ? ` · ${presentaciones[0]!.toLowerCase()}` : ''}`
      : prodMision ? `${prodMision.nombre}${prodMision.presentacion ? ` · ${prodMision.presentacion.toLowerCase()}` : ''}` : null;
    const conUnidades = propios.filter((l) => l.presentacion !== 'granel' && l.unidades != null);
    const sacos = conUnidades.length ? conUnidades.reduce((t, l) => t + Number(l.unidades), 0) : null;
    const faltanDocs = (expedienteDe.get(c.mision_id) ?? [])
      .filter((e) => e.momento === 'salida_fabrica' && !e.tiene && (!e.asignacion_id || e.asignacion_id === c.id))
      .map((e) => TIPO_DOCUMENTO[e.documento] ?? e.documento);
    return { producto, sacos, faltanDocs: [...new Set(faltanDocs)], tolerancia };
  };
  const estadoDe = (id: string) => {
    const c = cierres.find((x) => x.id === id);
    return c ? estadoCarga(c, inspecciones.filter((i) => i.asignacion_id === id)) : 'sin_inspeccion';
  };

  // Llegada: la registrada o, si nadie la marcó, la primera inspección o el inicio de carga.
  const llegadaDe = new Map(camiones.map((c) => [c.id, llegadaEfectiva(
    { llegada_fabrica: c.llegada_fabrica, inicio_carga: cierres.find((x) => x.id === c.id)?.inicio_carga ?? null },
    inspecciones.filter((i) => i.asignacion_id === c.id).map((i) => i.realizada_en),
  )]));
  const enPlanta = camiones.filter((c) => llegadaDe.get(c.id));
  const sinLlegar = camiones.filter((c) => !llegadaDe.get(c.id));
  // Prioridad del pedido de cada camión: urgente y alta se cargan primero (aprobado por Ronald el 2026-12-02).
  const pedidoDe = (c: FilaFabrica) => uno(c.mision?.envio ?? null)?.pedido_id ?? null;
  const idsPedido = [...new Set(camiones.map(pedidoDe).filter((x): x is string => !!x))];
  const { data: prioData } = idsPedido.length
    ? await supabase.from('pedidos').select('id, prioridad, prioridad_motivo').in('id', idsPedido)
    : { data: [] };
  const prioridades = new Map(((prioData ?? []) as { id: string; prioridad: string | null; prioridad_motivo: string | null }[])
    .map((x) => [x.id, { prioridad: x.prioridad, motivo: x.prioridad_motivo }]));
  const prioridadDe = (c: FilaFabrica) => { const id = pedidoDe(c); return id ? prioridades.get(id) : undefined; };
  // Cobro del pedido sin montos: semáforo y aviso de anticipado sin pago (Cobranzas K3, aprobado 2026-12-13; no bloquea).
  const pagos = await leerPagosPedidos(supabase, idsPedido);
  const pagoDe = (c: FilaFabrica) => { const id = pedidoDe(c); return id ? pagos.get(id) : undefined; };
  const porLlegarHoy = sinLlegar.filter((c) => { const d = diaEsperado(c); return !d || d <= hoy; })
    .sort(porPrioridad((c) => prioridadDe(c)?.prioridad, (a, b) => (presentacionDe(a) ?? '9').localeCompare(presentacionDe(b) ?? '9')));
  const proximos = sinLlegar.length - porLlegarHoy.length;

  // Camiones que salieron hoy de fábrica.
  const idsSalida = [...sal.salidas.keys()];
  const { data: salData } = idsSalida.length
    ? await supabase.from('asignaciones').select('id, llegada_fabrica, toneladas_cargadas, vehiculo:vehiculos(placa), mision:misiones(codigo, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre))').in('id', idsSalida)
    : { data: [] };
  const salidas = ((salData ?? []) as unknown as Salida[])
    .map((s) => ({ ...s, salida: sal.salidas.get(s.id)! }))
    .sort((a, b) => b.salida.localeCompare(a.salida));
  const avisos = await leerAvisosCamion(supabase, [...new Set([...ids, ...idsSalida])]);
  const toneladasHoy = salidas.reduce((t, s) => t + Number(s.toneladas_cargadas ?? 0), 0);
  const conTiempo = salidas.filter((s) => s.llegada_fabrica && s.llegada_fabrica < s.salida);
  const promedio = conTiempo.length
    ? Math.round(conTiempo.reduce((t, s) => t + minutosEntre(s.llegada_fabrica!, s.salida), 0) / conTiempo.length)
    : null;

  const verSalidas = sp.ver === 'salieron';
  const ver: Grupo | null = sp.ver && sp.ver in GRUPOS ? (sp.ver as Grupo) : null;
  const cuenta = (g: Grupo) => enPlanta.filter((c) => GRUPOS[g].estados.includes(estadoDe(c.id))).length;
  const ahora = Date.now();
  const espera = (c: FilaFabrica) => minutosEntre(llegadaDe.get(c.id)!.hora, ahora);
  // Los listos para salir al final; antes, por prioridad del pedido (urgente, alta, normal) y luego el que más espera.
  const ordenados = [...enPlanta]
    .filter((c) => !ver || GRUPOS[ver].estados.includes(estadoDe(c.id)))
    .sort((a, b) => Number(estadoDe(a.id) === 'cerrada') - Number(estadoDe(b.id) === 'cerrada')
      || rangoPrioridad(prioridadDe(a)?.prioridad) - rangoPrioridad(prioridadDe(b)?.prioridad)
      || espera(b) - espera(a)
      || ORDEN.indexOf(estadoDe(a.id)) - ORDEN.indexOf(estadoDe(b.id)));
  const puedeVer = permisos.registraCarga;

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta pagina-almacen">
      <div className="almacen-cabecera">
        <div>
          <h1>Camiones en fábrica</h1>
          <p>Camiones de hoy en fábrica. Cada uno pasa por cuatro pasos: inspección, lotes, balanza y precinto.</p>
        </div>
        <div className="acciones-almacen no-imprimir">
          <Link href="/almacen" className="boton">Preparación y carga</Link>
          <Link href="/lotes" className="boton secundario">Inventario de lotes</Link>
          <Link href="/almacen/precintos" className="boton secundario">Precintos y muestras</Link>
          <Link href="/almacen/estiba" className="boton secundario">Estiba</Link>
          <Link href="/reportes/despachos" className="boton secundario">Ver despachos</Link>
        </div>
      </div>

      <div className={`modo-carga ${obligatoria ? 'bloqueo' : 'alerta'}`} role="status">
        <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          {obligatoria
            ? <><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V7a4 4 0 0 1 8 0v4" /></>
            : <><path d="M12 3l9.5 17h-19z" /><path d="M12 10v4M12 17.5v.01" /></>}
        </svg>
        <div className="modo-texto">
          <strong>{obligatoria ? 'Bloqueo activo' : 'Modo alerta'}</strong>
          <span>{obligatoria
            ? 'Sin inspección aprobada no se carga, y sin carga cerrada el chofer no puede iniciar el viaje.'
            : 'El chofer puede iniciar el viaje sin carga cerrada; queda una alerta en la misión y en Cumplimiento.'}</span>
        </div>
        {permisos.esAdmin && (
          <FormularioAccion
            accion={fijarInspeccionObligatoria}
            boton={obligatoria ? 'Pasar a modo alerta' : 'Activar el bloqueo'}
            claseBoton={obligatoria ? 'boton secundario' : 'boton'}
            clase="modo-accion"
            confirmar={obligatoria
              ? '¿Pasar a modo alerta? Los choferes podrán iniciar el viaje sin carga cerrada; quedará una alerta.'
              : `¿Activar el bloqueo? Desde ahora ningún chofer podrá iniciar el viaje sin carga cerrada.${camiones.length ? ` Hay ${camiones.length} camión(es) en fábrica que quedarán esperando a almacén.` : ''} El administrador puede liberar un camión por excepción, con motivo.`}
          >
            <input type="hidden" name="valor" value={obligatoria ? 'false' : 'true'} />
          </FormularioAccion>
        )}
      </div>

      {!puedeVer && <p className="nota-estimado">Esta sección es de almacén, logística y el administrador. Usted puede ver la lista sin cambiar nada.</p>}

      <dl className="resumen-dia" aria-label="Resumen del día">
        <div><dt>Programados hoy</dt><dd>{porLlegarHoy.length + enPlanta.length + salidas.length}</dd></div>
        <div><dt>Por llegar</dt><dd>{porLlegarHoy.length}</dd></div>
        <div><dt>En planta</dt><dd>{enPlanta.length}</dd></div>
        <div><dt>Salieron hoy</dt><dd>{salidas.length}{toneladasHoy > 0 && <small> · {toneladasHoy.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</small>}</dd></div>
        <div><dt>Puerta a puerta</dt><dd>{promedio != null ? formatoEspera(promedio) : '—'}<small>{promedio != null ? ' promedio' : ''}</small></dd></div>
      </dl>

      {porLlegarHoy.length > 0 && (
        <section className="por-llegar" aria-labelledby="titulo-por-llegar">
          <h2 id="titulo-por-llegar">Camiones por llegar ({porLlegarHoy.length})</h2>
          <ul>
            {porLlegarHoy.map((c) => {
              const p = presentacionDe(c);
              const retraso = p ? minutosEntre(p, ahora) : 0;
              const tel = c.conductor?.telefono?.replace(/[^0-9+]/g, '');
              return (
                <li key={c.id}>
                  <span className="placa-tabla placa-almacen">{c.vehiculo?.placa ?? 'Sin placa'}</span>
                  <span className="por-llegar-datos">
                    <span><strong>{c.mision?.cliente?.razon_social ?? 'Sin cliente'}</strong> <ChipPrioridad prioridad={prioridadDe(c)?.prioridad} titulo={prioridadDe(c)?.motivo} /> <ChipPagoPedido pago={pagoDe(c)} /> → {c.mision?.destino?.nombre ?? '—'} · {c.conductor?.nombre ?? 'sin chofer'}</span>
                    <span className="por-llegar-hora">
                      {p ? <>Presentación {diaBo(p) === hoy ? horaBo(p) : `${diaBo(p).slice(8, 10)}/${diaBo(p).slice(5, 7)}/${diaBo(p).slice(0, 4)} ${horaBo(p)}`}</> : 'Sin hora de presentación'}
                      {retraso > 0 && <strong className="retraso"> · {formatoEspera(retraso)} de retraso</strong>}
                    </span>
                  </span>
                  <span className="por-llegar-acciones no-imprimir">
                    {tel && <a className="boton secundario" href={`tel:${tel}`}>Llamar</a>}
                    {permisos.marcaLlegada && (
                      <FormularioAccion accion={registrarLlegadaFabrica.bind(null, c.id)} boton="Llegó" clase="form-llego">
                        <span hidden />
                      </FormularioAccion>
                    )}
                  </span>
                </li>
              );
            })}
          </ul>
          {proximos > 0 && <p className="ayuda">Además hay {proximos} camión(es) programado(s) para los próximos días.</p>}
        </section>
      )}

      {!avisos && <p className="aviso-cotizado" role="status">No se pudo comprobar si Calidad liberó los lotes de estos camiones. Consulte a Calidad antes de dar salida.</p>}

      {(enPlanta.length > 0 || salidas.length > 0) && (
        <nav className="filtro-almacen" aria-label="Filtrar camiones">
          <Link href="/almacen/camiones" className={!ver && !verSalidas ? 'activo' : undefined} aria-current={!ver && !verSalidas ? 'page' : undefined}>
            En planta <span className="cuenta">{enPlanta.length}</span>
          </Link>
          {(Object.keys(GRUPOS) as Grupo[]).map((g) => (
            <Link key={g} href={`/almacen/camiones?ver=${g}`} className={`${ver === g ? 'activo' : ''} grupo-${g}`} aria-current={ver === g ? 'page' : undefined}>
              {GRUPOS[g].titulo} <span className="cuenta">{cuenta(g)}</span>
            </Link>
          ))}
          <Link href="/almacen/camiones?ver=salieron" className={verSalidas ? 'activo' : undefined} aria-current={verSalidas ? 'page' : undefined}>
            Salieron hoy <span className="cuenta">{salidas.length}</span>
          </Link>
        </nav>
      )}

      {verSalidas ? (
        salidas.length === 0 ? <p className="vacio-almacen">Todavía no salió ningún camión hoy.</p> : (
          <ul className="lista-almacen lista-salidas">
            {salidas.map((s) => (
              <li key={s.id}>
                <Link href={`/almacen/${s.id}`}>
                  <span className="almacen-fila1">
                    <span className="placa-tabla placa-almacen">{s.vehiculo?.placa ?? 'Sin placa'}</span>
                    {s.llegada_fabrica && s.llegada_fabrica < s.salida && (
                      <span className="espera-camion"><RelojEspera desde={s.llegada_fabrica} hasta={s.salida} amarilla={amarilla} roja={roja} /><small>en planta</small></span>
                    )}
                  </span>
                  <span className="detalle"><strong>{s.mision?.cliente?.razon_social ?? 'Sin cliente'}</strong> → {s.mision?.destino?.nombre ?? '—'} · {s.mision?.codigo}</span>
                  <span className="detalle">
                    {s.llegada_fabrica ? <>Llegó {horaBo(s.llegada_fabrica)} · </> : null}Salió {horaBo(s.salida)}
                    {s.toneladas_cargadas != null && <> · {Number(s.toneladas_cargadas).toLocaleString('es-BO')} t</>}
                  </span>
                  {avisos?.get(s.id)?.viaje_sin_puerta && <span className="falta-salir solo-docs">Viaje iniciado, puerta sin marcar en Portería</span>}
                  {!!avisos?.get(s.id)?.calidad.length && <span className="falta-salir solo-docs">Aviso de Calidad: {textoLotes(avisos.get(s.id)!.calidad)}</span>}
                </Link>
              </li>
            ))}
          </ul>
        )
      ) : enPlanta.length === 0 ? (
        <p className="vacio-almacen">
          No hay camiones en planta.{porLlegarHoy.length > 0 ? ' Cuando llegue uno, pulse «Llegó» en la lista de arriba.' : ' Aparecen aquí cuando despacho agrega un camión a una misión y el camión llega.'}
        </p>
      ) : ordenados.length === 0 ? (
        <p className="vacio-almacen">Ningún camión en «{GRUPOS[ver!].titulo}». <Link href="/almacen/camiones">Ver todos</Link></p>
      ) : (
        <ul className="lista-almacen">
          {ordenados.map((c) => {
            const estado = estadoDe(c.id);
            return <TarjetaCamionAlmacen key={c.id} camion={c} estado={estado} cierre={cierres.find((x) => x.id === c.id)}
              aprobada={inspecciones.some((i) => i.asignacion_id === c.id && i.resultado === 'aprobado')}
              espera={{ ...llegadaDe.get(c.id)!, amarilla, roja }} carga={cargaDe(c)} prioridad={prioridadDe(c)} pago={pagoDe(c)} avisos={avisos?.get(c.id)} />;
          })}
        </ul>
      )}

      {permisos.esAdmin && (
        <details className="agregar no-imprimir ajuste-semaforo">
          <summary>Semáforo del tiempo en planta</summary>
          <p className="ayuda">Verde por debajo del primer valor, amarillo entre los dos y rojo desde el segundo.</p>
          <FormularioAccion accion={fijarEsperaAlmacen} boton="Guardar" clase="fila-semaforo">
            <label>Amarillo desde (horas)<input name="amarilla" inputMode="decimal" defaultValue={String(amarilla / 60).replace('.', ',')} required /></label>
            <label>Rojo desde (horas)<input name="roja" inputMode="decimal" defaultValue={String(roja / 60).replace('.', ',')} required /></label>
          </FormularioAccion>
        </details>
      )}
    </section>
    </>
  );
}
