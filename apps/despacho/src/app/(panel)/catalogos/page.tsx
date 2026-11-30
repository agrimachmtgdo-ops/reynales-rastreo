import { consultarPermisos } from '@/lib/permisosServidor';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import SelectorUbicacion from '@/componentes/SelectorUbicacion';
import SeccionOperadores from '@/componentes/SeccionOperadores';
import CamposProducto from '@/componentes/CamposProducto';
import CamposCliente from '@/componentes/CamposCliente';
import CamposTransportista from '@/componentes/CamposTransportista';
import CamposChofer from '@/componentes/CamposChofer';
import CamposVehiculo from '@/componentes/CamposVehiculo';
import PestanasCatalogo, { PESTANAS_CATALOGO, type PestanaCatalogo } from '@/componentes/PestanasCatalogo';
import { TIPO_DOCUMENTO } from '@/lib/documentos';
import { ReglasGenerales, RequisitosCliente, type Requisito } from '@/componentes/RequisitosDocumentos';
import {
  actualizarRegistro,
  alternarActivo,
  crearCliente,
  crearConductor,
  crearProducto,
  crearTransportista,
  crearUbicacion,
  crearVehiculo,
} from './acciones';

export const dynamic = 'force-dynamic';

type Pestana = Exclude<PestanaCatalogo, 'rutas' | 'politica' | 'tarifas'>;
const PESTANAS = PESTANAS_CATALOGO.filter((p): p is (typeof p & { id: Pestana }) => p.id !== 'rutas' && p.id !== 'politica' && p.id !== 'tarifas');
const TIPO_UBICACION: Record<string, string> = {
  fabrica: 'Fábrica',
  frontera: 'Frontera',
  destino: 'Destino',
  punto_ruta: 'Punto de ruta',
};
const TIPO_VEHICULO: Record<string, string> = { camion: 'Camión', trailer: 'Trailer', remolque: 'Remolque' };
const NOMBRE_PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile' };

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));
const nombreTransportista = (f: Fila) => (f.transportista as { razon_social: string } | null)?.razon_social ?? '';
/** Pestañas con formulario por secciones (título a la izquierda, campos a la derecha). */
const CON_SECCIONES: string[] = ['productos', 'clientes', 'transportistas', 'conductores', 'vehiculos'];

/** «9 activas: 2 fábricas, 4 fronteras y 3 destinos». */
function resumenUbicaciones(filas: Fila[]) {
  const activas = filas.filter((f) => f.activo !== false);
  const plural: Record<string, [string, string]> = {
    fabrica: ['fábrica', 'fábricas'], frontera: ['frontera', 'fronteras'], destino: ['destino', 'destinos'], punto_ruta: ['punto de ruta', 'puntos de ruta'],
  };
  const partes = Object.keys(plural)
    .map((t) => [t, activas.filter((f) => f.tipo === t).length] as const)
    .filter(([, n]) => n > 0)
    .map(([t, n]) => `${n} ${plural[t]![n === 1 ? 0 : 1]}`);
  const lista = partes.length > 1 ? `${partes.slice(0, -1).join(', ')} y ${partes.at(-1)}` : partes[0] ?? '';
  const inactivas = filas.length - activas.length;
  return `${activas.length} ${activas.length === 1 ? 'activa' : 'activas'}${lista ? `: ${lista}` : ''}${inactivas ? ` · ${inactivas} ${inactivas === 1 ? 'inactiva' : 'inactivas'}` : ''}`;
}

/** «2026-11-28» → «28/11/2026». */
const fechaCorta = (d?: string) => (d ? d.slice(0, 10).split('-').reverse().join('/') : '');

/** Documentos propios del cliente como etiquetas cortas: los tres primeros y «+N más». */
function EtiquetasDocumentos({ docs }: { docs: { nombre: string; requerido: boolean }[] }) {
  const ordenados = [...docs].sort((a, b) => Number(b.requerido) - Number(a.requerido));
  const visibles = ordenados.slice(0, 3);
  const resto = ordenados.slice(3);
  return (
    <span className="etiquetas-doc">
      {visibles.map((d) => (
        <span key={d.nombre} className={d.requerido ? 'etiqueta-doc' : 'etiqueta-doc sin'} title={d.requerido ? 'Se pide' : 'No se pide a este cliente'}>
          {d.requerido ? d.nombre : `Sin ${d.nombre.toLowerCase()}`}
        </span>
      ))}
      {resto.length > 0 && (
        <span className="etiqueta-doc mas" title={resto.map((d) => (d.requerido ? d.nombre : `Sin ${d.nombre.toLowerCase()}`)).join(', ')}>+{resto.length} más</span>
      )}
    </span>
  );
}

