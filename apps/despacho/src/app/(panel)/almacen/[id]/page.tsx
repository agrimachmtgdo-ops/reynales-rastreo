import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { cargarProductos } from '@/lib/productosServidor';
import { TOLERANCIA_LOTES_PCT, type LoteCamion } from '@/lib/lotes';
import { controlPeso, textoConfiguracion } from '@/lib/pesos';
import InspeccionCamion, { puedeCerrarCarga } from '@/componentes/InspeccionCamion';
import FormularioCierre, { type EstibaCierre, type SacosCamion } from '@/componentes/FormularioCierre';
import ComprobacionPuerta from '@/componentes/ComprobacionPuerta';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { anularPrecinto, cerrarCarga, verificarIdentidad } from '../acciones';
import { mismoNombre, pasosCarga, type CamionFabrica } from '@/componentes/TarjetaCamionAlmacen';
import { estadoCarga, horaCorta, TEXTO_ESTADO_CARGA, textoPosicion, type Posicion } from '@/lib/inspeccion';
import CargaCamion from '@/componentes/CargaCamion';
import { cargarDisponibles } from '@/lib/inventarioServidor';
import { hoyBolivia } from '@/lib/reportes';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

/** Un camión en fábrica, para almacén: inspección, lotes, balanza y cierre de carga en una sola pantalla. */
export default async function PaginaCamionAlmacen({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('asignaciones')
    .select('id, mision_id, etapa, tramo, toneladas_cargadas, kg_lotes, ticket_balanza, peso_bruto_kg, tara_kg, vehiculo_id, sacos_contados, sacos_rotos, lote_repuesto, cuadrilla_id, cuadrilla:cuadrillas(nombre, jefe), vehiculo:vehiculos(placa, configuracion, peso_bruto_max_kg), conductor:conductores(nombre, telefono, ci, licencia), transportista:transportistas(razon_social), mision:misiones(codigo, producto_id, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre))')
    .eq('id', id).maybeSingle();
  if (!data || (data.tramo ?? 1) !== 1) notFound();
  const c = data as unknown as {
    id: string; mision_id: string; etapa: Etapa; tramo: number | null; toneladas_cargadas: number | null; kg_lotes: number | null;
    ticket_balanza: string | null; peso_bruto_kg: number | null; tara_kg: number | null;
    vehiculo_id: string | null; sacos_contados: number | null; sacos_rotos: number | null; lote_repuesto: string | null;
    cuadrilla_id: string | null; cuadrilla: { nombre: string; jefe: string } | null;
    vehiculo: { placa: string; configuracion: string | null; peso_bruto_max_kg: number | null } | null; conductor: { nombre: string; telefono: string | null; ci: string | null; licencia: string | null } | null; transportista: { razon_social: string } | null;
    mision: { codigo: string; producto_id: string | null; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  };

  const [{ data: permisos }, { data: lotesData }, { data: tolData }, productos, carga, { data: fotosOblData }, { data: muestraSugerida }, { data: taraData }, { data: taraTolData }, { data: cuadData }, { data: estibaOblData }, { data: tarifasData }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('cargas_lote').select('id, asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, lote_producido_id, producto:productos(nombre)')
      .eq('asignacion_id', id).order('creado_en'),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_tolerancia_pct').maybeSingle(),
    cargarProductos(),
    cargarInspecciones(supabase, [id]),
    supabase.from('configuracion').select('valor').eq('clave', 'cierre_fotos_obligatorias').maybeSingle(),
    supabase.rpc('sugerir_codigo_muestra'),
    c.vehiculo_id ? supabase.rpc('tara_habitual', { p_vehiculo: c.vehiculo_id, p_excluir: id }) : Promise.resolve({ data: null }),
    supabase.from('configuracion').select('clave, valor').in('clave', ['tara_tolerancia_pct', 'tara_viajes_minimos']),
    supabase.from('cuadrillas').select('id, nombre, jefe').eq('activa', true).order('nombre'),
    supabase.rpc('estiba_cuadrilla_obligatoria'),
    // RLS: solo quien ve costos lee las tarifas; para almacén vuelve vacío.
    supabase.from('tarifas_estiba').select('presentacion, monto_bs'),
  ]);
  const lotes = (lotesData ?? []) as unknown as LoteCamion[];
  const enSacos = lotes.filter((l) => l.presentacion !== 'granel');
  const sacos: SacosCamion | null = enSacos.length
    ? { esperados: enSacos.reduce((s, l) => s + Number(l.unidades ?? 0), 0), lotes: [...new Set(enSacos.map((l) => l.lote))],
        contados: c.sacos_contados, rotos: c.sacos_rotos, lote: c.lote_repuesto }
    : null;
  const estiba: EstibaCierre = {
    cuadrillas: (cuadData ?? []) as { id: string; nombre: string; jefe: string }[],
    actual: c.cuadrilla_id,
    obligatoria: estibaOblData === true,
    tarifas: permisos.veCostos
      ? Object.fromEntries(((tarifasData ?? []) as { presentacion: string; monto_bs: number }[]).map((t) => [t.presentacion, Number(t.monto_bs)]))
      : null,
    lotes: lotes.map((l) => ({ presentacion: l.presentacion, unidades: l.unidades, kg: Number(l.kg) })),
  };
  const peso = controlPeso({
    taraKg: c.tara_kg, brutoKg: c.peso_bruto_kg, maximoKg: c.vehiculo?.peso_bruto_max_kg ?? null,
    habitual: (taraData as { mediana: number | null; viajes: number }[] | null)?.[0] ?? null,
    ajustes: (taraTolData ?? []) as { clave: string; valor: unknown }[],
  });
  const fotosObligatorias = String((fotosOblData as { valor: unknown } | null)?.valor) === 'true';
  const puedeCargar = permisos.registraCarga;
  const tolerancia = Number((tolData as { valor: unknown } | null)?.valor ?? TOLERANCIA_LOTES_PCT) || TOLERANCIA_LOTES_PCT;
  const cierre = carga.cierres[0];
  // B3: lotes con saldo del producto de la misión, primero el que vence antes.
  const inventario = puedeCargar && c.etapa === 'programado'
    ? { ...(await cargarDisponibles(supabase, c.mision?.producto_id ?? null)), hoy: hoyBolivia() }
    : undefined;

  const estado = cierre ? estadoCarga(cierre, carga.inspecciones) : 'sin_inspeccion';
  const { pasos, siguiente } = pasosCarga(c as unknown as CamionFabrica, estado, cierre, carga.inspecciones.some((i) => i.resultado === 'aprobado'));
  const enFabrica = c.etapa === 'programado';
  const cancelado = c.etapa === 'cancelado';
  const chofer = c.conductor?.nombre;
  const transportista = c.transportista?.razon_social;
  const telefono = c.conductor?.telefono?.replace(/[^0-9+]/g, '');
  const puedeCerrar = cierre ? puedeCerrarCarga(cierre, carga.inspecciones, puedeCargar) : false;
  const precintos = carga.precintos.filter((p) => p.estado === 'colocado');
  const anulados = carga.precintos.filter((p) => p.estado === 'anulado');
  const fotosCierre = [...(cierre?.fotos_precinto ?? []), ...(cierre?.fotos_carga ?? [])];
  const formularioCierre = cierre && (
    <FormularioCierre
      asignacionId={c.id}
      misionId={c.mision_id}
      precintos={precintos.map((p) => ({ numero: p.numero, posicion: p.posicion as Posicion }))}
      muestra={cierre.muestra_codigo ?? null}
      muestraSugerida={typeof muestraSugerida === 'string' ? muestraSugerida : null}
      fotosPrevias={{ precinto: cierre.fotos_precinto?.length ?? 0, carga: cierre.fotos_carga?.length ?? 0 }}
      obligatorias={fotosObligatorias}
      corrigiendo={Boolean(cierre.fin_carga)}
      cerrar={cerrarCarga}
      sacos={sacos}
      estiba={estiba}
    />
  );
  const anular = enFabrica && puedeCargar && (
    <details className="agregar no-imprimir">
      <summary>Anular un precinto roto o mal puesto</summary>
      <FormularioAccion accion={anularPrecinto.bind(null, c.id, c.mision_id)} boton="Anular precinto" claseBoton="boton peligro" cancelar
        confirmar="El número anulado no se podrá volver a usar. ¿Anular?">
        <label><span className="etiqueta-campo">N.º de precinto <Req /></span>
          <input name="numero" required maxLength={20} autoComplete="off" placeholder="Ej. A-004513" />
        </label>
        <label><span className="etiqueta-campo">Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. se rompió al ponerlo" />
        </label>
      </FormularioAccion>
    </details>
  );

  return (
    <section className="tarjeta pagina-almacen">
      <p className="no-imprimir volver-almacen"><Link href="/almacen">← Camiones en fábrica</Link></p>

      <header className="cabecera-camion">
        <div className="cabecera-camion-titulo">
          <h1><span className="placa-tabla placa-almacen">{c.vehiculo?.placa ?? 'Sin placa'}</span></h1>
          <span className={`etiqueta carga-${estado}`}>{TEXTO_ESTADO_CARGA[estado]}</span>
          {!enFabrica && <span className={`etiqueta ${c.etapa}`}>{ETIQUETA_ETAPA[c.etapa]}</span>}
        </div>
        <dl className="ficha-datos">
          <div><dt>Cliente y destino</dt><dd><strong>{c.mision?.cliente?.razon_social ?? 'Sin cliente'}</strong> → {c.mision?.destino?.nombre ?? '—'}</dd></div>
          <div><dt>Misión</dt><dd><Link href={`/misiones/${c.mision_id}`}>{c.mision?.codigo}</Link></dd></div>
          {mismoNombre(chofer, transportista)
            ? <div><dt>Chofer y transportista</dt><dd>{chofer}</dd></div>
            : <>
                <div><dt>Chofer</dt><dd>{chofer ?? 'Sin asignar'}</dd></div>
                <div><dt>Transportista</dt><dd>{transportista ?? '—'}</dd></div>
              </>}
          {c.toneladas_cargadas != null && (
            <div><dt>{c.ticket_balanza || c.peso_bruto_kg ? 'Peso en balanza' : 'Peso previsto'}</dt><dd>{Number(c.toneladas_cargadas).toLocaleString('es-BO')} t</dd></div>
          )}
        </dl>
        {telefono && <a className="boton secundario boton-llamar no-imprimir" href={`tel:${telefono}`}>Llamar al chofer</a>}
      </header>

      {!cancelado && (
        <div className="progreso-carga">
          <ol className="pasos-carga pasos-grandes" aria-label="Pasos de la carga">
            {pasos.map((p, i) => (
              <li key={p.texto} className={p.estado}>
                <span className="punto-paso" />{i + 1}. {p.texto}
                {p.detalle && <span className="detalle-paso">{p.detalle}</span>}
                <span className="solo-lector"> ({p.estado === 'hecho' ? 'hecho' : p.estado === 'actual' ? 'paso actual' : p.estado === 'error' ? 'rechazado' : p.estado === 'omitido' ? 'liberado sin inspección por el administrador' : 'pendiente'})</span>
              </li>
            ))}
          </ol>
          {enFabrica && (
            <p className={`siguiente-paso ${estado === 'cerrada' ? 'listo' : ''}`} role="status">
              {estado === 'cerrada' ? '' : 'Siguiente: '}{siguiente}
            </p>
          )}
        </div>
      )}
      {!enFabrica && !cancelado && <p className="nota-estimado">Este camión ya salió de fábrica.</p>}
      {cancelado && <p className="nota-estimado">Este viaje está cancelado.</p>}

      {cierre && !cancelado && (enFabrica || cierre.identidad_en) && (
        <div className="paso-almacen">
          <h2 className="titulo-paso"><span className="numero-paso" aria-hidden="true">✓</span>En puerta: placa y chofer</h2>
          {cierre.identidad_en && (
            <p className={cierre.identidad_coincide ? 'cierre-listo' : 'alerta'} role={cierre.identidad_coincide ? undefined : 'alert'}>
              {cierre.identidad_coincide ? 'Placa y chofer coinciden' : <><strong>No coinciden:</strong> {cierre.identidad_nota}</>}
              {' '}· comprobado {horaCorta(cierre.identidad_en)}
              {cierre.identidad_foto && carga.enlaces[cierre.identidad_foto] && (
                <> · <a href={carga.enlaces[cierre.identidad_foto]} target="_blank" rel="noreferrer">ver foto del carnet</a></>
              )}
            </p>
          )}
          {enFabrica && puedeCargar && (cierre.identidad_en
            ? <details className="agregar no-imprimir"><summary>Corregir la comprobación</summary>
                <ComprobacionPuerta asignacionId={c.id} misionId={c.mision_id} placa={c.vehiculo?.placa ?? null} chofer={chofer ?? null}
                  ci={c.conductor?.ci ?? null} licencia={c.conductor?.licencia ?? null} verificar={verificarIdentidad} />
              </details>
            : <ComprobacionPuerta asignacionId={c.id} misionId={c.mision_id} placa={c.vehiculo?.placa ?? null} chofer={chofer ?? null}
                ci={c.conductor?.ci ?? null} licencia={c.conductor?.licencia ?? null} verificar={verificarIdentidad} />)}
        </div>
      )}
      {cierre && !cancelado && (
        <div className="paso-almacen">
          <h2 className="titulo-paso"><span className="numero-paso">1</span>Inspección del camión</h2>
          <InspeccionCamion
            cierre={cierre}
            misionId={c.mision_id}
            inspecciones={carga.inspecciones}
            puedeCargar={puedeCargar}
            esAdmin={permisos.esAdmin}
            obligatoria={carga.obligatoria}
            abierto
            sinCierre
          />
        </div>
      )}
      {!cancelado && (
        <div className="paso-almacen">
          <h2 className="titulo-paso"><span className="numero-paso">2–3</span>Lotes y balanza</h2>
          <CargaCamion
            camion={{ ...c, tramo: c.tramo ?? 1 }}
            misionId={c.mision_id}
            lotes={lotes}
            productos={productos}
            productoMision={c.mision?.producto_id ?? null}
            puedeEditar={puedeCargar}
            tolerancia={tolerancia}
            abierto
            inventario={inventario}
          />
          {(peso.avisos.length > 0 || peso.datos.length > 0) && (
            <div className="control-peso" aria-label="Control de peso">
              {peso.datos.length > 0 && <p className="detalle">{peso.datos.join(' · ')}</p>}
              {peso.avisos.map((a) => <p key={a} className="alerta" role="alert">{a}</p>)}
            </div>
          )}
          {!c.vehiculo?.peso_bruto_max_kg && enFabrica && (
            <p className="nota-estimado">Este camión no tiene peso bruto máximo: cárguelo en Catálogos → Vehículos{c.vehiculo?.configuracion ? ` (${textoConfiguracion(c.vehiculo.configuracion)})` : ''} para que la balanza avise el sobrepeso.</p>
          )}
        </div>
      )}
      {cierre && !cancelado && (
        <div className="paso-almacen">
          <h2 className="titulo-paso"><span className="numero-paso">4</span>Cerrar la carga</h2>
          {cierre.fin_carga ? (
            <div className="cierre-listo resumen-cierre">
              <p>Carga cerrada {horaCorta(cierre.fin_carga)}</p>
              <ul className="precintos-camion" aria-label="Precintos">
                {precintos.length
                  ? precintos.map((p) => <li key={p.id}><strong>{p.numero}</strong> · {textoPosicion(p.posicion)}</li>)
                  : <li><strong>{cierre.precinto ?? 'Sin precinto'}</strong></li>}
              </ul>
              {c.sacos_contados != null && (
                <p>Sacos contados: <strong>{c.sacos_contados.toLocaleString('es-BO')}</strong>
                  {c.sacos_rotos ? ` · ${c.sacos_rotos} rotos repuestos del lote ${c.lote_repuesto}` : ''}
                  {sacos && sacos.esperados !== c.sacos_contados && <strong className="texto-alerta"> · los lotes suman {sacos.esperados.toLocaleString('es-BO')}</strong>}</p>
              )}
              <p>Cuadrilla de estiba: {c.cuadrilla
                ? <strong>{c.cuadrilla.nombre} ({c.cuadrilla.jefe})</strong>
                : <><strong className="texto-alerta">sin elegir</strong>{puedeCerrar && ' · elíjala en «Corregir el cierre» o en Almacén → Estiba'}</>}</p>
              <p>Muestra testigo: {cierre.muestra_codigo
                ? <strong>{cierre.muestra_codigo}{cierre.muestra_descartada_en ? ' (descartada)' : ''}</strong>
                : <strong className="texto-alerta">no se tomó</strong>}</p>
              <p className="no-imprimir"><Link className="boton secundario boton-chico" href={`/almacen/${c.id}/empaque`}>Lista de empaque</Link></p>
              {fotosCierre.length > 0 && (
                <div className="fotos-enlaces">
                  {fotosCierre.map((r, n) => carga.enlaces[r]
                    ? <a key={r} href={carga.enlaces[r]} target="_blank" rel="noreferrer">
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={carga.enlaces[r]} alt={`Foto ${n + 1} del cierre`} loading="lazy" />
                      </a>
                    : <span key={r}>Foto {n + 1}</span>)}
                </div>
              )}
            </div>
          ) : !puedeCerrar && <p className="nota-estimado">Se habilita cuando la inspección está aprobada (o el camión fue liberado).</p>}
          {anulados.length > 0 && (
            <p className="nota-estimado">Anulados en este camión: {anulados.map((p) => `${p.numero}${p.motivo_anulacion ? ` (${p.motivo_anulacion})` : ''}`).join(', ')}.</p>
          )}
          {puedeCerrar && (cierre.fin_carga
            ? <details className="agregar no-imprimir"><summary>Corregir el cierre</summary>{formularioCierre}</details>
            : formularioCierre)}
          {anular}
        </div>
      )}
    </section>
  );
}
