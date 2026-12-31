import { EnlacePantalla } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import ChipPagoPedido, { AVISO_ANTICIPADO, AVISO_SIN_COMPROBAR, leerPagosPedidos } from '@/componentes/ChipPagoPedido';
import { notFound } from 'next/navigation';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { cargarProductos } from '@/lib/productosServidor';
import { cantidadLote, compararLotesBalanza, TOLERANCIA_LOTES_PCT, type LoteCamion } from '@/lib/lotes';
import { avancePasos, pasosFicha, textoDiferencia, type EstadoPaso, type IdPaso, type PasoFicha } from '@/lib/fichaCamion';
import {
  bs, fechaBolivia, montoCuadrilla, montoTrabajos, textoTrabajos, textoUnidades, unidadesEstiba, type TarifasEn, type TipoCuadrilla,
  type UnidadTrabajo, type Unidades,
} from '@/lib/estiba';
import { controlPeso, textoConfiguracion } from '@/lib/pesos';
import InspeccionCamion, { puedeCerrarCarga } from '@/componentes/InspeccionCamion';
import FormularioCierre, { type EstibaCierre, type SacosCamion } from '@/componentes/FormularioCierre';
import ComprobacionPuerta from '@/componentes/ComprobacionPuerta';
import FormularioAccion from '@/componentes/FormularioAccion';
import { documentosCamion, textoFaltaCarga } from '@/lib/documentosCarga';
import { AVISO_SIN_PEDIDO, sinVinculo, type Alcance } from '@/lib/exportaciones';
import { Req } from '@/componentes/Obligatorio';
import { anularPrecinto, cerrarCarga, registrarLlegadaFabrica, regularizarCamion, verificarIdentidad } from '../acciones';
import BarraEtapasCamion from '@/componentes/BarraEtapasCamion';
import { cargarEtapasCamion } from '@/lib/etapasCamionServidor';
import { mismoNombre, pasosCarga, type CamionFabrica } from '@/componentes/TarjetaCamionAlmacen';
import { estadoCarga, horaCorta, TEXTO_ESTADO_CARGA, textoPosicion, type Posicion } from '@/lib/inspeccion';
import CargaCamion from '@/componentes/CargaCamion';
import { cargarDisponibles } from '@/lib/inventarioServidor';
import { quitarLote } from '@/app/(panel)/misiones/acciones';
import { hoyBolivia } from '@/lib/reportes';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

type CuadrillaFicha = { nombre: string; jefe: string; tipo: TipoCuadrilla };