const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;

export default async function PaginaCatalogos({
  searchParams,
}: {
  searchParams: Promise<{ pestana?: string; editar?: string; guardado?: string }>;
}) {
  const sp = await searchParams;
  const pestana: Pestana = PESTANAS.some((p) => p.id === sp.pestana) ? (sp.pestana as Pestana) : 'clientes';
  const supabase = await crearClienteServidor();

  // Los transportistas se necesitan siempre (listas de choferes y vehículos).
  const consultas = {
    clientes: () => supabase.from('clientes').select('*').order('razon_social'),
    transportistas: () => supabase.from('transportistas').select('*').order('razon_social'),
    conductores: () => supabase.from('conductores').select('*, transportista:transportistas(razon_social)').order('activo', { ascending: false }).order('nombre'),
    vehiculos: () => supabase.from('vehiculos').select('*, transportista:transportistas(razon_social)').order('placa'),
    ubicaciones: () => supabase.from('ubicaciones').select('*').order('activo', { ascending: false }).order('tipo').order('nombre'),
    productos: () => supabase.from('productos').select('*').order('activo', { ascending: false }).order('nombre'),
  };
  const [{ data: filasData, error }, { data: transportistasData }, { data: porCorregirData }, { data: permisos }, { data: comercialesData }] = await Promise.all([
    consultas[pestana](),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
    supabase.rpc('telefonos_por_corregir'),
    consultarPermisos(supabase),
    supabase.rpc('comerciales'),
  ]);
  const esAdmin = permisos.esAdmin;
  // Ventana de recepción por cliente (entrega 6); no se muestra si falta la migración.
  const conVentana = pestana === 'clientes' && !(await supabase.from('clientes').select('ventana_desde').limit(1)).error;
  const hora = (f: Fila, k: string) => v(f, k)?.slice(0, 5);
  const comerciales = (comercialesData ?? []) as { id: string; nombre: string }[];
  const nombreComercial = (id: unknown) => comerciales.find((c) => c.id === id)?.nombre ?? '';
  // Teléfonos antiguos sin código de país que no se pudieron corregir solos.
  const porCorregir = ((porCorregirData ?? []) as { tabla: string; fila_id: string; nombre: string; valor: string }[]);
  const NOMBRE_TABLA: Record<string, string> = { clientes: 'Cliente', conductores: 'Chofer', transportistas: 'Transportista', misiones: 'Misión' };
  const enlaceCorregir = (t: { tabla: string; fila_id: string }) =>
    t.tabla === 'misiones' ? `/misiones/${t.fila_id}` : `/catalogos?pestana=${t.tabla}&editar=${t.fila_id}`;
  const filas = (filasData ?? []) as Fila[];
  // Uso de cada producto (pedidos y misiones que lo llevan), para saber qué se puede desactivar.
  const uso = new Map<string, { pedidos: number; misiones: number }>();
  if (pestana === 'productos') {
    const [{ data: ped }, { data: mis }] = await Promise.all([
      supabase.from('pedidos').select('producto_id').not('producto_id', 'is', null),
      supabase.from('misiones').select('producto_id').not('producto_id', 'is', null),
    ]);
    const sumar = (id: string, k: 'pedidos' | 'misiones') => {
      const u = uso.get(id) ?? { pedidos: 0, misiones: 0 };
      u[k] += 1;
      uso.set(id, u);
    };
    (ped ?? []).forEach((r) => sumar(String(r.producto_id), 'pedidos'));
    (mis ?? []).forEach((r) => sumar(String(r.producto_id), 'misiones'));
  }
  // Requisitos de documentos (entrega 3); vacío si la base aún no los tiene.
  const { data: requisitosData } = pestana === 'clientes'
    ? await supabase.from('requisitos_documentos').select('documento, momento, alcance, pais, cliente_id, requerido, activo').order('documento')
    : { data: null };
  const requisitos = (requisitosData ?? []) as Requisito[];
  const generales = requisitos.filter((r) => r.alcance !== 'cliente');
  const editaRequisitos = permisos.editaOperacion || permisos.esComercial;
  const activos = filas.filter((f) => f.activo !== false).length;
  const editando = sp.editar ? filas.find((f) => f.id === sp.editar) : undefined;
  const url = (extra = '') => `/catalogos?pestana=${pestana}${extra}`;
  const enlaceEditar = (f: Fila) => <Link href={url(`&editar=${f.id}`)} scroll>Editar</Link>;
  const botonActivo = (tabla: 'conductores' | 'ubicaciones' | 'productos', f: Fila) => (
    <form action={alternarActivo.bind(null, tabla, f.id, !f.activo)} style={{ display: 'inline' }}>
      <button className="enlace-boton">{f.activo ? 'Desactivar' : 'Activar'}</button>
    </form>
  );
  const claseFila = (f: Fila) => (f.activo === false ? 'inactivo' : undefined);

  // ---- Campos de cada formulario (sirven para agregar y para editar) ----
  const campos: Record<Pestana, (f?: Fila) => React.ReactNode> = {
    clientes: (f) => <CamposCliente f={f} conVentana={conVentana} comerciales={esAdmin ? comerciales : undefined} />,
    transportistas: (f) => <CamposTransportista f={f} />,
    conductores: (f) => <CamposChofer f={f} transportistas={(transportistasData ?? []) as { id: string; razon_social: string }[]} />,
    vehiculos: (f) => <CamposVehiculo f={f} transportistas={(transportistasData ?? []) as { id: string; razon_social: string }[]} />,
    ubicaciones: (f) => (
      <SelectorUbicacion
        nombre={v(f, 'nombre')}
        ciudad={v(f, 'ciudad')}
        pais={v(f, 'pais') ?? 'BO'}
        tipo={v(f, 'tipo') ?? 'destino'}
        tipos={TIPO_UBICACION}
        lat={v(f, 'lat')}
        lon={v(f, 'lon')}
        radio={f ? (v(f, 'radio_m') ?? '500') : undefined}
        otras={filas
          .filter((u) => u.activo !== false && u.id !== f?.id && u.lat != null && u.lon != null)
          .map((u) => ({ id: String(u.id), nombre: String(u.nombre), lat: Number(u.lat), lon: Number(u.lon), radio_m: Number(u.radio_m ?? 500) }))}
      />
    ),
    productos: (f) => <CamposProducto f={f} />,
  };

  const crear = { clientes: crearCliente, transportistas: crearTransportista, conductores: crearConductor, vehiculos: crearVehiculo, ubicaciones: crearUbicacion, productos: crearProducto }[pestana];
  const singular = { clientes: 'cliente', transportistas: 'transportista', conductores: 'chofer', vehiculos: 'vehículo', ubicaciones: 'ubicación', productos: 'producto' }[pestana];

  // ---- Tabla de cada catálogo ----
  const tablas: Record<Pestana, React.ReactNode> = {
    clientes: (
      <div className="tabla-desplazable"><table>
        <thead><tr><th>Razón social</th><th>NIT/RUC</th><th>País</th><th>WhatsApp</th><th>Comercial</th>{conVentana && <th>Ventana</th>}<th>Documentos propios</th><th></th></tr></thead>
        <tbody>{filas.map((c) => {
          const propios = requisitos.filter((r) => r.cliente_id === c.id);
          return (
            <tr key={c.id}><td><strong>{v(c, 'razon_social')}</strong></td><td>{v(c, 'nit_ruc')}</td><td>{v(c, 'pais')}</td><td className="celda-telefono">{v(c, 'whatsapp')}</td><td>{nombreComercial(c.comercial_id)}</td>
              {conVentana && <td className="celda-telefono">{c.ventana_desde ? `${hora(c, 'ventana_desde')}–${hora(c, 'ventana_hasta')}` : <span className="vacio">Todo el día</span>}</td>}
              <td>{propios.length ? <EtiquetasDocumentos docs={propios.map((r) => ({ nombre: TIPO_DOCUMENTO[r.documento] ?? r.documento, requerido: r.requerido }))} /> : <span className="vacio">—</span>}</td>
              <td className="acciones">{enlaceEditar(c)}</td></tr>
          );
        })}</tbody>
      </table></div>
    ),
    transportistas: (
      <div className="tabla-desplazable"><table>
        <thead><tr><th>Transportista</th><th>NIT</th><th>Teléfono</th><th>Condiciones aceptadas</th><th></th></tr></thead>
        <tbody>{filas.map((t) => (
          <tr key={t.id}>
            <td><strong>{v(t, 'razon_social')}</strong>{v(t, 'contacto') && <span className="sub-celda">{v(t, 'contacto')}</span>}</td>
            <td>{v(t, 'nit') ?? <span className="vacio">—</span>}</td>
            <td className="celda-telefono">{v(t, 'telefono') ?? <span className="etiqueta-estado alerta">Sin teléfono</span>}</td>
            <td>{t.clausula_rastreo_aceptada_en
              ? <span className="etiqueta-estado ok">Aceptó el {fechaCorta(v(t, 'clausula_rastreo_aceptada_en'))}</span>
              : <span className="etiqueta-estado pendiente">Pendiente</span>}</td>
            <td className="acciones">{enlaceEditar(t)}</td>
          </tr>
        ))}</tbody>
      </table></div>
    ),
    conductores: (
      <div className="tabla-desplazable"><table>
        <thead><tr><th>Chofer</th><th>Transportista</th><th>Teléfono</th><th>Estado</th><th></th></tr></thead>
        <tbody>{filas.map((c) => (
          <tr key={c.id} className={claseFila(c)}>
            <td><strong>{v(c, 'nombre')}</strong>{v(c, 'licencia') && <span className="sub-celda">Licencia {v(c, 'licencia')}</span>}</td>
            <td>{nombreTransportista(c)}</td>
            <td className="celda-telefono">{v(c, 'telefono') ?? <span className="etiqueta-estado alerta" title="No se le puede enviar la invitación del viaje">Sin WhatsApp</span>}</td>
            <td>{c.activo ? <span className="etiqueta-estado ok">Activo</span> : <span className="etiqueta-estado gris">Inactivo</span>}</td>
            <td className="acciones">{enlaceEditar(c)} {botonActivo('conductores', c)}</td>
          </tr>
        ))}</tbody>
      </table></div>
    ),
    vehiculos: (
      <div className="tabla-desplazable"><table>
        <thead><tr><th>Placa</th><th>Tipo</th><th>Marca y modelo</th><th>Color</th><th>Capacidad</th><th>Transportista</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{filas.map((x) => (
          <tr key={x.id}>
            <td><span className="placa-tabla">{v(x, 'placa')}</span></td>
            <td>{x.tipo ? TIPO_VEHICULO[String(x.tipo)] ?? v(x, 'tipo') : <span className="vacio">—</span>}</td>
            <td>{v(x, 'marca') || v(x, 'modelo') ? [v(x, 'marca'), v(x, 'modelo')].filter(Boolean).join(' · ') : <span className="vacio">—</span>}</td>
            <td>{v(x, 'color') ?? <span className="vacio">—</span>}</td>
            <td className="celda-telefono">{x.capacidad_tn ? `${Number(x.capacidad_tn).toLocaleString('es-BO')} t` : <span className="vacio">—</span>}</td>
            <td>{nombreTransportista(x)}</td><td className="acciones">{enlaceEditar(x)}</td>
          </tr>
        ))}</tbody>
      </table></div>
    ),
    ubicaciones: (
      <div className="tabla-desplazable"><table>
        <thead><tr><th>Ubicación</th><th>Tipo</th><th>Ciudad</th><th>Radio de llegada</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{filas.map((u) => (
          <tr key={u.id} className={claseFila(u)}>
            <td><strong>{v(u, 'nombre')}</strong>{(u.lat == null || u.lon == null) && <span className="sub-celda"><span className="etiqueta-estado alerta">Sin punto en el mapa</span></span>}</td>
            <td><span className={`tipo-ubicacion ${String(u.tipo)}`}>{TIPO_UBICACION[String(u.tipo)] ?? v(u, 'tipo')}</span></td>
            <td>{v(u, 'ciudad') ?? <span className="vacio">—</span>}<span className="sub-celda">{NOMBRE_PAIS[String(u.pais)] ?? v(u, 'pais')}</span></td>
            <td className="celda-telefono">{u.radio_m != null ? `${Number(u.radio_m).toLocaleString('es-BO')} m` : <span className="vacio">—</span>}</td>
            <td>{u.activo ? <span className="etiqueta-estado ok">Activa</span> : <span className="etiqueta-estado gris">Inactiva</span>}</td>
            <td className="acciones">{enlaceEditar(u)} {botonActivo('ubicaciones', u)}</td>
          </tr>
        ))}</tbody>
      </table></div>
    ),
    productos: (
      <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
        <thead><tr><th>Producto</th><th>Presentación</th><th>Partida arancelaria</th><th>Uso</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{filas.map((x) => {
          const u = uso.get(x.id);
          return (
            <tr key={x.id} className={claseFila(x)}>
              <td data-etiqueta="Producto">
                <strong className="nombre-catalogo">{v(x, 'nombre')}</strong>
                {x.codigo ? <span className="codigo-catalogo">{v(x, 'codigo')}</span> : null}
              </td>
              <td data-etiqueta="Presentación">{v(x, 'presentacion') ?? <span className="vacio">Sin indicar</span>}</td>
              <td data-etiqueta="Partida" className="cifra-tabla">{v(x, 'partida_arancelaria') ?? <span className="vacio">—</span>}</td>
              <td data-etiqueta="Uso">{u
                ? <span className="uso-producto">{[u.pedidos && `${u.pedidos} ${u.pedidos === 1 ? 'pedido' : 'pedidos'}`, u.misiones && `${u.misiones} ${u.misiones === 1 ? 'misión' : 'misiones'}`].filter(Boolean).join(' · ')}</span>
                : <span className="vacio">Sin uso aún</span>}</td>
              <td data-etiqueta="Estado"><span className={`etiqueta ${x.activo ? 'activo' : 'inactivo'}`}>{x.activo ? 'Activo' : 'Inactivo'}</span></td>
              <td className="acciones">{enlaceEditar(x)} {botonActivo('productos', x)}</td>
            </tr>
          );
        })}</tbody>
      </table></div>
    ),
  };

  return (
    <>
      <h1>Catálogos</h1>
      <PestanasCatalogo activa={pestana} />
      {porCorregir.length > 0 && (
        <div className="lista-telefonos" role="status">
          <strong>Teléfonos para corregir ({porCorregir.length}):</strong> no tienen código de país y el sistema no puede deducirlo.
          Mientras tanto no se arma el enlace de WhatsApp.
          <ul>
            {porCorregir.map((t) => (
              <li key={`${t.tabla}-${t.fila_id}`}>
                {NOMBRE_TABLA[t.tabla] ?? t.tabla} <strong>{t.nombre}</strong>: {t.valor} · <Link href={enlaceCorregir(t)}>Corregir</Link>
              </li>
            ))}
          </ul>
        </div>
      )}

      <section className="tarjeta">
        {sp.guardado && !editando && <div role="status" className="mensaje-ok">Cambios guardados.</div>}
        {error && <div className="mensaje-error">No se pudo cargar la lista: {error.message}</div>}

        {pestana === 'ubicaciones' && !editando && (
          <div className="cabecera-catalogo">
            <div>
              <h2>Ubicaciones</h2>
              <p>{resumenUbicaciones(filas)}. Al entrar en el radio de llegada, el sistema marca la llegada del camión.</p>
            </div>
          </div>
        )}
        {pestana === 'productos' && (
          <div className="cabecera-catalogo">
            <div>
              <h2>Productos</h2>
              <p>{activos} {activos === 1 ? 'activo' : 'activos'}{filas.length > activos ? ` · ${filas.length - activos} inactivo${filas.length - activos === 1 ? '' : 's'}` : ''}. Se eligen en pedidos y misiones y agrupan los reportes.</p>
            </div>
          </div>
        )}
        {editando ? (
          <div className={CON_SECCIONES.includes(pestana) ? 'edicion panel-edicion' : 'edicion'}>
            <h2>Editar {singular}{pestana === 'productos' ? ` · ${v(editando, 'nombre')}` : pestana === 'clientes' || pestana === 'transportistas' ? ` · ${v(editando, 'razon_social')}` : pestana === 'conductores' ? ` · ${v(editando, 'nombre')}` : pestana === 'vehiculos' ? ` · ${v(editando, 'placa')}` : pestana === 'ubicaciones' ? ` · ${v(editando, 'nombre')}` : ''}</h2>
            <FormularioCatalogo
              key={editando.id}
              accion={actualizarRegistro.bind(null, pestana, editando.id)}
              boton="Guardar cambios"
              cancelar={url()}
              secciones={CON_SECCIONES.includes(pestana)}
            >
              {campos[pestana](editando)}
            </FormularioCatalogo>
            {pestana === 'productos' && (
              <p className="ayuda">Cambiar el nombre no altera los pedidos y misiones ya guardados: siguen enlazados a este producto.</p>
            )}
            {pestana === 'clientes' && requisitosData && (
              <RequisitosCliente
                clienteId={editando.id}
                requisitos={requisitos.filter((r) => r.cliente_id === editando.id)}
                generales={generales}
                puedeEditar={editaRequisitos}
              />
            )}
          </div>
        ) : pestana === 'clientes' ? (
          <details className="agregar panel-nuevo" open={filas.length === 0}>
            <summary>
              <span className="si-cerrado">+ Agregar cliente</span>
              <span className="si-abierto"><strong>Nuevo cliente</strong><span>Los documentos propios del cliente se configuran después, al editarlo.</span></span>
            </summary>
            <FormularioCatalogo accion={crear} boton="Guardar cliente" secciones>
              {campos.clientes()}
            </FormularioCatalogo>
          </details>
        ) : pestana === 'transportistas' ? (
          <details className="agregar panel-nuevo" open={filas.length === 0}>
            <summary>
              <span className="si-cerrado">+ Agregar transportista</span>
              <span className="si-abierto"><strong>Nuevo transportista</strong><span>Sus choferes y camiones se registran después, en las pestañas Choferes y Vehículos.</span></span>
            </summary>
            <FormularioCatalogo accion={crear} boton="Guardar transportista" secciones>
              {campos.transportistas()}
            </FormularioCatalogo>
          </details>
        ) : pestana === 'conductores' || pestana === 'vehiculos' ? (
          <details className="agregar panel-nuevo" open={filas.length === 0}>
            <summary>
              <span className="si-cerrado">+ Agregar {singular}</span>
              <span className="si-abierto"><strong>Nuevo {singular}</strong><span>{pestana === 'conductores'
                ? 'Un chofer que ya hizo viajes no se borra: se desactiva y deja de ofrecerse al armar misiones.'
                : 'Si el transportista aún no existe, regístrelo primero en la pestaña Transportistas.'}</span></span>
            </summary>
            <FormularioCatalogo accion={crear} boton={`Guardar ${singular}`} secciones>
              {campos[pestana]()}
            </FormularioCatalogo>
          </details>
        ) : pestana === 'productos' ? (
          <details className="agregar panel-nuevo" open={filas.length === 0}>
            <summary>
              <span className="si-cerrado">+ Agregar producto</span>
              <span className="si-abierto"><strong>Nuevo producto</strong><span>Un producto usado no se borra: se desactiva y deja de ofrecerse en las listas.</span></span>
            </summary>
            <FormularioCatalogo accion={crear} boton="Guardar producto" secciones>
              {campos.productos()}
            </FormularioCatalogo>
          </details>
        ) : (
          <details className="agregar panel-nuevo" open={filas.length === 0}>
            <summary>
              <span className="si-cerrado">+ Agregar ubicación</span>
              <span className="si-abierto"><strong>Nueva ubicación</strong><span>Busque el lugar, marque el punto exacto en el mapa y revise el radio de llegada.</span></span>
            </summary>
            <FormularioCatalogo accion={crear} boton="Guardar ubicación">
              {campos.ubicaciones()}
            </FormularioCatalogo>
          </details>
        )}
        {pestana === 'clientes' && esAdmin && requisitosData && !editando && <ReglasGenerales generales={generales} />}

        {filas.length === 0 ? <p className="vacio-catalogo">Todavía no hay registros. Use «Agregar {singular}».</p> : tablas[pestana]}
      </section>
      {pestana === 'transportistas' && <SeccionOperadores transportistas={transportistasData ?? []} />}
    </>
  );
}
