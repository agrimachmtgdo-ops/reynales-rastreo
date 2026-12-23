import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import { documentoConNumero, nombrePais, PAISES_DESTINO } from '@/lib/paises';
import { consultarPermisos } from '@/lib/permisosServidor';
import { textoDiasRecepcion } from '@/lib/nuevoPedido';
import Link from 'next/link';
import BotonActivo from '@/componentes/BotonActivo';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioCatalogo, { type ConfigResumen } from '@/componentes/FormularioCatalogo';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import SelectorUbicacion from '@/componentes/SelectorUbicacion';
import SeccionOperadores from '@/componentes/SeccionOperadores';
import CamposProducto from '@/componentes/CamposProducto';
import CamposCliente from '@/componentes/CamposCliente';
import ContactosCliente from '@/componentes/ContactosCliente';
import CamposTransportista from '@/componentes/CamposTransportista';
import CamposChofer from '@/componentes/CamposChofer';
import CamposVehiculo from '@/componentes/CamposVehiculo';
import CabeceraCatalogo, { PESTANAS_CATALOGO, type PestanaCatalogo } from '@/componentes/CabeceraCatalogo';
import { TIPO_DOCUMENTO } from '@/lib/documentos';
import { inicialesCliente, tono } from '@/lib/pedidos';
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

type Pestana = Exclude<PestanaCatalogo, 'rutas' | 'politica' | 'tarifas' | 'proveedores' | 'materias' | 'lineas' | 'equipos' | 'silos' | 'motivos' | 'turnos' | 'jefes' | 'personal' | 'alarmas' | 'cuentas'>;
const PESTANAS = PESTANAS_CATALOGO.filter((p): p is (typeof p & { id: Pestana }) => p.href.startsWith('/catalogos?pestana='));
const TIPO_UBICACION: Record<string, string> = {
  fabrica: 'Fábrica',
  frontera: 'Frontera',
  destino: 'Destino',
  punto_ruta: 'Punto de ruta',
};
const TIPO_VEHICULO: Record<string, string> = { camion: 'Camión', trailer: 'Trailer', remolque: 'Remolque' };

/** Título, descripción y nombre en singular de cada pestaña. */
const TEXTO: Record<Pestana, { titulo: string; descripcion: string; singular: string; nuevo: string; buscar: string }> = {
  clientes: {
    titulo: 'Clientes', singular: 'cliente', nuevo: 'Nuevo cliente',
    descripcion: 'Empresas que reciben la carga: datos, contacto, horario de recepción y documentos que exigen.',
    buscar: 'Buscar por razón social, NIT/RUC o contacto',
  },
  productos: {
    titulo: 'Productos', singular: 'producto', nuevo: 'Nuevo producto',
    descripcion: 'Lo que se despacha. Se elige en pedidos y misiones y agrupa los reportes.',
    buscar: 'Buscar por nombre, código o partida',
  },
  transportistas: {
    titulo: 'Transportistas', singular: 'transportista', nuevo: 'Nuevo transportista',
    descripcion: 'Empresas contratadas para el flete, con sus choferes, camiones y la cláusula de rastreo aceptada.',
    buscar: 'Buscar por razón social, NIT o contacto',
  },
  conductores: {
    titulo: 'Choferes', singular: 'chofer', nuevo: 'Nuevo chofer',
    descripcion: 'Quienes manejan los camiones. Reciben por WhatsApp la invitación de cada viaje.',
    buscar: 'Buscar por nombre, licencia o teléfono',
  },
  vehiculos: {
    titulo: 'Vehículos', singular: 'vehículo', nuevo: 'Nuevo vehículo',
    descripcion: 'Camiones, trailers y remolques de cada transportista, con su capacidad de carga.',
    buscar: 'Buscar por placa, marca o modelo',
  },
  ubicaciones: {
    titulo: 'Ubicaciones', singular: 'ubicación', nuevo: 'Nueva ubicación',
    descripcion: 'Fábricas, fronteras y destinos. Al entrar en el radio de llegada, el sistema marca la llegada del camión.',
    buscar: 'Buscar por nombre o ciudad',
  },
};

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));
const nombreTransportista = (f: Fila) => (f.transportista as { razon_social: string } | null)?.razon_social ?? '';
/** Pestañas con formulario por secciones (título a la izquierda, campos a la derecha). */
const CON_SECCIONES: string[] = ['productos', 'clientes', 'transportistas', 'conductores', 'vehiculos', 'ubicaciones'];
/** Pestañas que tienen columna «activo» (las demás no se desactivan). */
const CON_ACTIVO: string[] = ['conductores', 'ubicaciones', 'productos'];