/** Un camión en fábrica, para almacén: inspección, lotes, balanza y cierre de carga en una sola pantalla. */
export default async function PaginaCamionAlmacen({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('asignaciones')
    .select('id, mision_id, etapa, tramo, inicio_carga, fin_carga, toneladas_cargadas, kg_lotes, ticket_balanza, peso_bruto_kg, tara_kg, vehiculo_id, sacos_contados, sacos_rotos, lote_repuesto, cuadrilla_id, cuadrilla_relevo_id, sacos_antes_relevo, relevo_en, cuadrilla:cuadrillas!asignaciones_cuadrilla_id_fkey(nombre, jefe, tipo), relevo:cuadrillas!asignaciones_cuadrilla_relevo_id_fkey(nombre, jefe, tipo), vehiculo:vehiculos(placa, configuracion, peso_bruto_max_kg), conductor:conductores(nombre, telefono, ci, licencia), transportista:transportistas(razon_social), mision:misiones(codigo, producto_id, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre))')
    .eq('id', id).maybeSingle();
  if (!data || (data.tramo ?? 1) !== 1) notFound();
  const c = data as unknown as {
    id: string; mision_id: string; etapa: Etapa; tramo: number | null; inicio_carga: string | null; fin_carga: string | null; toneladas_cargadas: number | null; kg_lotes: number | null;
    ticket_balanza: string | null; peso_bruto_kg: number | null; tara_kg: number | null;
    vehiculo_id: string | null; sacos_contados: number | null; sacos_rotos: number | null; lote_repuesto: string | null;
    cuadrilla_id: string | null; cuadrilla: CuadrillaFicha | null;
    cuadrilla_relevo_id: string | null; sacos_antes_relevo: number | null; relevo_en: string | null; relevo: CuadrillaFicha | null;
    vehiculo: { placa: string; configuracion: string | null; peso_bruto_max_kg: number | null } | null; conductor: { nombre: string; telefono: string | null; ci: string | null; licencia: string | null } | null; transportista: { razon_social: string } | null;
    mision: { codigo: string; producto_id: string | null; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  };

  const [{ data: permisos }, { data: lotesData }, { data: tolData }, productos, carga, { data: fotosOblData }, { data: muestraSugerida }, { data: taraData }, { data: taraTolData }, { data: cuadData }, { data: estibaOblData }, { data: tarifasData }, { data: trabData }, { data: marcadosData }, { data: repartoData }] = await Promise.all([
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
    supabase.from('cuadrillas').select('id, nombre, jefe, tipo').eq('activa', true).order('nombre'),
    supabase.rpc('estiba_cuadrilla_obligatoria'),
    // Tarifas vigentes el día del cierre (o hoy); null para quien no ve costos.
    supabase.rpc('tarifas_estiba_en', { p_fecha: c.fin_carga ? fechaBolivia(c.fin_carga) : hoyBolivia() }),
    supabase.from('trabajos_estiba').select('id, nombre, unidad, activo').order('nombre'),
    supabase.from('trabajos_camion').select('trabajo_id, cantidad, cuadrilla_id').eq('asignacion_id', id),
    // M4: con relevo, el reparto de sacos entre las dos cuadrillas es el que calcula la base (el mismo que se paga).
    c.cuadrilla_relevo_id ? supabase.rpc('reparto_camion_estiba', { p_asignacion: id }) : Promise.resolve({ data: null }),
  ]);
  // Barra de etapas del camión (del pedido al transportista a la entrega); vacía si la migración aún no está.
  const etapas = (await cargarEtapasCamion(supabase, [id])).get(id);
  const tarifasEn = tarifasData as TarifasEn | null;
  const marcados = ((marcadosData ?? []) as { trabajo_id: string; cantidad: number; cuadrilla_id: string | null }[]);
  const catalogo = ((trabData ?? []) as { id: string; nombre: string; unidad: UnidadTrabajo; activo: boolean }[])
    .filter((t) => t.activo || marcados.some((m) => m.trabajo_id === t.id));
  const lotes = (lotesData ?? []) as unknown as LoteCamion[];
  // Prioridad del pedido (si la migración aún no está, la consulta falla y no se muestra).
  const { data: prioData } = await supabase.from('misiones')
    .select('envio:programa_envios(pedido_id, pedido:pedidos(prioridad, prioridad_motivo))').eq('id', c.mision_id).maybeSingle();
  type Envuelto<T> = T | T[] | null | undefined;
  const primero = <T,>(v: Envuelto<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v ?? null);
  const envioPedido = primero((prioData as { envio?: Envuelto<{ pedido_id: string | null; pedido: Envuelto<{ prioridad: string | null; prioridad_motivo: string | null }> }> } | null)?.envio);
  const prioridadPedido = primero(envioPedido?.pedido);
  // Cobro del pedido sin montos (Cobranzas K3): semáforo y aviso de anticipado sin pago; no bloquea la carga.
  const pagoPedido = envioPedido?.pedido_id ? (await leerPagosPedidos(supabase, [envioPedido.pedido_id])).get(envioPedido.pedido_id) : undefined;
  // Contrato y anticipo antes de cargar: solo mientras no empezó la carga (la base es la que detiene).
  const sinEmpezar = c.etapa === 'programado' && !c.inicio_carga && !!envioPedido?.pedido_id;
  const documentos = documentosCamion(sinEmpezar ? (await supabase.rpc('camion_documentos_carga', { p_asignacion: id })).data : null);
  // Exportación sin pedido: el control anterior no la alcanza; se advierte y no se detiene.
  const sinPedido = c.etapa === 'programado' && !envioPedido?.pedido_id && (c.tramo ?? 1) === 1
    && sinVinculo(((await supabase.rpc('camion_exportacion', { p_asignacion: id })).data as { alcance: Alcance } | null)?.alcance ?? 'anterior');
  const enSacos = lotes.filter((l) => l.presentacion !== 'granel');
  const sacos: SacosCamion | null = enSacos.length
    ? { esperados: enSacos.reduce((s, l) => s + Number(l.unidades ?? 0), 0), lotes: [...new Set(enSacos.map((l) => l.lote))],
        contados: c.sacos_contados, rotos: c.sacos_rotos, lote: c.lote_repuesto }
    : null;
  const estiba: EstibaCierre = {
    cuadrillas: (cuadData ?? []) as EstibaCierre['cuadrillas'],
    actual: c.cuadrilla_id,
    relevo: c.cuadrilla_relevo_id ? { cuadrilla: c.cuadrilla_relevo_id, sacos: c.sacos_antes_relevo, hora: c.relevo_en } : null,
    obligatoria: estibaOblData === true,
    tarifas: permisos.manejaDineroEstiba && tarifasEn ? tarifasEn.presentaciones : null,
    trabajos: catalogo,
    marcados: marcados.map((m) => ({ trabajo: m.trabajo_id, cantidad: m.cantidad, cuadrilla: m.cuadrilla_id })),
    precios: permisos.manejaDineroEstiba && tarifasEn ? tarifasEn.trabajos : null,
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
    ? { ...(await cargarDisponibles(supabase, c.mision?.producto_id ?? null, id)), hoy: hoyBolivia() }
    : undefined;

  const estado = cierre ? estadoCarga(cierre, carga.inspecciones) : 'sin_inspeccion';
  const { siguiente } = pasosCarga(c as unknown as CamionFabrica, estado, cierre, carga.inspecciones.some((i) => i.resultado === 'aprobado'));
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

  // Rediseño v2: cinco pasos con su estado, bloques hechos plegados y un resumen de la carga al costado.
  const aprobada = carga.inspecciones.some((i) => i.resultado === 'aprobado');
  const kgLotes = c.kg_lotes != null ? Number(c.kg_lotes) : null;
  const pesado = Boolean(c.ticket_balanza || c.peso_bruto_kg);
  const netoKg = pesado && c.toneladas_cargadas != null ? Math.round(Number(c.toneladas_cargadas) * 1000) : null;
  const pasosF = pasosFicha({
    puerta: cierre?.identidad_en ? { hora: horaCorta(cierre.identidad_en), coincide: Boolean(cierre.identidad_coincide) } : null,
    inspeccion: aprobada ? 'aprobada' : cierre?.liberado_en ? 'liberado' : estado === 'rechazado' ? 'rechazada' : 'pendiente',
    lotes: lotes.length ? { n: new Set(lotes.map((l) => l.lote)).size, sacos: sacos?.esperados ?? null, kg: kgLotes ?? 0 } : null,
    balanza: pesado ? { ticket: c.ticket_balanza, netoKg } : null,
    cierre: cierre?.fin_carga ? { hora: horaCorta(cierre.fin_carga) } : null,
  });
  const paso = (id: IdPaso) => pasosF.find((p) => p.id === id)!;
  const { pct, actual: pasoActual } = avancePasos(pasosF);
  const cerrada = Boolean(cierre?.fin_carga);
  // Un camión sin empezar se carga en Preparación y carga; el que ya tiene lotes o balanza se termina aquí.
  const porPreparar = (c.tramo ?? 1) === 1 && enFabrica && !cerrada && lotes.length === 0 && !c.ticket_balanza;
  const unidades = unidadesEstiba(estiba.lotes, c.sacos_contados);
  // Relevo: cada cuadrilla con su parte según la base (la de planta no cobra).
  const repartoBase = (repartoData ?? []) as { cuadrilla_id: string; presentacion: keyof Unidades; cantidad: number }[];
  const parteDe = (q: string | null): Unidades => repartoBase.filter((x) => x.cuadrilla_id === q)
    .reduce<Unidades>((u, x) => ({ ...u, [x.presentacion]: (u[x.presentacion] ?? 0) + Number(x.cantidad) }), {});
  const reparto = c.relevo ? { primera: parteDe(c.cuadrilla_id), segunda: parteDe(c.cuadrilla_relevo_id) } : null;
  const partesEstiba = c.cuadrilla
    ? [{ q: c.cuadrilla, u: reparto ? reparto.primera : unidades }, ...(c.relevo && reparto ? [{ q: c.relevo, u: reparto.segunda }] : [])]
        .map((x, i) => {
          // Trabajos adicionales: a la cuadrilla elegida o, por defecto, a la que cerró la carga (el relevo si lo hubo).
          const idQ = i === 0 ? c.cuadrilla_id : c.cuadrilla_relevo_id;
          const cierra = c.cuadrilla_relevo_id ?? c.cuadrilla_id;
          const suyos = marcados.filter((m) => (m.cuadrilla_id && [c.cuadrilla_id, c.cuadrilla_relevo_id].includes(m.cuadrilla_id) ? m.cuadrilla_id : cierra) === idQ);
          const base = estiba.tarifas ? montoCuadrilla(x.u, estiba.tarifas, x.q.tipo) : null;
          const extra = estiba.precios ? montoTrabajos(suyos, estiba.precios, x.q.tipo) : null;
          return {
            ...x,
            trabajos: suyos.map((m) => ({ nombre: catalogo.find((t) => t.id === m.trabajo_id)?.nombre ?? 'Trabajo',
              unidad: catalogo.find((t) => t.id === m.trabajo_id)?.unidad ?? 'saco', cantidad: m.cantidad })),
            monto: base == null || (suyos.length && extra == null) ? null : Math.round((base + (extra ?? 0)) * 100) / 100,
          };
        })
    : [];
  const textoParte = (x: (typeof partesEstiba)[number]) =>
    `${x.q.nombre}${x.q.tipo === 'planta' ? ' (planta)' : ''}${reparto ? `: ${textoUnidades(x.u)}` : ''}${x.trabajos.length ? ` + ${textoTrabajos(x.trabajos)}` : ''}${x.monto != null ? ` · ${bs(x.monto)}` : ''}`;
  const producto = lotes[0]?.producto?.nombre ?? null;
  const dif = compararLotesBalanza(kgLotes, pesado ? c.toneladas_cargadas : null, tolerancia);
  const alertas = [
    ...(cierre?.identidad_en && !cierre.identidad_coincide ? [`Placa o chofer no coinciden: ${cierre.identidad_nota ?? 'revise'}`] : []),
    ...(estado === 'rechazado' ? ['Inspección rechazada: limpiar e inspeccionar de nuevo'] : []),
    ...(dif?.fuera ? [`Balanza y lotes difieren ${textoDiferencia(kgLotes, netoKg)} (tolerancia ${String(tolerancia).replace('.', ',')} %)`] : []),
    ...peso.avisos,
    ...(sacos && c.sacos_contados != null && sacos.esperados !== c.sacos_contados ? [`Se contaron ${c.sacos_contados.toLocaleString('es-BO')} sacos y los lotes suman ${sacos.esperados.toLocaleString('es-BO')}`] : []),
    ...(cerrada && !c.cuadrilla ? ['Carga cerrada sin cuadrilla de estiba'] : []),
    ...(pagoPedido?.anticipadoSinPago ? [AVISO_ANTICIPADO] : []),
    ...(pagoPedido?.sinComprobar ? [AVISO_SIN_COMPROBAR] : []),
  ];
  const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
  const accionCierre = enFabrica && !cerrada && puedeCerrar;
  const bloqueLotes: EstadoPaso = paso('lotes').estado === 'hecho' && paso('balanza').estado === 'hecho' ? 'hecho'
    : paso('lotes').estado === 'actual' || paso('balanza').estado === 'actual' ? 'actual' : 'pendiente';
  const editable = enFabrica && puedeCargar;

  return (
    <>
    <AvisoLectura />
    <section className="pagina-almacen ficha-camion">
      <nav className="migas-ficha no-imprimir" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span><span>Camión {c.vehiculo?.placa ?? ''}</span></nav>

      <header className="cabecera-ficha">
        <h1 className="placa-ficha"><small>BOLIVIA</small>{c.vehiculo?.placa ?? 'Sin placa'}</h1>
        <div className="datos-cabecera-ficha">
          <p className="ruta-ficha">
            <strong>{c.mision?.cliente?.razon_social ?? 'Sin cliente'} → {c.mision?.destino?.nombre ?? '—'}</strong>
            <span className={`etiqueta carga-${estado}`}>{TEXTO_ESTADO_CARGA[estado]}</span>
            <ChipPrioridad prioridad={prioridadPedido?.prioridad} titulo={prioridadPedido?.prioridad_motivo} /> <ChipPagoPedido pago={pagoPedido} />
            {!enFabrica && <span className={`etiqueta ${c.etapa}`}>{ETIQUETA_ETAPA[c.etapa]}</span>}
          </p>
          <p className="detalle-cabecera-ficha">
            Misión <EnlacePantalla href={`/misiones/${c.mision_id}`}>{c.mision?.codigo}</EnlacePantalla>
            {' · '}{mismoNombre(chofer, transportista) ? chofer : <>{chofer ?? 'Sin chofer'} (chofer) · {transportista ?? 'Sin transportista'}</>}
            {c.toneladas_cargadas != null && ` · ${Number(c.toneladas_cargadas).toLocaleString('es-BO')} t ${pesado ? 'en balanza' : 'previstas'}`}
          </p>
        </div>
        {telefono && <a className="boton secundario boton-llamar no-imprimir" href={`tel:${telefono}`}><Icono d={ICONO_TELEFONO} />Llamar al chofer</a>}
      </header>

      {documentos.faltan.length > 0 && !documentos.autorizado && (
        <div className="mensaje-error" role="alert"><strong>No cargue todavía: falta {textoFaltaCarga(documentos.faltan)}.</strong> Avise a Comercial. Solo el Gerente General autoriza este camión sin eso.</div>
      )}
      {sinPedido && <div className="aviso-cotizado" role="status"><strong>{AVISO_SIN_PEDIDO}</strong> Avise a Logística antes de cargar.</div>}
      {etapas && !cancelado && (
        <BarraEtapasCamion resumen={etapas} fichaAlmacen=""
          marcarLlegada={permisos.marcaLlegada ? registrarLlegadaFabrica.bind(null, id) : null}
          regularizar={permisos.registraCarga ? regularizarCamion.bind(null, id) : null} />
      )}

      {!cancelado && (
        <>
          <ol className="pasos-ficha" aria-label="Pasos de la carga">
            {pasosF.map((p) => (
              <li key={p.id} className={p.estado}>
                <span className="punto-ficha" aria-hidden="true">{p.estado === 'hecho' ? '✓' : p.estado === 'error' ? '!' : p.estado === 'omitido' ? '–' : p.numero}</span>
                <span className="texto-paso-ficha"><strong>{p.texto}</strong>{p.detalle && <small>{p.detalle}</small>}</span>
                <span className="solo-lector"> ({TEXTO_ESTADO_PASO[p.estado]})</span>
              </li>
            ))}
          </ol>
          <div className="progreso-movil" aria-hidden="true">
            <p><strong>{pasoActual ? `Paso ${pasoActual.numero} de 5 · ${pasoActual.texto}` : 'Carga completa'}</strong><span>{pct} %</span></p>
            <span className="barra-progreso-movil"><span style={{ width: `${pct}%` }} /></span>
          </div>
          {enFabrica && <p className={`siguiente-paso ${estado === 'cerrada' ? 'listo' : ''}`} role="status">{estado === 'cerrada' ? '' : 'Siguiente: '}{siguiente}</p>}
        </>
      )}
      {!enFabrica && !cancelado && <p className="nota-estimado">Este camión ya salió de fábrica.</p>}
      {cancelado && <p className="nota-estimado">Este viaje está cancelado.</p>}
      {cancelado && lotes.length > 0 && (
        <section className="tarjeta" aria-labelledby="por-descargar">
          <h3 id="por-descargar">Lotes que siguen en el camión</h3>
          <p>Descargue los sacos y quite cada lote: recién ahí vuelven al saldo y a la reserva de su pedido.</p>
          <div className="tabla-desplazable"><table className="tabla-lotes">
            <thead><tr><th>Lote</th><th>Producto</th><th>Cantidad</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
            <tbody>{lotes.map((l) => (
              <tr key={l.id}>
                <td data-etiqueta="Lote"><strong>{l.lote}</strong></td>
                <td data-etiqueta="Producto">{l.producto?.nombre ?? '—'}</td>
                <td data-etiqueta="Cantidad">{cantidadLote(l)}</td>
                <td>{puedeCargar && (
                  <FormularioAccion accion={quitarLote.bind(null, l.id, c.mision_id)} boton="Descargado: quitar" claseBoton="boton boton-chico secundario"
                    confirmar={{ titulo: `¿El lote ${l.lote} ya se descargó?`, texto: `Vuelven al saldo ${cantidadLote(l)}. Si el camión ya se fue con la carga, no lo quite.`, accion: 'Sí, quitar' }}><></></FormularioAccion>
                )}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      <div className="cuerpo-ficha">
        <div className="columna-pasos">
          {cierre && !cancelado && (enFabrica || cierre.identidad_en) && (
            <Bloque id="paso-puerta" paso={paso('puerta')} titulo="Puerta" subtitulo="Placa y chofer coinciden con la misión"
              resumen={cierre.identidad_en
                ? (cierre.identidad_coincide ? `Placa y chofer coinciden · ${horaCorta(cierre.identidad_en)}` : `No coinciden: ${cierre.identidad_nota ?? ''}`)
                : 'Sin comprobar'}
              accion={editable ? (cierre.identidad_en ? 'Corregir' : 'Comprobar') : 'Ver'}>
              {cierre.identidad_en && cierre.identidad_foto && carga.enlaces[cierre.identidad_foto] && (
                <p><a href={carga.enlaces[cierre.identidad_foto]} target="_blank" rel="noreferrer">Ver foto del carnet</a></p>
              )}
              {editable && <ComprobacionPuerta asignacionId={c.id} misionId={c.mision_id} placa={c.vehiculo?.placa ?? null} chofer={chofer ?? null}
                ci={c.conductor?.ci ?? null} licencia={c.conductor?.licencia ?? null} verificar={verificarIdentidad} />}
            </Bloque>
          )}
          {cierre && !cancelado && (
            <Bloque id="paso-inspeccion" paso={paso('inspeccion')} titulo="Inspección del camión" subtitulo="Seis puntos de limpieza y estado, con fotos"
              resumen={aprobada ? 'Aprobada' : cierre.liberado_en ? `Liberado sin inspección${cierre.liberado_motivo ? `: ${cierre.liberado_motivo}` : ''}` : 'Pendiente'}
              accion="Ver">
              <InspeccionCamion cierre={cierre} misionId={c.mision_id} inspecciones={carga.inspecciones} puedeCargar={puedeCargar}
                esAdmin={permisos.esAdmin} obligatoria={carga.obligatoria} abierto sinCierre />
            </Bloque>
          )}
          {!cancelado && (
            <Bloque id="paso-lotes" paso={{ ...paso(paso('lotes').estado === 'hecho' ? 'balanza' : 'lotes'), estado: bloqueLotes }}
              titulo="Lotes y balanza" subtitulo="Qué lotes subieron al camión y el ticket de balanza"
              resumen={[
                lotes.length ? [...new Set(lotes.map((l) => l.lote))].join(' · ') : null,
                sacos ? `${sacos.esperados.toLocaleString('es-BO')} sacos` : null,
                c.ticket_balanza ? `ticket ${c.ticket_balanza}` : null,
                netoKg != null ? `${kg(netoKg)} neto` : null,
              ].filter(Boolean).join(' · ')}
              accion={editable ? 'Corregir' : 'Ver'}>
              {porPreparar && <p className="nota-estimado">Los lotes, el estibaje y la balanza de este camión se registran en <Link href="/almacen">Preparación y carga</Link>, con el lugar de donde sale cada saco.</p>}
              <CargaCamion camion={{ ...c, tramo: c.tramo ?? 1 }} misionId={c.mision_id} lotes={lotes} productos={productos}
                productoMision={c.mision?.producto_id ?? null} puedeEditar={puedeCargar && !porPreparar} tolerancia={tolerancia} abierto inventario={inventario} />
              {peso.datos.length > 0 && <p className="detalle control-peso">{peso.datos.join(' · ')}</p>}
              {!c.vehiculo?.peso_bruto_max_kg && enFabrica && (
                <p className="nota-estimado">Este camión no tiene peso bruto máximo: cárguelo en Catálogos → Vehículos{c.vehiculo?.configuracion ? ` (${textoConfiguracion(c.vehiculo.configuracion)})` : ''} para que la balanza avise el sobrepeso.</p>
              )}
            </Bloque>
          )}
          {cierre && !cancelado && (
            <Bloque id="paso-cierre" paso={paso('cierre')} titulo="Cerrar la carga" subtitulo="Precintos, conteo de sacos, cuadrilla, muestra y fotos" abierto>
              {cerrada ? (
                <div className="resumen-cierre">
                  <p className="cierre-listo">Carga cerrada {horaCorta(cierre.fin_carga)}</p>
                  <ul className="chips-precintos" aria-label="Precintos">
                    {precintos.length
                      ? precintos.map((p) => <li key={p.id}><strong>{p.numero}</strong> · {textoPosicion(p.posicion)}</li>)
                      : <li><strong>{cierre.precinto ?? 'Sin precinto'}</strong></li>}
                  </ul>
                  {c.sacos_contados != null && (
                    <p>Sacos contados: <strong>{c.sacos_contados.toLocaleString('es-BO')}</strong>
                      {c.sacos_rotos ? ` · ${c.sacos_rotos} rotos repuestos del lote ${c.lote_repuesto}` : ''}</p>
                  )}
                  <p>Cuadrilla de estiba: {c.cuadrilla
                    ? <><strong>{c.cuadrilla.nombre} ({c.cuadrilla.jefe})</strong>{c.relevo && <>, relevo de <strong>{c.relevo.nombre} ({c.relevo.jefe})</strong>
                        {' '}después de {(c.sacos_antes_relevo ?? 0).toLocaleString('es-BO')} sacos{c.relevo_en ? ` a las ${horaCorta(c.relevo_en)}` : ''}</>}</>
                    : <><strong className="texto-alerta">sin elegir</strong>{puedeCerrar && ' · elíjala en «Corregir el cierre» o en Almacén → Estiba'}</>}</p>
                  {marcados.length > 0 && (
                    <p>Trabajos adicionales: <strong>{textoTrabajos(marcados.map((m) => ({ nombre: catalogo.find((t) => t.id === m.trabajo_id)?.nombre ?? 'Trabajo',
                      unidad: catalogo.find((t) => t.id === m.trabajo_id)?.unidad ?? 'saco', cantidad: m.cantidad })))}</strong></p>
                  )}
                  <p>Muestra testigo: {cierre.muestra_codigo
                    ? <strong>{cierre.muestra_codigo}{cierre.muestra_descartada_en ? ' (descartada)' : ''}</strong>
                    : <strong className="texto-alerta">no se tomó</strong>}</p>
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
              {puedeCerrar && (cerrada
                ? <details className="agregar no-imprimir"><summary>Corregir el cierre</summary>{formularioCierre}</details>
                : formularioCierre)}
              {anular}
            </Bloque>
          )}
        </div>

        <aside className="lateral-ficha" aria-label="Resumen de la carga">
          <div className="tarjeta-resumen-pedido">
            <div className="cabeza-resumen cabeza-verde">
              <span>Resumen de la carga</span>
              <strong>{netoKg != null ? `${kg(netoKg)} neto` : kgLotes ? `${kg(kgLotes)} según lotes` : 'Sin pesar'}</strong>
              <small>{[producto, lotes.length ? textoUnidades(unidadesEstiba(estiba.lotes, null)) : null].filter(Boolean).join(' · ') || 'Sin lotes todavía'}</small>
            </div>
            <div className="cifras-resumen-ficha">
              <div><span>Según lotes</span><strong>{kgLotes ? kg(kgLotes) : '—'}</strong></div>
              <div><span>Diferencia</span><strong className={dif?.fuera ? 'texto-alerta' : 'texto-ok'}>{textoDiferencia(kgLotes, netoKg) ?? '—'}</strong></div>
            </div>
            <dl className="datos-resumen">
              {sacos && <div><dt>Sacos contados</dt><dd>{c.sacos_contados != null ? `${c.sacos_contados.toLocaleString('es-BO')} de ${sacos.esperados.toLocaleString('es-BO')}` : 'Al cerrar'}</dd></div>}
              <div><dt>Precintos</dt><dd>{precintos.length ? precintos.map((p) => p.numero).join(' · ') : cierre?.precinto ?? 'Al cerrar'}</dd></div>
              <div><dt>{c.relevo ? 'Cuadrillas' : 'Cuadrilla'}</dt><dd>{partesEstiba.length ? partesEstiba.map((x) => <span key={x.q.nombre} className="parte-estiba">{textoParte(x)}</span>) : 'Sin elegir'}</dd></div>
              {c.vehiculo?.peso_bruto_max_kg && <div><dt>Peso máx. del camión</dt><dd>{kg(Number(c.vehiculo.peso_bruto_max_kg))}</dd></div>}
              {c.peso_bruto_kg != null && <div><dt>Bruto en balanza</dt><dd>{kg(Number(c.peso_bruto_kg))}</dd></div>}
            </dl>
            {alertas.length
              ? <div className="nota-resumen alertas-ficha" role="alert"><Icono d={ICONO_ALERTA} /><ul>{alertas.map((a) => <li key={a}>{a}</li>)}</ul></div>
              : <p className="nota-resumen nota-ok"><Icono d={ICONO_ESCUDO} />{cerrada ? 'Sin alertas: carga cerrada en orden.' : 'Sin alertas por ahora.'}</p>}
            <div className="acciones-resumen no-imprimir">
              {accionCierre && <a className="boton" href="#paso-cierre"><Icono d={ICONO_CANDADO} />Ir a cerrar la carga</a>}
              {cerrada && <Link className="boton" href={`/almacen/${c.id}/empaque`}><Icono d={ICONO_DOCUMENTO} />Lista de empaque</Link>}
              {!cerrada && <Link className="boton secundario" href="/almacen">Volver a Almacén</Link>}
            </div>
          </div>
        </aside>
      </div>

      {accionCierre && (
        <div className="barra-ficha-movil no-imprimir">
          <p><strong>{[netoKg != null ? kg(netoKg) : null, sacos ? `${sacos.esperados.toLocaleString('es-BO')} sacos` : null].filter(Boolean).join(' · ') || 'Carga en curso'}</strong>
            <span className={alertas.length ? 'texto-alerta' : 'texto-ok'}>{alertas.length ? `${alertas.length} ${alertas.length === 1 ? 'alerta' : 'alertas'}` : 'Sin alertas'}</span></p>
          <a className="boton" href="#paso-cierre"><Icono d={ICONO_CANDADO} />Ir a cerrar la carga</a>
        </div>
      )}
    </section>
    </>
  );
}

const TEXTO_ESTADO_PASO: Record<EstadoPaso, string> = {
  hecho: 'hecho', actual: 'paso actual', pendiente: 'pendiente', error: 'con problema', omitido: 'pasado por alto',
};

/**
 * Un paso de la ficha. Hecho (o pasado por alto) queda plegado en una línea con su resumen y «Corregir»;
 * el actual se abre con borde dorado; los pendientes se ven atenuados.
 */
function Bloque({ id, paso, titulo, subtitulo, resumen, accion, abierto, children }: {
  id: string; paso: PasoFicha; titulo: string; subtitulo: string; resumen?: string; accion?: string; abierto?: boolean; children: React.ReactNode;
}) {
  const plegado = !abierto && (paso.estado === 'hecho' || paso.estado === 'omitido');
  if (plegado) {
    return (
      <details className={`bloque-paso plegado ${paso.estado}`} id={id}>
        <summary>
          <span className="marca-bloque" aria-hidden="true">{paso.estado === 'hecho' ? '✓' : '–'}</span>
          <strong>{titulo}</strong>
          <span className="resumen-bloque">{resumen}</span>
          {accion && <span className="accion-bloque">{accion}</span>}
        </summary>
        <div className="cuerpo-bloque">{children}</div>
      </details>
    );
  }
  return (
    <section className={`bloque-paso ${paso.estado}`} id={id} aria-labelledby={`${id}-titulo`}>
      <header className="cabeza-bloque">
        <span className="numero-bloque" aria-hidden="true">{paso.estado === 'hecho' ? '✓' : paso.estado === 'error' ? '!' : paso.numero}</span>
        <div><h2 id={`${id}-titulo`}>{titulo}</h2><p>{subtitulo}</p></div>
        {paso.estado === 'actual' && <span className="etiqueta-bloque">Paso actual</span>}
        {paso.estado === 'error' && <span className="etiqueta-bloque error">Revisar</span>}
      </header>
      {children}
    </section>
  );
}

const ICONO_TELEFONO = 'M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72c.13.96.36 1.9.7 2.81a2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45c.91.34 1.85.57 2.81.7A2 2 0 0 1 22 16.92z';
const ICONO_ALERTA = 'M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0zM12 9v4M12 17h.01';
const ICONO_ESCUDO = 'M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10zM9 12l2 2 4-4';
const ICONO_CANDADO = 'M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4';
const ICONO_DOCUMENTO = 'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M16 13H8M16 17H8';

function Icono({ d }: { d: string }) {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={d} />
    </svg>
  );
}
