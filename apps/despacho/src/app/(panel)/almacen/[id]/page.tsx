import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { cargarProductos } from '@/lib/productosServidor';
import { TOLERANCIA_LOTES_PCT, type LoteCamion } from '@/lib/lotes';
import InspeccionCamion, { FormularioPrecinto, puedeCerrarCarga } from '@/componentes/InspeccionCamion';
import { mismoNombre, pasosCarga, type CamionFabrica } from '@/componentes/TarjetaCamionAlmacen';
import { estadoCarga, horaCorta, TEXTO_ESTADO_CARGA } from '@/lib/inspeccion';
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
    .select('id, mision_id, etapa, tramo, toneladas_cargadas, kg_lotes, ticket_balanza, peso_bruto_kg, tara_kg, vehiculo:vehiculos(placa), conductor:conductores(nombre, telefono), transportista:transportistas(razon_social), mision:misiones(codigo, producto_id, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre))')
    .eq('id', id).maybeSingle();
  if (!data || (data.tramo ?? 1) !== 1) notFound();
  const c = data as unknown as {
    id: string; mision_id: string; etapa: Etapa; tramo: number | null; toneladas_cargadas: number | null; kg_lotes: number | null;
    ticket_balanza: string | null; peso_bruto_kg: number | null; tara_kg: number | null;
    vehiculo: { placa: string } | null; conductor: { nombre: string; telefono: string | null } | null; transportista: { razon_social: string } | null;
    mision: { codigo: string; producto_id: string | null; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  };

  const [{ data: permisos }, { data: lotesData }, { data: tolData }, productos, carga] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('cargas_lote').select('id, asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, lote_producido_id, producto:productos(nombre)')
      .eq('asignacion_id', id).order('creado_en'),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_tolerancia_pct').maybeSingle(),
    cargarProductos(),
    cargarInspecciones(supabase, [id]),
  ]);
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
            lotes={(lotesData ?? []) as unknown as LoteCamion[]}
            productos={productos}
            productoMision={c.mision?.producto_id ?? null}
            puedeEditar={puedeCargar}
            tolerancia={tolerancia}
            abierto
            inventario={inventario}
          />
        </div>
      )}
      {cierre && !cancelado && (
        <div className="paso-almacen">
          <h2 className="titulo-paso"><span className="numero-paso">4</span>Cerrar la carga</h2>
          {cierre.fin_carga
            ? <p className="cierre-listo">Carga cerrada {horaCorta(cierre.fin_carga)} · precinto <strong>{cierre.precinto}</strong></p>
            : !puedeCerrar && <p className="nota-estimado">Se habilita cuando la inspección está aprobada (o el camión fue liberado).</p>}
          {puedeCerrar && (cierre.fin_carga
            ? <details className="agregar no-imprimir"><summary>Corregir precinto</summary><FormularioPrecinto cierre={cierre} misionId={c.mision_id} cancelar /></details>
            : <FormularioPrecinto cierre={cierre} misionId={c.mision_id} />)}
        </div>
      )}
    </section>
  );
}