/** «2026-11-28» → «28/11/2026». */
const fechaCorta = (d?: string) => (d ? d.slice(0, 10).split('-').reverse().join('/') : '');
/** «+51927761192» → «+51 927 761 192» (solo para leer mejor). */
function telefonoLegible(t?: string) {
  if (!t) return t;
  const m = /^(\+(?:591|51|56|54|55|595|598|1))(\d+)$/.exec(t.replace(/\s+/g, ''));
  if (!m) return t;
  return `${m[1]} ${m[2]!.replace(/(\d{3})(?=\d{3,})/g, '$1 ')}`;
}
/** Texto sin acentos y en minúsculas para buscar. */
const normal = (t: unknown) => String(t ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
const plural = (n: number, uno: string, varios: string) => `${n.toLocaleString('es-BO')} ${n === 1 ? uno : varios}`;

/** Documentos propios del cliente como etiquetas cortas: los dos primeros y «+N». */
function EtiquetasDocumentos({ docs }: { docs: { nombre: string; requerido: boolean }[] }) {
  const ordenados = [...docs].sort((a, b) => Number(b.requerido) - Number(a.requerido));
  const visibles = ordenados.slice(0, 2);
  const resto = ordenados.slice(2);
  return (
    <span className="etiquetas-doc">
      {visibles.map((d) => (
        <span key={d.nombre} className={d.requerido ? 'etiqueta-doc' : 'etiqueta-doc sin'} title={d.requerido ? 'Se pide' : 'No se pide a este cliente'}>
          {d.requerido ? d.nombre : `Sin ${d.nombre.toLowerCase()}`}
        </span>
      ))}
      {resto.length > 0 && (
        <span className="etiqueta-doc mas" title={resto.map((d) => (d.requerido ? d.nombre : `Sin ${d.nombre.toLowerCase()}`)).join(', ')}>+{resto.length}</span>
      )}
    </span>
  );
}

/** Ícono de trazo (24×24) que acompaña a un texto; no se lee en voz alta. */
function Icono({ d, tamano = 18 }: { d: string; tamano?: number }) {
  return (
    <svg viewBox="0 0 24 24" width={tamano} height={tamano} fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
const LAPIZ = 'M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z';

type Cifra = { titulo: string; valor: string; detalle: string; destacada?: boolean };
type Filtros = { q?: string; pais?: string; comercial?: string; transportista?: string; tipo?: string; estado?: string };

export default async function PaginaCatalogos({
  searchParams,
}: {
  searchParams: Promise<{ pestana?: string; editar?: string; guardado?: string; nuevo?: string } & Filtros>;
}) {
  const sp = await searchParams;
  const pestana: Pestana = PESTANAS.some((p) => p.id === sp.pestana) ? (sp.pestana as Pestana) : 'clientes';
  const sinAcceso = await avisoSinAcceso(`/catalogos?pestana=${pestana}`);
  if (sinAcceso) return sinAcceso;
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
  const transportistas = (transportistasData ?? []) as { id: string; razon_social: string }[];
  // Ventana de recepción por cliente (entrega 6); no se muestra si falta la migración.
  const conVentana = pestana === 'clientes' && !(await supabase.from('clientes').select('ventana_desde').limit(1)).error;
  // Días de recepción (Nuevo pedido · paso 3); no se muestran si falta la migración.
  const conDias = pestana === 'clientes' && !(await supabase.from('clientes').select('dias_recepcion').limit(1)).error;
  const conDireccion = pestana === 'clientes' && !(await supabase.from('clientes').select('direccion').limit(1)).error;
  // Ficha con ciudad (2026-12-12): el campo no se muestra si falta la migración.
  const conCiudad = conDireccion && !(await supabase.from('clientes').select('ciudad').limit(1)).error;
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
  // Flota de cada transportista (choferes activos y vehículos).
  const flota = new Map<string, { choferes: number; vehiculos: number }>();
  if (pestana === 'transportistas') {
    const [{ data: cho }, { data: veh }] = await Promise.all([
      supabase.from('conductores').select('transportista_id').eq('activo', true),
      supabase.from('vehiculos').select('transportista_id'),
    ]);
    const sumar = (id: unknown, k: 'choferes' | 'vehiculos') => {
      if (id == null) return;
      const f = flota.get(String(id)) ?? { choferes: 0, vehiculos: 0 };
      f[k] += 1;
      flota.set(String(id), f);
    };
    (cho ?? []).forEach((r) => sumar(r.transportista_id, 'choferes'));
    (veh ?? []).forEach((r) => sumar(r.transportista_id, 'vehiculos'));
  }
  // Requisitos de documentos (entrega 3); vacío si la base aún no los tiene.
  const { data: requisitosData } = pestana === 'clientes'
    ? await supabase.from('requisitos_documentos').select('documento, momento, alcance, pais, cliente_id, requerido, activo').order('documento')
    : { data: null };
  const requisitos = (requisitosData ?? []) as Requisito[];
  const generales = requisitos.filter((r) => r.alcance !== 'cliente');
  const editaRequisitos = permisos.editaOperacion || permisos.esComercial;
  const texto = TEXTO[pestana];
  const editando = sp.editar ? filas.find((f) => f.id === sp.editar) : undefined;
  const creando = !editando && sp.nuevo === '1';

  // ---- Filtros (búsqueda y listas), aplicados sobre la lista ya cargada ----
  const filtros: Filtros = { q: sp.q?.trim() || undefined, pais: sp.pais || undefined, comercial: sp.comercial || undefined, transportista: sp.transportista || undefined, tipo: sp.tipo || undefined, estado: sp.estado || undefined };
  const estado = CON_ACTIVO.includes(pestana) ? (filtros.estado === 'todos' || filtros.estado === 'inactivos' ? filtros.estado : 'activos')
    : pestana === 'transportistas' && filtros.estado === 'pendiente' ? 'pendiente' : 'todos';
  const textoBusqueda: Record<Pestana, (f: Fila) => string> = {
    clientes: (f) => [f.razon_social, f.nit_ruc, f.contacto, f.whatsapp, f.correo].join(' '),
    productos: (f) => [f.nombre, f.codigo, f.presentacion, f.partida_arancelaria].join(' '),
    transportistas: (f) => [f.razon_social, f.nit, f.contacto, f.telefono].join(' '),
    conductores: (f) => [f.nombre, f.licencia, f.telefono, nombreTransportista(f)].join(' '),
    vehiculos: (f) => [f.placa, f.marca, f.modelo, f.color, nombreTransportista(f)].join(' '),
    ubicaciones: (f) => [f.nombre, f.ciudad].join(' '),
  };
  const buscado = normal(filtros.q);
  const visibles = filas.filter((f) => {
    if (buscado && !normal(textoBusqueda[pestana](f)).includes(buscado)) return false;
    if (filtros.pais && (pestana === 'clientes' || pestana === 'ubicaciones') && f.pais !== filtros.pais) return false;
    if (filtros.comercial && pestana === 'clientes') {
      if (filtros.comercial === 'sin' ? f.comercial_id != null : f.comercial_id !== filtros.comercial) return false;
    }
    if (filtros.transportista && (pestana === 'conductores' || pestana === 'vehiculos') && f.transportista_id !== filtros.transportista) return false;
    if (filtros.tipo && (pestana === 'vehiculos' || pestana === 'ubicaciones') && f.tipo !== filtros.tipo) return false;
    if (CON_ACTIVO.includes(pestana)) {
      if (estado === 'activos' && f.activo === false) return false;
      if (estado === 'inactivos' && f.activo !== false) return false;
    }
    if (estado === 'pendiente' && f.clausula_rastreo_aceptada_en) return false;
    return true;
  });
  const hayFiltros = Boolean(filtros.q || filtros.pais || filtros.comercial || filtros.transportista || filtros.tipo || (filtros.estado && filtros.estado !== 'activos'));

  /** Enlace a esta pestaña conservando los filtros (y cambiando los indicados). */
  const url = (cambios: Partial<Record<string, string | undefined>> = {}) => {
    const p = new URLSearchParams({ pestana });
    const todo = { ...filtros, ...cambios };
    for (const [k, val] of Object.entries(todo)) if (val) p.set(k, val);
    return `/catalogos?${p.toString()}`;
  };
  const urlLimpia = (extra = '') => `/catalogos?pestana=${pestana}${extra}`;
  const enlaceEditar = (f: Fila, nombre: string) => (
    <Link href={urlLimpia(`&editar=${f.id}`)} className="boton secundario boton-chico boton-editar" aria-label={`Editar ${nombre}`}>
      <Icono d={LAPIZ} tamano={16} /><span>Editar</span>
    </Link>
  );
  const QUE_ACTIVO = {
    conductores: ['al chofer', 'Ya no aparecerá al asignar choferes a misiones nuevas.'],
    ubicaciones: ['la ubicación', 'Ya no aparecerá al elegir origen, destino o paradas.'],
    productos: ['el producto', 'Ya no aparecerá al armar pedidos, cotizaciones ni cargas nuevas.'],
  } as const;
  const botonActivo = (tabla: 'conductores' | 'ubicaciones' | 'productos', f: Fila, nombre: string) => (
    <BotonActivo accion={alternarActivo.bind(null, tabla, f.id, !f.activo)} activo={Boolean(f.activo)}
      nombre={`${QUE_ACTIVO[tabla][0]} «${nombre}»`} consecuencia={QUE_ACTIVO[tabla][1]} />
  );
  const claseFila = (f: Fila) => (f.activo === false ? 'inactivo' : undefined);
  const chipPais = (p: unknown) => p ? <span className={`chip-pais pais-${String(p).toLowerCase()}`}>{String(p)}</span> : null;

  // ---- Cifras de cada pestaña ----
  const activas = filas.filter((f) => f.activo !== false);
  const porPais = (lista: Fila[]) => Object.entries(lista.reduce<Record<string, number>>((a, f) => { const p = String(f.pais ?? ''); if (p) a[p] = (a[p] ?? 0) + 1; return a; }, {}))
    .sort((a, b) => b[1] - a[1]).map(([p, n]) => `${n} en ${nombrePais(p)}`).join(' · ');
  const cifras: Record<Pestana, () => Cifra[]> = {
    clientes: () => {
      const conDocs = new Set(requisitos.filter((r) => r.cliente_id).map((r) => r.cliente_id)).size;
      const incompletos = filas.filter((f) => !f.whatsapp || !f.comercial_id).length;
      return [
        { titulo: 'Clientes', valor: String(filas.length), detalle: porPais(filas) || 'sin clientes aún' },
        { titulo: 'Con horario fijo', valor: String(filas.filter((f) => f.ventana_desde).length), detalle: 'el resto recibe todo el día' },
        { titulo: 'Documentos propios', valor: String(conDocs), detalle: 'clientes con exigencias extra' },
        { titulo: 'Datos por completar', valor: String(incompletos), detalle: 'sin WhatsApp o sin comercial', destacada: true },
      ];
    },
    productos: () => {
      const usados = activas.filter((f) => uso.has(f.id)).length;
      return [
        { titulo: 'Productos activos', valor: String(activas.length), detalle: 'se ofrecen en pedidos y misiones' },
        { titulo: 'Inactivos', valor: String(filas.length - activas.length), detalle: 'ya no se ofrecen' },
        { titulo: 'Con uso', valor: String(usados), detalle: 'en pedidos o misiones' },
        { titulo: 'Sin partida', valor: String(activas.filter((f) => !f.partida_arancelaria).length), detalle: 'falta la partida arancelaria', destacada: true },
      ];
    },
    transportistas: () => {
      const choferes = [...flota.values()].reduce((s, f) => s + f.choferes, 0);
      const vehiculos = [...flota.values()].reduce((s, f) => s + f.vehiculos, 0);
      const aceptaron = filas.filter((f) => f.clausula_rastreo_aceptada_en).length;
      return [
        { titulo: 'Transportistas', valor: String(filas.length), detalle: `${plural(choferes, 'chofer', 'choferes')} · ${plural(vehiculos, 'vehículo', 'vehículos')}` },
        { titulo: 'Cláusula aceptada', valor: `${aceptaron} de ${filas.length}`, detalle: 'condición para rastrear sus viajes' },
        { titulo: 'Sin flota', valor: String(filas.filter((f) => !flota.has(f.id)).length), detalle: 'sin choferes ni vehículos' },
        { titulo: 'Por completar', valor: String(filas.filter((f) => !f.telefono || !f.clausula_rastreo_aceptada_en).length), detalle: 'sin teléfono o sin cláusula', destacada: true },
      ];
    },
    conductores: () => [
      { titulo: 'Choferes activos', valor: String(activas.length), detalle: 'se ofrecen al armar misiones' },
      { titulo: 'Inactivos', valor: String(filas.length - activas.length), detalle: 'ya no se ofrecen' },
      { titulo: 'Con licencia', valor: String(activas.filter((f) => f.licencia).length), detalle: 'número de licencia anotado' },
      { titulo: 'Sin WhatsApp', valor: String(activas.filter((f) => !f.telefono).length), detalle: 'no reciben la invitación del viaje', destacada: true },
    ],
    vehiculos: () => {
      const capacidad = filas.reduce((s, f) => s + Number(f.capacidad_tn ?? 0), 0);
      return [
        { titulo: 'Vehículos', valor: String(filas.length), detalle: Object.entries(TIPO_VEHICULO).map(([k, n]) => [n, filas.filter((f) => f.tipo === k).length] as const).filter(([, c]) => c).map(([n, c]) => `${c} ${n.toLowerCase()}`).join(' · ') || 'sin tipo indicado' },
        { titulo: 'Capacidad total', valor: `${capacidad.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t`, detalle: 'suma de las capacidades' },
        { titulo: 'Transportistas', valor: String(new Set(filas.map((f) => f.transportista_id).filter(Boolean)).size), detalle: 'con vehículos registrados' },
        { titulo: 'Por completar', valor: String(filas.filter((f) => !f.tipo || !f.capacidad_tn).length), detalle: 'sin tipo o sin capacidad', destacada: true },
      ];
    },
    ubicaciones: () => [
      { titulo: 'Ubicaciones activas', valor: String(activas.length), detalle: porPais(activas) || 'sin ubicaciones aún' },
      { titulo: 'Fábricas y fronteras', valor: String(activas.filter((f) => f.tipo === 'fabrica' || f.tipo === 'frontera').length), detalle: `${activas.filter((f) => f.tipo === 'fabrica').length} fábricas · ${activas.filter((f) => f.tipo === 'frontera').length} fronteras` },
      { titulo: 'Destinos', valor: String(activas.filter((f) => f.tipo === 'destino').length), detalle: `${activas.filter((f) => f.tipo === 'punto_ruta').length} puntos de ruta además` },
      { titulo: 'Sin punto en el mapa', valor: String(activas.filter((f) => f.lat == null || f.lon == null).length), detalle: 'no marcan la llegada', destacada: true },
    ],
  };

  // ---- Campos de cada formulario (sirven para agregar y para editar) ----
  const campos: Record<Pestana, (f?: Fila) => React.ReactNode> = {
    clientes: (f) => <CamposCliente f={f} conVentana={conVentana} conDias={conDias} conDireccion={conDireccion} conCiudad={conCiudad} comerciales={esAdmin ? comerciales : undefined} />,
    transportistas: (f) => <CamposTransportista f={f} />,
    conductores: (f) => <CamposChofer f={f} transportistas={transportistas} />,
    vehiculos: (f) => <CamposVehiculo f={f} transportistas={transportistas} />,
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
    productos: (f) => (
      <CamposProducto f={f} bases={filas
        .filter((p) => p.id !== f?.id && !p.producto_base_id && (p.activo !== false || p.id === f?.producto_base_id))
        .map((p) => ({ id: String(p.id), nombre: String(p.nombre) }))} />
    ),
  };
  const ayudaNuevo: Record<Pestana, string> = {
    clientes: 'Los documentos propios del cliente se configuran después, al editarlo.',
    transportistas: 'Sus choferes y camiones se registran después, en las pestañas Choferes y Vehículos.',
    conductores: 'Un chofer que ya hizo viajes no se borra: se desactiva y deja de ofrecerse al armar misiones.',
    vehiculos: 'Si el transportista aún no existe, regístrelo primero en la pestaña Transportistas.',
    productos: 'Un producto usado no se borra: se desactiva y deja de ofrecerse en las listas.',
    ubicaciones: 'Busque el lugar, marque el punto exacto en el mapa y revise el radio de llegada.',
  };

  const crear = { clientes: crearCliente, transportistas: crearTransportista, conductores: crearConductor, vehiculos: crearVehiculo, ubicaciones: crearUbicacion, productos: crearProducto }[pestana];
  const nombreDe = (f: Fila) => v(f, pestana === 'clientes' || pestana === 'transportistas' ? 'razon_social' : pestana === 'vehiculos' ? 'placa' : 'nombre') ?? '';

  // ---- Resumen lateral de cada formulario (se lee de los campos mientras se escribe) ----
  const RESUMEN: Partial<Record<Pestana, ConfigResumen>> = {
    clientes: {
      nombre: 'razon_social', sinNombre: 'Nuevo cliente', sub: conCiudad ? ['ciudad', 'pais', 'nit_ruc'] : ['pais', 'nit_ruc'],
      filas: [
        { etiqueta: 'Contacto', campo: 'contacto' },
        { etiqueta: 'WhatsApp', campo: 'whatsapp', telefono: true, resaltar: true, vacio: 'Sin WhatsApp' },
        ...(conVentana ? [{ etiqueta: 'Recepción', campo: 'recepcion_resumen' }] : []),
        ...(esAdmin ? [{ etiqueta: 'Comercial', campo: 'comercial_id', vacio: 'Sin asignar' }] : []),
      ],
      control: [
        { texto: 'Razón social', campos: ['razon_social'] },
        { texto: 'NIT / RUC', campos: ['nit_ruc'], opcional: true },
        // La proforma y el contrato piden dirección y ciudad del comprador.
        ...(conDireccion ? [{ texto: 'Dirección', campos: ['direccion'], opcional: true }] : []),
        ...(conCiudad ? [{ texto: 'Ciudad (la pide la proforma)', campos: ['ciudad'], opcional: true }] : []),
        { texto: 'Persona de contacto y WhatsApp', campos: ['contacto', 'whatsapp'], opcional: true },
        ...(esAdmin ? [{ texto: 'Comercial responsable', campos: ['comercial_id'], opcional: true }] : []),
      ],
    },
    transportistas: {
      nombre: 'razon_social', sinNombre: 'Nuevo transportista', sub: ['nit'],
      filas: [
        { etiqueta: 'Contacto', campo: 'contacto' },
        { etiqueta: 'Teléfono', campo: 'telefono', telefono: true, resaltar: true, vacio: 'Sin teléfono' },
        { etiqueta: 'Cláusula de rastreo', campo: 'clausula_rastreo_aceptada_en', vacio: 'Pendiente' },
      ],
      control: [
        { texto: 'Razón social', campos: ['razon_social'] },
        { texto: 'Teléfono', campos: ['telefono'], opcional: true },
        { texto: 'Fecha de la cláusula aceptada', campos: ['clausula_rastreo_aceptada_en'], opcional: true },
      ],
    },
    conductores: {
      nombre: 'nombre', sinNombre: 'Nuevo chofer', sub: ['transportista_id'],
      filas: [
        { etiqueta: 'CI', campo: 'ci' },
        { etiqueta: 'WhatsApp', campo: 'telefono', telefono: true, resaltar: true, vacio: 'Sin WhatsApp' },
        { etiqueta: 'Licencia', campo: 'licencia' },
      ],
      control: [
        { texto: 'Transportista', campos: ['transportista_id'] },
        { texto: 'Nombre', campos: ['nombre'] },
        { texto: 'WhatsApp para la invitación del viaje', campos: ['telefono'], opcional: true },
        { texto: 'Número de licencia', campos: ['licencia'], opcional: true },
      ],
    },
    vehiculos: {
      nombre: 'placa', sinNombre: 'Nuevo vehículo', sub: ['tipo', 'marca', 'modelo'],
      filas: [
        { etiqueta: 'Transportista', campo: 'transportista_id' },
        { etiqueta: 'Color', campo: 'color' },
        { etiqueta: 'Capacidad', campo: 'capacidad_tn', sufijo: ' t', resaltar: true },
      ],
      control: [
        { texto: 'Placa', campos: ['placa'] },
        { texto: 'Transportista', campos: ['transportista_id'] },
        { texto: 'Tipo y capacidad', campos: ['tipo', 'capacidad_tn'], opcional: true },
      ],
    },
    productos: {
      nombre: 'nombre', sinNombre: 'Nuevo producto', sub: ['codigo'],
      filas: [
        { etiqueta: 'Presentación', campo: 'presentacion' },
        { etiqueta: 'Partida arancelaria', campo: 'partida_arancelaria' },
      ],
      control: [
        { texto: 'Nombre', campos: ['nombre'] },
        { texto: 'Presentación', campos: ['presentacion'], opcional: true },
        { texto: 'Partida arancelaria (para la DEX)', campos: ['partida_arancelaria'], opcional: true },
      ],
    },
  };
  /** Datos bajo el título al editar: identificación corta del registro. */
  const detalleDe = (f: Fila) => {
    const partes: Record<Pestana, (string | undefined)[]> = {
      clientes: [documentoConNumero(v(f, 'pais'), v(f, 'nit_ruc')), nombrePais(v(f, 'pais'))],
      transportistas: [v(f, 'nit') && `NIT ${v(f, 'nit')}`, v(f, 'contacto')],
      conductores: [nombreTransportista(f) || undefined, v(f, 'licencia') && `Licencia ${v(f, 'licencia')}`],
      vehiculos: [TIPO_VEHICULO[String(f.tipo)], [v(f, 'marca'), v(f, 'modelo')].filter(Boolean).join(' ') || undefined, nombreTransportista(f) || undefined],
      productos: [v(f, 'codigo'), v(f, 'presentacion')],
      ubicaciones: [TIPO_UBICACION[String(f.tipo)], v(f, 'ciudad'), nombrePais(v(f, 'pais'))],
    };
    return partes[pestana].filter(Boolean).join(' · ');
  };

  // ---- Tabla de cada catálogo ----
  const vacio = <span className="vacio">—</span>;
  const tablas: Record<Pestana, React.ReactNode> = {
    clientes: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Cliente</th><th>País</th><th>Contacto</th>{conVentana && <th>Recepción</th>}<th>Documentos propios</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((c) => {
          const nombre = v(c, 'razon_social') ?? '';
          const propios = requisitos.filter((r) => r.cliente_id === c.id);
          const sinCodigo = porCorregir.some((t) => t.tabla === 'clientes' && t.fila_id === c.id);
          return (
            <tr key={c.id} className={sinCodigo ? 'fila-atencion' : undefined}>
              <td data-etiqueta="Cliente">
                <span className="celda-cliente">
                  <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                  <span><strong>{nombre}</strong>
                    <span className="sub-celda">{[documentoConNumero(v(c, 'pais'), v(c, 'nit_ruc')), `Comercial: ${nombreComercial(c.comercial_id) || 'sin asignar'}`].filter(Boolean).join(' · ')}</span>
                  </span>
                </span>
              </td>
              <td data-etiqueta="País"><span className="celda-pais">{chipPais(c.pais)}{nombrePais(v(c, 'pais'))}</span></td>
              <td data-etiqueta="Contacto" className="celda-contacto">
                {c.whatsapp ? <><span className="celda-telefono">{telefonoLegible(v(c, 'whatsapp'))}</span>
                  <span className={sinCodigo ? 'sub-celda texto-atencion' : 'sub-celda texto-whatsapp'}>{sinCodigo ? 'Falta código de país' : v(c, 'contacto') ?? 'WhatsApp'}</span></>
                  : <span className="etiqueta-estado alerta">Sin WhatsApp</span>}
              </td>
              {conVentana && <td data-etiqueta="Recepción">{c.ventana_desde
                ? <span className="chip-horario"><Icono d="M12 7v5l3 2M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z" tamano={14} />{hora(c, 'ventana_desde')} – {hora(c, 'ventana_hasta')}</span>
                : <span className="vacio">Todo el día</span>}
                {conDias && Array.isArray(c.dias_recepcion) && <span className="sub-celda">{textoDiasRecepcion(c.dias_recepcion as number[])}</span>}</td>}
              <td data-etiqueta="Documentos">{propios.length
                ? <EtiquetasDocumentos docs={propios.map((r) => ({ nombre: TIPO_DOCUMENTO[r.documento] ?? r.documento, requerido: r.requerido }))} />
                : <span className="vacio">Solo reglas generales</span>}</td>
              <td className="acciones">{enlaceEditar(c, nombre)}</td>
            </tr>
          );
        })}</tbody>
      </table>
    ),
    transportistas: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Transportista</th><th>Teléfono</th><th>Flota</th><th>Cláusula de rastreo</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((t) => {
          const nombre = v(t, 'razon_social') ?? '';
          const fl = flota.get(t.id) ?? { choferes: 0, vehiculos: 0 };
          return (
            <tr key={t.id} className={!t.telefono || !t.clausula_rastreo_aceptada_en ? 'fila-atencion' : undefined}>
              <td data-etiqueta="Transportista">
                <span className="celda-cliente">
                  <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                  <span><strong>{nombre}</strong>
                    <span className="sub-celda">{[v(t, 'nit') ? `NIT ${v(t, 'nit')}` : 'Sin NIT', v(t, 'contacto') ? `Contacto: ${v(t, 'contacto')}` : null].filter(Boolean).join(' · ')}</span>
                  </span>
                </span>
              </td>
              <td data-etiqueta="Teléfono" className="celda-telefono">{t.telefono ? telefonoLegible(v(t, 'telefono')) : <span className="etiqueta-estado alerta">Sin teléfono</span>}</td>
              <td data-etiqueta="Flota">
                <span className="celda-flota">
                  <Link href={`/catalogos?pestana=conductores&transportista=${t.id}`} title="Choferes activos"><Icono d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z" tamano={15} /><strong>{fl.choferes}</strong><span className="solo-lector"> choferes</span></Link>
                  <Link href={`/catalogos?pestana=vehiculos&transportista=${t.id}`} title="Vehículos"><Icono d="M3 7h11v9H3zM14 10h4l3 3v3h-7M7 19.3a1.8 1.8 0 1 0 0-3.6 1.8 1.8 0 0 0 0 3.6zM17 19.3a1.8 1.8 0 1 0 0-3.6 1.8 1.8 0 0 0 0 3.6z" tamano={15} /><strong>{fl.vehiculos}</strong><span className="solo-lector"> vehículos</span></Link>
                </span>
              </td>
              <td data-etiqueta="Cláusula">{t.clausula_rastreo_aceptada_en
                ? <span className="etiqueta-estado ok">Aceptó el {fechaCorta(v(t, 'clausula_rastreo_aceptada_en'))}</span>
                : <span className="etiqueta-estado pendiente">Pendiente</span>}</td>
              <td className="acciones">{enlaceEditar(t, nombre)}</td>
            </tr>
          );
        })}</tbody>
      </table>
    ),
    conductores: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Chofer</th><th>Transportista</th><th>WhatsApp</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((c) => {
          const nombre = v(c, 'nombre') ?? '';
          return (
            <tr key={c.id} className={claseFila(c)}>
              <td data-etiqueta="Chofer">
                <span className="celda-cliente">
                  <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                  <span><strong>{nombre}</strong><span className="sub-celda">{v(c, 'licencia') ? `Licencia ${v(c, 'licencia')}` : 'Sin licencia anotada'}</span></span>
                </span>
              </td>
              <td data-etiqueta="Transportista">{nombreTransportista(c) || vacio}</td>
              <td data-etiqueta="WhatsApp" className="celda-telefono">{c.telefono ? telefonoLegible(v(c, 'telefono')) : <span className="etiqueta-estado alerta" title="No se le puede enviar la invitación del viaje">Sin WhatsApp</span>}</td>
              <td data-etiqueta="Estado">{c.activo ? <span className="etiqueta-estado ok">Activo</span> : <span className="etiqueta-estado gris">Inactivo</span>}</td>
              <td className="acciones">{enlaceEditar(c, nombre)} {botonActivo('conductores', c, nombre)}</td>
            </tr>
          );
        })}</tbody>
      </table>
    ),
    vehiculos: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Placa</th><th>Tipo</th><th>Marca y modelo</th><th>Capacidad</th><th>Transportista</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((x) => (
          <tr key={x.id}>
            <td data-etiqueta="Placa"><span className="placa-tabla">{v(x, 'placa')}</span>{v(x, 'color') && <span className="sub-celda">{v(x, 'color')}</span>}</td>
            <td data-etiqueta="Tipo">{x.tipo ? TIPO_VEHICULO[String(x.tipo)] ?? v(x, 'tipo') : <span className="etiqueta-estado alerta">Sin tipo</span>}</td>
            <td data-etiqueta="Marca y modelo">{v(x, 'marca') || v(x, 'modelo') ? [v(x, 'marca'), v(x, 'modelo')].filter(Boolean).join(' · ') : vacio}</td>
            <td data-etiqueta="Capacidad" className="cifra-tabla">{x.capacidad_tn ? `${Number(x.capacidad_tn).toLocaleString('es-BO')} t` : <span className="etiqueta-estado alerta">Sin capacidad</span>}</td>
            <td data-etiqueta="Transportista">{nombreTransportista(x) || vacio}</td>
            <td className="acciones">{enlaceEditar(x, v(x, 'placa') ?? '')}</td>
          </tr>
        ))}</tbody>
      </table>
    ),
    ubicaciones: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Ubicación</th><th>Tipo</th><th>Ciudad</th><th>Radio de llegada</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((u) => (
          <tr key={u.id} className={claseFila(u)}>
            <td data-etiqueta="Ubicación"><strong>{v(u, 'nombre')}</strong>{(u.lat == null || u.lon == null) && <span className="sub-celda"><span className="etiqueta-estado alerta">Sin punto en el mapa</span></span>}</td>
            <td data-etiqueta="Tipo"><span className={`tipo-ubicacion ${String(u.tipo)}`}>{TIPO_UBICACION[String(u.tipo)] ?? v(u, 'tipo')}</span></td>
            <td data-etiqueta="Ciudad"><span className="celda-pais">{chipPais(u.pais)}{v(u, 'ciudad') ?? nombrePais(v(u, 'pais'))}</span></td>
            <td data-etiqueta="Radio" className="cifra-tabla">{u.radio_m != null ? `${Number(u.radio_m).toLocaleString('es-BO')} m` : vacio}</td>
            <td data-etiqueta="Estado">{u.activo ? <span className="etiqueta-estado ok">Activa</span> : <span className="etiqueta-estado gris">Inactiva</span>}</td>
            <td className="acciones">{enlaceEditar(u, v(u, 'nombre') ?? '')} {botonActivo('ubicaciones', u, v(u, 'nombre') ?? '')}</td>
          </tr>
        ))}</tbody>
      </table>
    ),
    productos: (
      <table className="tabla-pedidos tabla-catalogo-v2 tabla-tarjetas">
        <thead><tr><th>Producto</th><th>Presentación</th><th>Partida arancelaria</th><th>Uso</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
        <tbody>{visibles.map((x) => {
          const u = uso.get(x.id);
          return (
            <tr key={x.id} className={claseFila(x)}>
              <td data-etiqueta="Producto">
                <strong className="nombre-catalogo">{v(x, 'nombre')}</strong>
                {x.codigo ? <span className="codigo-catalogo">{v(x, 'codigo')}</span> : null}
                {x.producto_base_id ? <span className="detalle variante-de">Variante de {String(filas.find((p) => p.id === x.producto_base_id)?.nombre ?? '—')}</span> : null}
              </td>
              <td data-etiqueta="Presentación">{v(x, 'presentacion') ?? <span className="vacio">Sin indicar</span>}
                {x.vida_util_dias ? <span className="detalle"> · vence a los {v(x, 'vida_util_dias')} días</span> : null}</td>
              <td data-etiqueta="Partida" className="cifra-tabla">{v(x, 'partida_arancelaria') ?? <span className="etiqueta-estado alerta">Sin partida</span>}</td>
              <td data-etiqueta="Uso">{u
                ? <span className="uso-producto">{[u.pedidos && `${u.pedidos} ${u.pedidos === 1 ? 'pedido' : 'pedidos'}`, u.misiones && `${u.misiones} ${u.misiones === 1 ? 'misión' : 'misiones'}`].filter(Boolean).join(' · ')}</span>
                : <span className="vacio">Sin uso aún</span>}</td>
              <td data-etiqueta="Estado">{x.activo ? <span className="etiqueta-estado ok">Activo</span> : <span className="etiqueta-estado gris">Inactivo</span>}</td>
              <td className="acciones">{enlaceEditar(x, v(x, 'nombre') ?? '')} {botonActivo('productos', x, v(x, 'nombre') ?? '')}</td>
            </tr>
          );
        })}</tbody>
      </table>
    ),
  };

  // ---- Filtros de cada pestaña ----
  const segmentos: [string, string][] | null = CON_ACTIVO.includes(pestana)
    ? [['activos', pestana === 'ubicaciones' ? 'Activas' : 'Activos'], ['inactivos', pestana === 'ubicaciones' ? 'Inactivas' : 'Inactivos'], ['todos', 'Todos']]
    : pestana === 'transportistas' ? [['todos', 'Todos'], ['pendiente', 'Cláusula pendiente']] : null;
  const selectorPais = (
    <label className="filtro-cliente filtro-catalogo">
      <span className="solo-lector">País</span>
      <select name="pais" defaultValue={filtros.pais ?? ''} data-auto="">
        <option value="">Todos los países</option>
        {/* Bolivia, Perú y Chile siempre; además, los países de los clientes registrados. */}
        {[...new Set([...PAISES_DESTINO, ...filas.map((f) => String(f.pais ?? '')).filter(Boolean)])]
          .sort((a, b) => nombrePais(a).localeCompare(nombrePais(b), 'es'))
          .map((k) => <option key={k} value={k}>{nombrePais(k)}</option>)}
      </select>
    </label>
  );
  const selectorTransportista = (
    <label className="filtro-cliente">
      <span className="solo-lector">Transportista</span>
      <select name="transportista" defaultValue={filtros.transportista ?? ''} data-auto="">
        <option value="">Todos los transportistas</option>
        {transportistas.map((t) => <option key={t.id} value={t.id}>{t.razon_social}</option>)}
      </select>
    </label>
  );
  const selectorTipo = (tipos: Record<string, string>) => (
    <label className="filtro-cliente filtro-catalogo">
      <span className="solo-lector">Tipo</span>
      <select name="tipo" defaultValue={filtros.tipo ?? ''} data-auto="">
        <option value="">Todos los tipos</option>
        {Object.entries(tipos).map(([k, n]) => <option key={k} value={k}>{n}</option>)}
      </select>
    </label>
  );
  const listas: Record<Pestana, React.ReactNode> = {
    clientes: <>{selectorPais}{comerciales.length > 0 && (
      <label className="filtro-cliente">
        <span className="solo-lector">Comercial</span>
        <select name="comercial" defaultValue={filtros.comercial ?? ''} data-auto="">
          <option value="">Todos los comerciales</option>
          <option value="sin">Sin comercial asignado</option>
          {comerciales.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
        </select>
      </label>
    )}</>,
    productos: null,
    transportistas: null,
    conductores: selectorTransportista,
    vehiculos: <>{selectorTipo(TIPO_VEHICULO)}{selectorTransportista}</>,
    ubicaciones: <>{selectorTipo(TIPO_UBICACION)}{selectorPais}</>,
  };
  const lista = cifras[pestana]();

  // ---- Nuevo o editar: vista propia con tarjetas numeradas y resumen lateral ----
  if (editando || creando) {
    const resumen = RESUMEN[pestana];
    const formulario = (
      <FormularioCatalogo
        key={editando?.id ?? 'nuevo'}
        accion={editando ? actualizarRegistro.bind(null, pestana, editando.id) : crear}
        boton={editando ? 'Guardar cambios' : `Guardar ${texto.singular}`}
        cancelar={url()}
        secciones={CON_SECCIONES.includes(pestana)}
        lateral={resumen}
        despues={<>
          {editando && pestana === 'productos' && (
            <p className="nota-catalogo">Cambiar el nombre no altera los pedidos y misiones ya guardados: siguen enlazados a este producto.</p>
          )}
          {creando && pestana === 'clientes' && (
            <p className="nota-catalogo">Los documentos que exige el cliente se configuran después de guardarlo, al editarlo.</p>
          )}
          {editando && pestana === 'clientes' && <ContactosCliente clienteId={editando.id} pais={v(editando, 'pais')} />}
          {editando && pestana === 'clientes' && requisitosData && (
            <RequisitosCliente
              clienteId={editando.id}
              requisitos={requisitos.filter((r) => r.cliente_id === editando.id)}
              generales={generales}
              puedeEditar={editaRequisitos}
            />
          )}
        </>}
      >
        {campos[pestana](editando)}
      </FormularioCatalogo>
    );
    return (
      <>
      <AvisoLectura />
      <div className="pagina-catalogos pagina-edicion-catalogo">
        <CabeceraCatalogo
          activa={pestana}
          paso={editando ? 'Editar' : 'Nuevo'}
          titulo={editando ? nombreDe(editando) : texto.nuevo}
          descripcion={editando ? (detalleDe(editando) || texto.descripcion) : ayudaNuevo[pestana]}
          acciones={<Link className="boton secundario" href={url()}><Icono d="M19 12H5M12 19l-7-7 7-7" />Volver a la lista</Link>}
        />
        {sp.guardado && <div role="status" className="mensaje-ok">Cambios guardados.</div>}
        {resumen ? formulario : pestana === 'ubicaciones' ? (
          <div className="formulario-ubicacion-v2" id="formulario-catalogo">{formulario}</div>
        ) : (
          <section className="tarjeta tarjeta-edicion-catalogo" id="formulario-catalogo">
            <div className="edicion">{formulario}</div>
          </section>
        )}
      </div>
      </>
    );
  }

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa={pestana}
        titulo={texto.titulo}
        descripcion={texto.descripcion}
        acciones={<>
          {pestana === 'clientes' && esAdmin && requisitosData && (
            <a className="boton secundario" href="#reglas-documentos"><Icono d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9zM14 3v6h6M9 13h6M9 17h6" />Reglas de documentos</a>
          )}
          <Link className="boton" href={urlLimpia('&nuevo=1')}><Icono d="M12 5v14M5 12h14" />{texto.nuevo}</Link>
        </>}
      />

      {porCorregir.length > 0 && (
        <div className="aviso-cartera riesgo aviso-telefonos" role="status">
          <b aria-hidden="true">{porCorregir.length}</b>
          <span>
            <strong>{porCorregir.length === 1 ? '1 teléfono sin código de país' : `${porCorregir.length} teléfonos sin código de país`}</strong>
            <small>Sin el código no se arma el enlace de WhatsApp.</small>
            <span className="lista-por-corregir">
              {porCorregir.map((t) => (
                <Link key={`${t.tabla}-${t.fila_id}`} href={enlaceCorregir(t)}>
                  {NOMBRE_TABLA[t.tabla] ?? t.tabla} {t.nombre} · {t.valor} <span aria-hidden="true">→</span><span className="solo-lector"> Corregir</span>
                </Link>
              ))}
            </span>
          </span>
        </div>
      )}

      {sp.guardado && <div role="status" className="mensaje-ok">Cambios guardados.</div>}
      {error && <div className="mensaje-error">No se pudo cargar la lista: {detalleError(error)}</div>}

      <div className="franja-cifras">
        {lista.map((c) => (
          <div key={c.titulo} className={c.destacada ? 'destacada' : undefined}>
            <span>{c.titulo}</span>
            <strong>{c.valor}</strong>
            <small>{c.detalle}</small>
          </div>
        ))}
      </div>

      <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
        <FiltrosAutomaticos className="filtros-pedidos">
          <input type="hidden" name="pestana" value={pestana} />
          <label className="buscador-pedidos">
            <span className="solo-lector">Buscar</span>
            <Icono d="M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3" />
            <input name="q" type="search" defaultValue={filtros.q ?? ''} placeholder={texto.buscar} />
          </label>
          {listas[pestana]}
          {segmentos && (
            <>
              {estado !== segmentos[0]![0] && <input type="hidden" name="estado" value={estado} />}
              <nav className="segmento-estado" aria-label="Estado">
                {segmentos.map(([valor, nombre]) => (
                  <Link key={valor} href={url({ estado: valor === segmentos[0]![0] ? undefined : valor })} className={estado === valor ? 'activo' : undefined} aria-current={estado === valor ? 'true' : undefined}>{nombre}</Link>
                ))}
              </nav>
            </>
          )}
          {hayFiltros && <Link href={urlLimpia()} className="enlace-cancelar">Limpiar</Link>}
        </FiltrosAutomaticos>

        {filas.length === 0 ? (
          <p className="vacio-pedidos">Todavía no hay registros. Use «{texto.nuevo}» arriba a la derecha.</p>
        ) : visibles.length === 0 ? (
          <p className="vacio-pedidos">Ningún registro coincide con los filtros. <Link href={urlLimpia()}>Ver todos</Link></p>
        ) : (
          <div className="tabla-desplazable">{tablas[pestana]}</div>
        )}
        {filas.length > 0 && (
          <p className="pie-lista-catalogo">
            {visibles.length === filas.length ? plural(filas.length, 'registro', 'registros') : `${visibles.length.toLocaleString('es-BO')} de ${plural(filas.length, 'registro', 'registros')}`}
            {pestana === 'clientes' && <span>Los documentos de cada cliente se configuran al editarlo.</span>}
          </p>
        )}
      </section>

      {pestana === 'clientes' && esAdmin && requisitosData && (
        <section className="tarjeta" id="reglas-documentos">
          <div className="encabezado-bloque">
            <div>
              <p className="antetitulo-reportes">Documentos</p>
              <h2>Reglas generales de documentos</h2>
            </div>
          </div>
          <ReglasGenerales generales={generales} />
        </section>
      )}
      {pestana === 'transportistas' && <SeccionOperadores transportistas={transportistas} />}
    </div>
    </>
  );
}
