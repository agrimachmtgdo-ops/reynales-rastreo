import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError, mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { Suspense } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import RefrescoPeriodico from '@/componentes/RefrescoPeriodico';
import {
  CAMPOS_COTIZAR, COLUMNAS_ANALISIS, ETIQUETA_ADJUNTO, FILTROS, INTENCIONES, PRIORIDADES, TIPOS_CONTACTO, cuentaMeta, diaLegible, dolares,
  fechaLaPaz, horaLaPaz, horarioTexto, iniciales, intencionDe, minutosLegibles, momentoCorto, nombreIntencion, nombrePrioridad, nombreTipo,
  paisDe, prioridadDe, resumenMensaje, tamanoLegible, telefonoLegible,
  type Analisis, type AnalisisFallido, type EstadoAnalisis, type Filtro, type ResumenCerrado,
} from '@/lib/whatsapp';
import { paisSugerido } from '@/lib/lugarPedido';
import { GRUPOS_IA, cierraA, colorEspera, compararFilas, esChatPrueba, esGrupoIA, esSinDueno, grupoDeIntencion, horaPeru, minutosEnteros, minutosLaboralesHoy, type GrupoIA } from '@/lib/bandejaWhatsapp';
import { agregarNota, cambiarAusente, tomar, tomarConfirmando, vincularTransportista, configurarEnvio, corregirAnalisis, cotizarDesdeWhatsapp, guardarProspecto, leerPlantillas, noEsUrgente, noRequiereRespuesta, pasar, posponerUrgente, ponerTipo, reintentar, reintentarAnalisis, nombrarContacto, unirCliente, type Plantilla } from './acciones';
import Redactor, { type PrecioLista, type RespuestaRapida } from './Redactor';
import SelectorPlantilla from './Plantillas';
import { AlFinal, MarcarLeida } from './Cliente';
import BotonAvisos from './BotonAvisos';
import MiTurno from './MiTurno';
import PanelSolicitudes from './PanelSolicitudes';
import RegistrarLlamada from './RegistrarLlamada';
import PanelMercado from './PanelMercado';
import './bandejaV4.css';
import { autorSaliente, esAutoCelular, type FilaTurno, type Solicitud } from '@/lib/atencionComercial';
import { codigoCotizacion } from '@/lib/cotizaciones';

export const dynamic = 'force-dynamic';

type Conversacion = {
  id: string; telefono: string | null; nombre_perfil: string | null; cliente_id: string | null; asignado_a: string | null;
  pendiente_desde: string | null; ultimo_entrante_en: string | null; ultimo_saliente_en: string | null; no_leidos: number;
  archivada: boolean; tipo_contacto: string | null; creado_en: string; clientes: { nombre: string } | null;
};
type Ultimo = { conversacion_id: string; direccion: string; tipo: string; texto: string | null; nombre_archivo: string | null; estado: string | null; momento: string };
type Mensaje = {
  id: string; direccion: string; origen: string; tipo: string; texto: string | null; nombre_archivo: string | null; media_mime: string | null;
  media_estado: string | null; media_ruta: string | null; media_bytes: number | null; estado: string | null; editado_en: string | null;
  borrado_en: string | null; momento: string; enviado_por: string | null; error: string | null; plantilla: string | null;
  lectura?: string | null; transcripcion?: string | null;
};
type Nota = { id: string; autor: string | null; texto: string; creado_en: string };
type Asignacion = { id: number; de: string | null; a: string | null; motivo: string; por: string | null; momento: string };
type Tiempo = { entrante_en: string; respondido_en: string; util_en: string | null };
type Alerta = { nivel: string; creado_en: string; destinatario: string; pendiente_desde: string };
type Miembro = { id: string; nombre: string; perfiles: string[]; ausente: boolean };
type Estado = {
  responsable: string | null; respaldo: string | null; atiende_ahora: string | null; escalar_a: string | null; escalar_respaldo: string | null;
  aviso_min: number; escalar_min: number; abierto: boolean; yo_ausente: boolean; puede_configurar: boolean;
  es_admin?: boolean; puede_enviar?: boolean; envio_modo?: 'prueba' | 'activo' | 'apagado'; fuera_horario_activo?: boolean;
};
type Modo = 'responder' | 'plantilla' | 'nota';
type Prospecto = { id?: string; empresa: string | null; pais: string | null; camiones_mes: number | null; producto_id: string | null; temperatura: string; nota: string | null };
type PrecioFila = { id: string; producto_id: string; incoterm: string; lugar_id: string | null; precio_lista: number | null; vigente_desde: string; vigente_hasta: string | null };
const TEMPERATURAS = [
  { id: 'caliente', nombre: 'Caliente' }, { id: 'calificado', nombre: 'Calificado' }, { id: 'por_aclarar', nombre: 'Por aclarar' },
] as const;
const usd = (n: number) => `USD ${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })}`;
const fechaCorta = (f: string) => { const [a, m, d] = f.split('-'); return `${d}/${m}/${a?.slice(2)}`; };

const COLUMNAS = 'id, telefono, nombre_perfil, cliente_id, asignado_a, pendiente_desde, ultimo_entrante_en, ultimo_saliente_en, no_leidos, archivada, tipo_contacto, creado_en, clientes(nombre:razon_social)';
const NOMBRE_FILTRO: Record<Filtro, string> = { sin: 'Por atender', mias: 'Mías', sinasignar: 'Sin dueño', todas: 'Todas', archivo: 'Archivo' };
const MOTIVO: Record<string, string> = { automatica: 'por turno', cliente: 'por ser su cliente', tomar: 'la tomó', pasar: 'se la pasaron' };

const primerNombre = (n: string | undefined) => (n ?? '').split(' ')[0] || 'quien atiende';
type Espera = { conversacion_id: string; minutos: number; escalada_a?: string | null; escalada_en?: string | null };
type Grupo = 'responder' | 'pausada' | 'cerrada' | 'otra';
/** «lun 8:00» en hora de La Paz. */
const aperturaLegible = (iso: string) => {
  const d = new Date(iso);
  const dia = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', weekday: 'short' }).format(d).replace('.', '');
  const hora = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', hour: 'numeric', minute: '2-digit', hour12: false }).format(d).replace(/^0(\d)/, '$1');
  return `${dia} ${hora}`;
};
/** «domingo», «sábado» en hora de La Paz. */
const diaSemana = (iso: string) => new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', weekday: 'long' }).format(new Date(iso));
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
const MOTIVOS_SIN_RESPUESTA = [
  { id: 'cerro', nombre: 'El cliente cerró o solo confirmó' },
  { id: 'llamada', nombre: 'Se resolvió por llamada o en persona' },
  { id: 'otro_numero', nombre: 'Se respondió desde otro número' },
  { id: 'otro', nombre: 'Otro motivo (escribir)' },
] as const;
const TIPOS_RAPIDOS = ['cliente', 'prospecto', 'proveedor', 'transportista', 'interno'] as const;
/** Proveedor o transportista: la ficha muestra el catálogo de transportistas en vez de «Datos para cotizar». */
const esProveedor = (t: string | null) => t === 'proveedor' || t === 'transportista';

/** Bandeja de WhatsApp comercial (W2b): leer y organizar. Responder desde el panel llega en W2c. */
type FichaTransportista = {
  vinculado: { id: string; nombre: string; telefono: string | null } | null;
  sugeridos: { id: string; nombre: string; por: 'transportista' | 'chofer'; chofer: string | null }[];
  camiones_en_curso: number; misiones: { id: string; codigo: string; etapa: string }[]; lista: { id: string; nombre: string }[];
};
type ContactoConversacion = { telefono: string; nombre_perfil: string | null; contacto_id: string | null; contacto_nombre: string | null; puede: boolean; otros: string[] };

export default async function PaginaWhatsapp({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: claims }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getClaims()]);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>WhatsApp comercial</h1><p>La bandeja de WhatsApp solo la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const yo = claims?.claims.sub ?? '';
  const ver: Filtro = FILTROS.includes(sp.ver as Filtro) ? (sp.ver as Filtro) : 'sin';
  // A1: filtros del análisis («Urgentes», «Quieren cotizar»), sobre la bandeja activa.
  const ia: 'urgentes' | GrupoIA | null = sp.ia === 'urgentes' || esGrupoIA(sp.ia) ? sp.ia : null;
  const q = (sp.q ?? '').trim().toLowerCase();
  const hoy = fechaLaPaz(new Date().toISOString());

  const [{ data: activasData, error }, { data: estadoData, error: errEstado }, { data: equipoData }, { data: esperasData }, { data: resumenData }, { data: aperturaData }] = await Promise.all([
    // Todas las abiertas, por páginas: una antigua pendiente cuenta aunque haya más de 1.000.
    completas((d, h) => supabase.from('wa_conversaciones').select(COLUMNAS).eq('archivada', false).order('id').range(d, h)),
    supabase.rpc('wa_estado_bandeja'),
    supabase.rpc('wa_equipo'),
    completas((d, h) => supabase.rpc('wa_esperas').order('conversacion_id').range(d, h)),
    supabase.rpc('wa_resumen_tiempos', { p_desde: hoy, p_hasta: hoy }),
    // P1: próxima apertura (sin la migración falla y no se muestra).
    supabase.rpc('wa_proxima_apertura'),
  ]);
  // A1: análisis 24/7 (sin la migración fallan y no se muestran).
  const [{ data: analisisEstadoData }, { data: cerradoData }, { data: analisisData }, { data: horarioData }] = await Promise.all([
    supabase.rpc('wa_analisis_estado'),
    supabase.rpc('wa_resumen_cerrado'),
    completas((d, h) => supabase.from('wa_analisis').select(COLUMNAS_ANALISIS).eq('estado', 'hecho')
      .gte('hasta_momento', new Date(Date.now() - 14 * 86400_000).toISOString()).order('hasta_momento', { ascending: false }).order('conversacion_id').range(d, h)),
    supabase.from('configuracion').select('valor').eq('clave', 'whatsapp_horario').maybeSingle(),
  ]);
  // Entrega 2: lo que la IA no pudo leer tras 3 intentos (sin la migración falla y no se muestra).
  const { data: fallidosData } = await supabase.rpc('wa_analisis_fallidos');
  const sinAnalizar = new Map(((fallidosData ?? []) as AnalisisFallido[]).map((f) => [f.conversacion_id, f]));
  const analisisEstado = (analisisEstadoData ?? null) as EstadoAnalisis | null;
  const cerrado = (cerradoData ?? null) as ResumenCerrado | null;
  const analisisDe = new Map<string, Analisis>();
  for (const a of (analisisData ?? []) as Analisis[]) if (!analisisDe.has(a.conversacion_id)) analisisDe.set(a.conversacion_id, a);
  const horarioValor = (horarioData as { valor?: Record<string, unknown> } | null)?.valor ?? null;
  const horarioLinea = horarioTexto(horarioValor);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>WhatsApp comercial</h1><div className="mensaje-error">No se pudo leer la bandeja: {detalleError(error)}</div></section></>;
  }
  if (errEstado) {
    return <><AvisoLectura /><section className="tarjeta"><h1>WhatsApp comercial</h1><div className="mensaje-error">{mensajeLectura('esta información', errEstado)}</div></section></>;
  }
  const estado = estadoData as Estado | null;
  const equipo = (equipoData ?? []) as Miembro[];
  const nombre = (id: string | null) => (id ? equipo.find((m) => m.id === id)?.nombre : undefined);
  const esperasLista = (esperasData ?? []) as Espera[];
  const esperas = new Map(esperasLista.map((e) => [e.conversacion_id, Number(e.minutos)]));
  const escaladas = new Map(esperasLista.filter((e) => e.escalada_a).map((e) => [e.conversacion_id, e]));
  const abierto = !!estado?.abierto;
  const apertura = typeof aperturaData === 'string' ? aperturaLegible(aperturaData) : null;
  const aviso = Number(estado?.aviso_min ?? 15);
  const escalaA = nombre(estado?.escalar_a ?? null);
  // Bandeja v3: los chats de prueba no suman en ninguna cifra, no entran al reparto ni a la orden de nadie;
  // solo se ven en modo prueba, con la etiqueta «Prueba · no cuenta».
  const modoPrueba = estado?.envio_modo === 'prueba';
  const esPrueba = (c: Conversacion) => esChatPrueba(c.clientes?.nombre);
  const activas = ((activasData ?? []) as unknown as Conversacion[]).filter((c) => modoPrueba || !esPrueba(c));
  const cuentaChat = (c: Conversacion) => cuentaMeta(c.tipo_contacto) && !esPrueba(c);

  // P1: solo lo que de verdad espera respuesta. Fuera de horario, lo que llegó sin minutos laborales queda en pausa;
  // un cierre del cliente (o «No requiere respuesta») ya no espera.
  const minDe = (c: Conversacion) => esperas.get(c.id) ?? 0;
  const sinClasificar = (c: Conversacion) => !c.tipo_contacto;
  const pausada = (c: Conversacion) => !!c.pendiente_desde && !abierto && minDe(c) === 0;
  const esperaReal = (c: Conversacion) => !!c.pendiente_desde && cuentaChat(c);
  const cerradaCliente = (c: Conversacion) => !c.pendiente_desde && cuentaChat(c) && !!c.ultimo_entrante_en
    && (!c.ultimo_saliente_en || Date.parse(c.ultimo_entrante_en) > Date.parse(c.ultimo_saliente_en))
    && Date.now() - Date.parse(c.ultimo_entrante_en) < 48 * 3600_000;
  // A1: el análisis vale si cubre el último mensaje del contacto.
  const analisisVigente = (c: Conversacion) => {
    const a = analisisDe.get(c.id);
    return a && (!c.ultimo_entrante_en || Date.parse(a.hasta_momento) >= Date.parse(c.ultimo_entrante_en) - 1000) ? a : undefined;
  };
  const esUrgente = (c: Conversacion) => !!c.pendiente_desde && prioridadDe(analisisVigente(c)) === 'urgente';
  const pendientes = activas.filter((c) => esperaReal(c) && !pausada(c));
  const enPausa = activas.filter((c) => esperaReal(c) && pausada(c));
  const cerradas = activas.filter(cerradaCliente);
  // Sin dueño: nadie asignado, o el dueño no respondió en 1 h laboral. Cualquiera puede tomarla.
  const sinDueno = (c: Conversacion) => esperaReal(c) && esSinDueno({ asignado_a: c.asignado_a, minutos: minDe(c), pausada: pausada(c) });
  const grupo = (c: Conversacion): Grupo => (esperaReal(c) ? (pausada(c) ? 'pausada' : 'responder') : cerradaCliente(c) ? 'cerrada' : 'otra');
  // Atención comercial (encargo v3.1): «Mi turno», reglas (textos automáticos del celular). Sin la migración fallan y no se muestran.
  const verTodoTurno = !!estado?.puede_configurar;
  const personaTurno = verTodoTurno && (sp.turno === 'sin' || /^[0-9a-f-]{36}$/i.test(sp.turno ?? '')) ? sp.turno! : '';
  // C10: «Mi turno» solo se muestra sin conversación abierta; con una abierta no se consulta.
  const [{ data: turnoData, error: errTurno }, { data: reglasAtData }] = await Promise.all([
    sp.c ? Promise.resolve({ data: null, error: null })
      : supabase.rpc('wa_mi_turno', { p_usuario: personaTurno && personaTurno !== 'sin' ? personaTurno : null }),
    supabase.rpc('wa_reglas_atencion'),
  ]);
  const reglasAt = (reglasAtData ?? null) as { textos_automaticos?: string[]; solicitudes_activo?: boolean } | null;
  const frasesAuto = reglasAt?.textos_automaticos ?? [];
  const autor = (m: Mensaje) => autorSaliente(m, nombre, (t) => esAutoCelular(t, frasesAuto));
  const resumen = ((resumenData ?? []) as { respuestas: number; dentro_meta_pct: number | null; mediana_util_laboral_min: number | null; util_pct: number | null }[])[0];

  // Lista según el filtro.
  let lista: Conversacion[];
  if (ver === 'archivo') {
    const { data } = await supabase.from('wa_conversaciones').select(COLUMNAS).eq('archivada', true)
      .order('ultimo_entrante_en', { ascending: false, nullsFirst: false }).limit(500);
    lista = (data ?? []) as unknown as Conversacion[];
  } else {
    // «Por atender», «Mías» y «Sin asignar» miran lo que espera respuesta (por responder + en pausa); «Todas», todo.
    const espera = (c: Conversacion) => grupo(c) === 'responder' || grupo(c) === 'pausada';
    lista = activas.filter((c) => (ver === 'sin' ? espera(c) : ver === 'mias' ? espera(c) && c.asignado_a === yo && !sinDueno(c) : ver === 'sinasignar' ? espera(c) && sinDueno(c) : true));
  }
  if (ia) lista = lista.filter((c) => (ia === 'urgentes' ? esUrgente(c) : grupoDeIntencion(intencionDe(analisisVigente(c))) === ia));
  // La búsqueda mira TODAS las conversaciones (activas y archivo), sin importar el filtro elegido:
  // nombre de WhatsApp, número, cliente y nombre del contacto del cliente; sin distinguir tildes ni mayúsculas.
  if (q) {
    const digitos = q.replace(/\D/g, '');
    const texto = q.replace(/[%_,()*.:]/g, ' ').trim();
    const [{ data: clientesQ }, { data: contactosQ }] = await Promise.all([
      texto.length >= 2 ? supabase.from('clientes').select('id').ilike('razon_social', `%${texto}%`).limit(50) : Promise.resolve({ data: [] }),
      texto.length >= 2 ? supabase.from('clientes_contactos').select('telefono').ilike('nombre', `%${texto}%`).limit(50) : Promise.resolve({ data: [] }),
    ]);
    const idsCliente = ((clientesQ ?? []) as { id: string }[]).map((c) => c.id);
    const telsContacto = ((contactosQ ?? []) as { telefono: string | null }[]).map((c) => (c.telefono ?? '').replace(/\D/g, '')).filter((t) => t.length >= 6);
    const condiciones = [
      texto.length >= 2 ? `nombre_perfil.ilike.*${texto}*` : null,
      digitos.length >= 3 ? `telefono.like.*${digitos}*` : null,
      idsCliente.length ? `cliente_id.in.(${idsCliente.join(',')})` : null,
      ...telsContacto.map((t) => `telefono.like.*${t.slice(-8)}`),
    ].filter(Boolean);
    const { data: encontradas } = condiciones.length
      ? await supabase.from('wa_conversaciones').select(COLUMNAS).or(condiciones.join(',')).limit(100)
      : { data: [] };
    lista = (encontradas ?? []) as unknown as Conversacion[];
  }
  // Una sola regla de orden (lib/bandejaWhatsapp · compararFilas): «Por atender», «Mías» y «Sin asignar», la que más espera
  // primero; «Todas», «Archivo» y la búsqueda, lo último que llegó arriba. Urgentes y vencidas (local abierto), fijas arriba.
  const modoOrden: 'espera' | 'llegada' = !q && (ver === 'sin' || ver === 'mias' || ver === 'sinasignar') ? 'espera' : 'llegada';
  const vencidaFila = (c: Conversacion) => !!c.pendiente_desde && cuentaChat(c) && !pausada(c) && colorEspera(minDe(c)) !== 'ninguno';
  const filaOrden = (c: Conversacion) => ({ ...c, minutos: c.pendiente_desde ? minDe(c) : 0, urgente: esUrgente(c), vencida: vencidaFila(c) });
  const ordenar = compararFilas(modoOrden);
  lista.sort((a, b) => ordenar(filaOrden(a), filaOrden(b)));
  const mostradas = lista.slice(0, 150);
  const { data: ultimosData } = mostradas.length
    ? await supabase.rpc('wa_ultimos_mensajes', { p_ids: mostradas.map((c) => c.id) })
    : { data: [] };
  const ultimos = new Map(((ultimosData ?? []) as Ultimo[]).map((u) => [u.conversacion_id, u]));
  // Si lo último fue nuestro (p. ej. la respuesta automática), la fila igual muestra lo que escribió el contacto.
  const idsSaliente = mostradas.filter((c) => ultimos.get(c.id)?.direccion === 'saliente').map((c) => c.id);
  const { data: entrantesData } = idsSaliente.length
    ? await supabase.from('wa_mensajes').select('conversacion_id, direccion, tipo, texto, nombre_archivo, estado, momento')
      .in('conversacion_id', idsSaliente).eq('direccion', 'entrante').order('momento', { ascending: false }).limit(Math.min(1000, idsSaliente.length * 20))
    : { data: [] };
  const entrantes = new Map<string, Ultimo>();
  for (const m of (entrantesData ?? []) as Ultimo[]) if (!entrantes.has(m.conversacion_id)) entrantes.set(m.conversacion_id, m);
  const cuenta: Record<Filtro, number | null> = {
    sin: pendientes.length + enPausa.length,
    mias: [...pendientes, ...enPausa].filter((c) => c.asignado_a === yo && !sinDueno(c)).length,
    sinasignar: [...pendientes, ...enPausa].filter(sinDueno).length,
    todas: activas.filter((c) => !esPrueba(c)).length,
    archivo: null,
  };

  // Conversación abierta.
  const id = sp.c ?? null;
  let conv: Conversacion | null = id ? lista.find((c) => c.id === id) ?? activas.find((c) => c.id === id) ?? null : null;
  if (id && !conv) {
    const { data } = await supabase.from('wa_conversaciones').select(COLUMNAS).eq('id', id).maybeSingle();
    conv = (data as unknown as Conversacion) ?? null;
  }
  let mensajes: Mensaje[] = [];
  let notas: Nota[] = [];
  let asignaciones: Asignacion[] = [];
  let tiempo: Tiempo | null = null;
  let alertas: Alerta[] = [];
  let clientes: { id: string; nombre: string }[] = [];
  let respuestas: RespuestaRapida[] = [];
  let precios: (PrecioLista & { producto_id: string })[] = [];
  let productos: { id: string; nombre: string }[] = [];
  let prospecto: Prospecto | null = null;
  let contactoConv: ContactoConversacion | null = null;
  let fichaTransp: FichaTransportista | null = null;
  let solicitudes: Solicitud[] = [];
  let cotizacionesConv: { id: string; codigo: string }[] = [];
  if (conv) {
    const [m, n, a, t, al, cl, rr, pr, pd, pp, ub] = await Promise.all([
      supabase.from('wa_mensajes').select('id, direccion, origen, tipo, texto, nombre_archivo, media_mime, media_estado, media_ruta, media_bytes, estado, editado_en, borrado_en, momento, enviado_por, error, plantilla')
        .eq('conversacion_id', conv.id).order('momento', { ascending: false }).limit(150),
      supabase.from('wa_notas').select('id, autor, texto, creado_en').eq('conversacion_id', conv.id).order('creado_en'),
      supabase.from('wa_asignaciones').select('id, de, a, motivo, por, momento').eq('conversacion_id', conv.id).order('momento', { ascending: false }).limit(20),
      supabase.from('wa_tiempos').select('entrante_en, respondido_en, util_en').eq('conversacion_id', conv.id).order('respondido_en', { ascending: false }).limit(1),
      supabase.from('wa_alertas').select('nivel, creado_en, destinatario, pendiente_desde').eq('conversacion_id', conv.id).order('creado_en', { ascending: false }).limit(10),
      supabase.from('clientes').select('id, nombre:razon_social').order('razon_social').limit(1000),
      // W2d: respuestas rápidas, precio de lista vigente y prospecto rápido (sin la migración, fallan y no se muestran).
      supabase.from('wa_respuestas_rapidas').select('id, titulo, texto').eq('activo', true).order('orden').order('titulo'),
      completas((d, h) => supabase.from('precios_referencia').select('id, producto_id, incoterm, lugar_id, precio_lista, vigente_desde, vigente_hasta')
        .lte('vigente_desde', hoy).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoy}`).not('precio_lista', 'is', null).order('id').range(d, h)),
      supabase.from('productos').select('id, nombre').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
      // W3a: el prospecto vive en «prospectos»; sin esa migración se lee el de W2d.
      supabase.from('prospectos').select('id, empresa, pais, camiones_mes, producto_id, temperatura, nota').eq('conversacion_id', conv.id).maybeSingle()
        .then((r) => (r.error ? supabase.from('wa_prospectos').select('empresa, pais, camiones_mes, producto_id, temperatura, nota').eq('conversacion_id', conv.id).maybeSingle() : r)),
      supabase.from('ubicaciones').select('id, nombre').limit(1000),
    ]);
    let filas = m.data as Mensaje[] | null;
    if (m.error) {
      // Sin la migración W2c todavía no existe la columna «plantilla».
      const r = await supabase.from('wa_mensajes').select('id, direccion, origen, tipo, texto, nombre_archivo, media_mime, media_estado, media_ruta, media_bytes, estado, editado_en, borrado_en, momento, enviado_por, error')
        .eq('conversacion_id', conv.id).order('momento', { ascending: false }).limit(150);
      filas = ((r.data ?? []) as Omit<Mensaje, 'plantilla'>[]).map((x) => ({ ...x, plantilla: null }));
    }
    mensajes = (filas ?? []).reverse();
    // Corrección 1: el número de la conversación como contacto del cliente (o de qué otro cliente es).
    if (conv.cliente_id) {
      const { data: ec } = await supabase.rpc('wa_contacto_conversacion', { p_conversacion: conv.id });
      contactoConv = (ec as ContactoConversacion | null) ?? null;
    }
    // Revisión v2: proveedor o transportista → transportista del catálogo (sin la migración falla y se avisa).
    if (esProveedor(conv.tipo_contacto)) {
      const { data: ft } = await supabase.rpc('wa_transportista_conversacion', { p_conversacion: conv.id });
      fichaTransp = (ft as FichaTransportista | null) ?? null;
    }
    // A1b: lo que el análisis leyó de fotos y PDF, y la transcripción de los audios (sin la migración, no se muestra).
    const conAdjunto = mensajes.filter((x) => x.direccion === 'entrante' && ETIQUETA_ADJUNTO[x.tipo]).map((x) => x.id);
    if (conAdjunto.length) {
      const { data: lecturas } = await supabase.from('wa_mensajes').select('id, media_lectura, transcripcion').in('id', conAdjunto);
      const porId = new Map(((lecturas ?? []) as { id: string; media_lectura: string | null; transcripcion: string | null }[]).map((x) => [x.id, x]));
      mensajes = mensajes.map((x) => ({ ...x, lectura: porId.get(x.id)?.media_lectura ?? null, transcripcion: porId.get(x.id)?.transcripcion ?? null }));
    }
    // B2: solicitudes de la conversación y cotizaciones del cliente para «Precio enviado» (sin la migración, no se muestran).
    const [sol, cot] = await Promise.all([
      supabase.from('wa_solicitudes').select('id, conversacion_id, intencion, estado, datos, responsable_id, abierta_en, primera_respuesta_en, atencion_util_en, vence_respuesta, vence_precio, minutos_pausados, pausada_desde, dato_pedido, precio_enviado_en, insistencias, cotizacion_id, motivo_cierre, nota_cierre, fecha_postergada, cerrada_en, origen, version')
        .eq('conversacion_id', conv.id).order('abierta_en', { ascending: false }).limit(20),
      conv.cliente_id
        ? supabase.from('cotizaciones').select('id, anio, numero, version, estado').eq('cliente_id', conv.cliente_id).neq('estado', 'reemplazada').order('creado_en', { ascending: false }).limit(10)
        : Promise.resolve({ data: [] }),
    ]);
    solicitudes = sol.error ? [] : ((sol.data ?? []) as Solicitud[]);
    cotizacionesConv = ((cot.data ?? []) as { id: string; anio: number | null; numero: number | null; version: number; estado: string }[])
      .map((c) => ({ id: c.id, codigo: `${codigoCotizacion(c) ?? 'Borrador'} · ${c.estado.replace('_', ' ')}` }));
    notas = (n.data ?? []) as Nota[];
    asignaciones = (a.data ?? []) as Asignacion[];
    tiempo = ((t.data ?? []) as Tiempo[])[0] ?? null;
    alertas = (al.data ?? []) as Alerta[];
    clientes = (cl.data ?? []) as { id: string; nombre: string }[];
    respuestas = (rr.data ?? []) as RespuestaRapida[];
    productos = (pd.data ?? []) as { id: string; nombre: string }[];
    prospecto = (pp.data ?? null) as Prospecto | null;
    const nombreProducto = new Map(productos.map((x) => [x.id, x.nombre]));
    const nombreLugar = new Map(((ub.data ?? []) as { id: string; nombre: string }[]).map((x) => [x.id, x.nombre]));
    precios = ((pr.data ?? []) as PrecioFila[])
      .filter((x) => x.precio_lista != null && nombreProducto.has(x.producto_id))
      .map((x) => {
        const producto = nombreProducto.get(x.producto_id) ?? '';
        const donde = `${x.incoterm}${x.lugar_id && nombreLugar.get(x.lugar_id) ? ` ${nombreLugar.get(x.lugar_id)}` : ''}`;
        const vence = x.vigente_hasta ? ` (vigente hasta el ${fechaCorta(x.vigente_hasta)})` : '';
        const precio = `${usd(Number(x.precio_lista))}/t`;
        return { id: x.id, producto_id: x.producto_id, etiqueta: `${producto} · ${donde}: ${precio}`, texto: `${producto}, ${donde}: ${precio}${vence}.` };
      })
      .sort((a, b) => a.etiqueta.localeCompare(b.etiqueta, 'es'));
  }

  const enlace = (cambios: Record<string, string | null>) => {
    const p = new URLSearchParams();
    const base: Record<string, string | null> = { ver, ia, q: q || null, c: id, modo: null, ficha: sp.ficha ?? null, ...cambios };
    for (const [k, v] of Object.entries(base)) if (v && !(k === 'ver' && v === 'sin')) p.set(k, v);
    const s = p.toString();
    return `/comercial/whatsapp${s ? `?${s}` : ''}`;
  };
  // v4 (E3): la ficha de la derecha va en pestañas, elegidas en la URL (?ficha=). En celular, «chat» muestra la conversación.
  const fichas: Ficha[] = conv && esProveedor(conv.tipo_contacto) ? ['contacto', 'historial'] : ['cotizar', 'mercado', 'contacto', 'historial'];
  const ficha: Ficha = fichas.includes(sp.ficha as Ficha) ? (sp.ficha as Ficha) : (fichas[0] ?? 'contacto');
  const verFichaCel = !!conv && fichas.includes(sp.ficha as Ficha);
  const titulo = (c: Conversacion) => c.clientes?.nombre ? `${c.nombre_perfil ? `${c.nombre_perfil} · ` : ''}${c.clientes.nombre}` : c.nombre_perfil || telefonoLegible(c.telefono);

  // Línea de tiempo: mensajes y notas internas juntos.
  type Item = { clave: string; momento: string; mensaje?: Mensaje; nota?: Nota };
  const items: Item[] = [
    ...mensajes.map((x) => ({ clave: `m${x.id}`, momento: x.momento, mensaje: x })),
    ...notas.filter((x) => !mensajes.length || x.creado_en >= (mensajes[0]?.momento ?? '')).map((x) => ({ clave: `n${x.id}`, momento: x.creado_en, nota: x })),
  ].sort((a, b) => Date.parse(a.momento) - Date.parse(b.momento));

  const espera = conv?.pendiente_desde ? minDe(conv) : null;
  // A1: último análisis de la conversación abierta (si llegó algo después, se está analizando).
  const anConv = conv ? analisisDe.get(conv.id) : undefined;
  const fallido = conv ? sinAnalizar.get(conv.id) : undefined;
  const anAlDia = conv && anConv ? analisisVigente(conv) === anConv : false;
  // Celular: la que más espera (pasó el aviso) va arriba en rojo o dorado.
  const masAntigua = [...pendientes].filter((c) => minDe(c) >= aviso && !sinClasificar(c)).sort((a, b) => minDe(b) - minDe(a))[0] ?? null;
  const escaladaTexto = (c: Conversacion) => {
    const e = escaladas.get(c.id);
    return e?.escalada_a ? `Escalada a ${primerNombre(nombre(e.escalada_a))}${e.escalada_en ? ` · ${momentoCorto(e.escalada_en, hoy)}` : ''}` : null;
  };
  // Recién respondida (hoy): franja verde «ya no está pendiente».
  const respondida = conv && !conv.pendiente_desde && tiempo && fechaLaPaz(tiempo.respondido_en) === hoy
    ? { hora: horaLaPaz(tiempo.respondido_en), min: Math.max(0, Math.round((Date.parse(tiempo.respondido_en) - Date.parse(tiempo.entrante_en)) / 60_000)) }
    : null;
  const atiendeConv = conv ? nombre(conv.asignado_a) : undefined;
  // Revisión v2: la espera en una etiqueta corta dentro de la banda del análisis; la regla completa, al pasar el mouse.
  const esperaChip = conv && espera != null && cuentaMeta(conv.tipo_contacto)
    ? pausada(conv)
      ? { texto: `Llegó fuera de horario · cuenta desde ${apertura ?? 'la apertura'}`, rojo: false }
      : { texto: [espera >= aviso ? 'Vencida' : null, `${minutosLegibles(espera)} laborales`, !abierto && apertura ? `sigue ${apertura}` : null,
          escaladaTexto(conv)].filter(Boolean).join(' · '), rojo: espera >= aviso }
    : null;
  const esperaRegla = conv && sinClasificar(conv)
    ? `Sin clasificar: a los ${aviso} min avisa a ${primerNombre(atiendeConv)}, pero no escala. Clasifique el contacto.`
    : `${aviso} min: aviso a ${primerNombre(atiendeConv)} (ámbar) · 1 h: queda sin dueño y se avisa a la encargada de turno (si la dueña es ella, a ${primerNombre(escalaA)}); cualquiera puede tomarla.`;
  const ventanaMs = conv?.ultimo_entrante_en ? Date.parse(conv.ultimo_entrante_en) + 24 * 3600_000 - Date.now() : -1;
  // Redactar (W2c): responder (ventana abierta), plantilla (siempre) o nota interna.
  const puedeEnviar = !!estado?.puede_enviar && !!conv?.telefono;
  const modoPedido = sp.modo as Modo | undefined;
  const modo: Modo = !puedeEnviar ? 'nota'
    : modoPedido === 'nota' || modoPedido === 'plantilla' ? modoPedido
    : ventanaMs > 0 ? 'responder' : 'plantilla';
  let plantillas: Plantilla[] = [];
  let errorPlantillas: string | undefined;
  if (conv && modo === 'plantilla') ({ plantillas, error: errorPlantillas } = await leerPlantillas());

  // Revisión bandeja escritorio: cada dato en un solo lugar y los números cuadran.
  const ahora = Date.now();
  const cierra = abierto ? cierraA(horarioValor, ahora) : null;
  const aperturaPeru = typeof aperturaData === 'string' ? horaPeru(aperturaData) : null;
  const atender = [...pendientes, ...enPausa];
  const urgentesAtender = atender.filter(esUrgente).length;
  const grupoIA = (c: Conversacion) => grupoDeIntencion(intencionDe(analisisVigente(c)));
  const cuentaGrupo = Object.fromEntries(GRUPOS_IA.map((g) => [g.id, atender.filter((c) => grupoIA(c) === g.id).length])) as Record<GrupoIA, number>;
  const misPendientes = atender.filter((c) => c.asignado_a === yo && !sinDueno(c)).length;
  const sinDuenoLista = atender.filter(sinDueno).sort((a, b) => minDe(b) - minDe(a));
  // Aviso de cierre: escribieron = esperan respuesta (en pausa) + no la necesitan.
  const escribieron = cerrado ? activas.filter((c) => c.ultimo_entrante_en && Date.parse(c.ultimo_entrante_en) >= Date.parse(cerrado.desde)).length : 0;
  const noNecesitan = Math.max(0, escribieron - enPausa.length);
  // Turno: abierto, quien atiende; cerrado, quién abre.
  let turnoTexto = '';
  // v4: quién abre, dentro de la única etiqueta de estado de la cabecera.
  let abreNombre: string | null = null;
  if (abierto) {
    turnoTexto = `Encargada de turno: ${primerNombre(nombre(estado?.atiende_ahora ?? estado?.responsable ?? null))}`;
  } else if (typeof aperturaData === 'string') {
    const { data: turnoAp } = await supabase.rpc('wa_turno_de', { p_fecha: fechaLaPaz(aperturaData) });
    const abre = nombre(((turnoAp ?? []) as { responsable: string | null }[])[0]?.responsable ?? null);
    abreNombre = abre ? primerNombre(abre) : null;
    const hoyTexto = !estado?.responsable ? `${mayuscula(diaSemana(new Date(ahora).toISOString()))} sin turno · ` : '';
    const cuando = fechaLaPaz(aperturaData) === hoy ? `Hoy ${horaLaPaz(aperturaData).replace(/^0/, '')}` : mayuscula(diaSemana(aperturaData));
    turnoTexto = `${hoyTexto}${cuando} abre ${abre ? primerNombre(abre) : '(sin turno cargado)'}`;
  }
  // Más de 15 min: con el local abierto son rojas; cerrado, solo se informa.
  const detalleMinutos = (c: Conversacion) => {
    const total = minDe(c);
    if (!abierto || !c.pendiente_desde) return minutosLegibles(total);
    const deHoyMin = Math.min(total, minutosLaboralesHoy(horarioValor, Date.parse(c.pendiente_desde), ahora));
    const antes = minutosEnteros(total - deHoyMin);
    return antes > 0 ? `${minutosLegibles(total)} (${antes} del ${diaSemana(c.pendiente_desde)} + ${minutosEnteros(deHoyMin)} hoy)` : minutosLegibles(total);
  };
  // Reparto de la apertura: lo que quedó del cierre (pendiente desde antes de abrir, o respondido hoy) por persona.
  const finCierre = cerrado?.hasta ? Date.parse(cerrado.hasta) : null;
  const aperturaHoyMs = finCierre != null && fechaLaPaz(cerrado!.hasta!) === hoy ? finCierre : null;
  const reparto = abierto && aperturaHoyMs != null && cerrado
    ? activas.filter((c) => cuentaMeta(c.tipo_contacto) && (
      (c.pendiente_desde && Date.parse(c.pendiente_desde) < aperturaHoyMs)
      || (!c.pendiente_desde && c.ultimo_entrante_en && Date.parse(c.ultimo_entrante_en) >= Date.parse(cerrado.desde)
        && Date.parse(c.ultimo_entrante_en) < aperturaHoyMs && !!c.ultimo_saliente_en && Date.parse(c.ultimo_saliente_en) >= aperturaHoyMs)))
    : [];
  // Bandeja v3: las cifras cuadran. Por responder = lo de cada dueño + sin dueño (la cifra «Reparto» es la de ahora).
  const repartoPorPersona = [...atender.filter((c) => !sinDueno(c)).reduce((m, c) => {
    const k = primerNombre(nombre(c.asignado_a));
    return m.set(k, (m.get(k) ?? 0) + 1);
  }, new Map<string, number>())].sort((a, b) => b[1] - a[1]);
  const masDeUnaHora = atender.filter((c) => !pausada(c) && colorEspera(minDe(c)) === 'rojo').sort((a, b) => minDe(b) - minDe(a));
  const pruebasPendientes = modoPrueba ? activas.filter((c) => esPrueba(c) && !!c.pendiente_desde) : [];
  const duenoTexto = (c: Conversacion) => (sinDueno(c) ? 'sin dueño' : c.asignado_a === yo ? 'tuya' : primerNombre(nombre(c.asignado_a)));
  // Panel sin conversación elegida: el orden sugerido (cerrado: para todos; abierto: lo de quien mira).
  const baseOrden = abierto ? atender.filter((c) => c.asignado_a === yo && !sinDueno(c)) : atender.filter((c) => !sinDueno(c));
  // Uno por uno: urgentes y, cerrado, quien escribió antes del cierre; abierto, lo que ya pasó el aviso.
  const individuales = baseOrden.filter((c) => esUrgente(c) || (abierto ? colorEspera(minDe(c)) !== 'ninguno' : grupo(c) === 'responder'))
    .sort((a, b) => Number(esUrgente(b)) - Number(esUrgente(a)) || minDe(b) - minDe(a));
  const restoOrden = baseOrden.filter((c) => !individuales.includes(c));
  const verOrden: Filtro = abierto ? 'mias' : 'sin';
  type Paso = { clave: string; titulo: string; ayuda: string; href: string; ir: string; rojo?: boolean; ambar?: boolean };
  const pasosOrden: Paso[] = [
    ...individuales.map((c): Paso => {
      const an = analisisVigente(c);
      const color = colorEspera(minDe(c));
      const vencida = abierto && color !== 'ninguno';
      return {
        clave: c.id, titulo: titulo(c), href: enlace({ c: c.id }), ir: 'Abrir', rojo: esUrgente(c) || color === 'rojo', ambar: !esUrgente(c) && color === 'ambar',
        ayuda: esUrgente(c) ? `Urgente${an?.motivo_prioridad ? `: ${an.motivo_prioridad}` : ''}`
          : vencida ? `${an?.resumen ? `${an.resumen} · ` : ''}espera ${minutosLegibles(minDe(c))}`
          : abierto ? `Espera ${minutosLegibles(minDe(c))}`
          : `Espera desde el ${c.pendiente_desde ? diaSemana(c.pendiente_desde) : 'cierre'}: responder primero`,
      };
    }),
    ...GRUPOS_IA.map((g) => ({ g, n: restoOrden.filter((c) => grupoIA(c) === g.id).length })).filter((x) => x.n > 0).map(({ g, n }): Paso => ({
      clave: g.id, titulo: `${n} ${n === 1 ? g.uno : g.varios}`, ayuda: g.ayuda, href: enlace({ ver: verOrden, ia: g.id, c: null }), ir: `Ver ${n}`,
    })),
  ];
  const otrasOrden = restoOrden.filter((c) => !grupoIA(c)).length;
  if (otrasOrden > 0) pasosOrden.push({ clave: 'otras', titulo: `${otrasOrden} ${otrasOrden === 1 ? 'otra conversación' : 'otras conversaciones'}`, ayuda: 'Sin análisis o de otro tipo: revisar en la lista', href: enlace({ ver: verOrden, ia: null, c: null }), ir: `Ver ${otrasOrden}` });
  const restoEquipo = abierto ? [...atender.filter((c) => c.asignado_a !== yo && !sinDueno(c)).reduce((m, c) => {
    const k = c.asignado_a ?? '';
    return m.set(k, [...(m.get(k) ?? []), c]);
  }, new Map<string, Conversacion[]>())].map(([k, cs]) => {
    const partes = GRUPOS_IA.map((g) => ({ g, n: cs.filter((c) => grupoIA(c) === g.id).length })).filter((x) => x.n > 0).map(({ g, n }) => `${n} ${n === 1 ? g.uno : g.varios}`);
    const otras = cs.filter((c) => !grupoIA(c)).length;
    if (otras) partes.push(`${otras} ${otras === 1 ? 'otra' : 'otras'}`);
    return `${primerNombre(nombre(k))}: ${partes.join(', ')}`;
  }) : [];

  return (
    <>
    <AvisoLectura />
    <div className={`wa-bandeja${conv ? ' con-conversacion' : ''}${verFichaCel ? ' wa4-ver-ficha' : ''}`}>
      <RefrescoPeriodico segundos={30} />
      <header className="wa-cabecera wa-cab2 wa4-cab">
        <div className="wa4-cab-titulo">
          <h1>WhatsApp comercial</h1>
          <p className={`wa-pildora-celular${abierto ? '' : ' cerrado'}`}>{abierto ? `Abierto · turno ${primerNombre(nombre(estado?.atiende_ahora ?? estado?.responsable ?? null))}` : `Cerrado${apertura ? ` · abre ${apertura}` : ''}`}</p>
          {/* v4: un solo estado (abierto/cerrado + quién atiende o abre); el detalle, al pasar el mouse. */}
          <span className={`wa-chip-estado wa4-estado ${abierto ? 'abierto' : 'cerrado'}`}
            title={`${turnoTexto}${aperturaPeru && !abierto ? ` · Perú ${aperturaPeru}` : ''} · Horario: ${horarioLinea}`}>
            <span className="wa4-punto" aria-hidden="true" />
            {abierto
              ? `Abierto${cierra ? ` · cierra ${cierra}` : ''} · ${primerNombre(nombre(estado?.atiende_ahora ?? estado?.responsable ?? null))}`
              : `Cerrado${apertura ? ` · abre ${apertura}` : ''}${abreNombre ? ` · ${abreNombre}` : ''}`}
          </span>
          {analisisEstado?.activo && (
            <span className="wa-pildora-analisis" title="La IA lee y clasifica cada mensaje, de día y de noche. Nunca responde al cliente. El costo está en Reglas de atención.">
              <span className="wa-aviso-punto" aria-hidden="true" /> IA 24/7
            </span>
          )}
          {analisisEstado && !analisisEstado.activo && analisisEstado.apagado_motivo === 'limite' && (
            <span className="wa-pildora-analisis apagado">Análisis 24/7 apagado: llegó al límite de gasto del mes</span>
          )}
        </div>
        <div className="wa4-cab-acciones">
            <form action={cambiarAusente}>
              <input type="hidden" name="ausente" value={estado?.yo_ausente ? 'no' : 'si'} />
              <button className={`wa-interruptor${estado?.yo_ausente ? ' activo' : ''}`} role="switch" aria-checked={!!estado?.yo_ausente}
                title={estado?.yo_ausente ? 'Está ausente: lo nuevo y los avisos van a su respaldo. Toque para volver.' : 'Toque si se ausenta: lo nuevo y los avisos irán a su respaldo.'}>
                <span className="wa-interruptor-pista" aria-hidden="true"><span /></span>
                Ausente{estado?.yo_ausente ? ': sí' : ''}
              </button>
            </form>
            <BotonAvisos />
            <details className="wa-mas">
              <summary>Más ▾</summary>
              <div>
                {estado?.envio_modo !== 'activo' && (
                  <p className="wa-chip-prueba wa4-mas-prueba">{estado?.envio_modo === 'apagado' ? 'Envío apagado: responda desde el celular de la oficina.' : 'Modo prueba: responda desde el celular de la oficina. Los chats de prueba no cuentan.'}</p>
                )}
                <Link href="/comercial/whatsapp/resumen">Resumen de la mañana</Link>
                <Link href="/comercial/whatsapp/clasificar">Clasificar contactos</Link>
                <Link href="/comercial/whatsapp/reglas">Reglas de atención (horario, avisos y costo del análisis)</Link>
                <Link href="/comercial/atencion">Tablero de atención (metas y embudo)</Link>
                <Link href="/comercial/llamadas">Llamadas</Link>
                <Link href="/comercial/rescate">Rescate de consultas antiguas</Link>
                <p className="wa-ayuda">Horario: {horarioLinea} (Perú: una hora menos). Número: +591 633 65043.</p>
                {abierto && aperturaHoyMs != null && (
                  <p className="wa-ayuda">Lo que llegó de noche empezó a contar a las {horaLaPaz(new Date(aperturaHoyMs).toISOString()).replace(/^0/, '')}: ámbar a los {aviso} min y sin dueño a la hora.</p>
                )}
                {estado?.es_admin && (
                  <div className="wa-mas-config">
                    <h3>Responder desde el panel</h3>
                    <p className="wa-ayuda">
                      {estado.envio_modo === 'activo' ? 'Activo para administración, gerencia y comercial.'
                        : estado.envio_modo === 'apagado' ? 'Apagado: se responde solo desde el celular.'
                        : 'En prueba: solo administración puede enviar. Pruebe escribiéndose desde su celular personal y respondiendo aquí.'}
                    </p>
                    <div className="wa-config-botones">
                      {(['prueba', 'activo', 'apagado'] as const).filter((m) => m !== estado.envio_modo).map((m) => (
                        <form key={m} action={configurarEnvio}>
                          <input type="hidden" name="modo" value={m} />
                          <button className={m === 'activo' ? 'boton' : 'boton secundario'}>
                            {m === 'activo' ? 'Activar para el equipo' : m === 'prueba' ? 'Volver a prueba' : 'Apagar'}
                          </button>
                        </form>
                      ))}
                    </div>
                    <h3>Mensaje fuera de horario</h3>
                    <p className="wa-ayuda">
                      {estado.fuera_horario_activo
                        ? 'Encendido: fuera de horario se responde solo, una vez cada 12 h por conversación.'
                        : 'Apagado. Al encenderlo, apague el mensaje de ausencia de la app WhatsApp Business ese mismo día, para que el cliente no reciba dos.'}
                    </p>
                    <form action={configurarEnvio}>
                      <input type="hidden" name="fuera_horario" value={estado.fuera_horario_activo ? 'no' : 'si'} />
                      <button className="boton secundario">{estado.fuera_horario_activo ? 'Apagar mensaje automático' : 'Encender mensaje automático'}</button>
                    </form>
                  </div>
                )}
              </div>
            </details>
        </div>
      </header>
      {!conv && masAntigua && (
        <Link href={enlace({ c: masAntigua.id })} className={`wa-alerta-celular ${escaladaTexto(masAntigua) ? 'rojo' : 'oro'}`}>
          <strong>{titulo(masAntigua)} espera hace {minutosLegibles(minDe(masAntigua))}</strong>
          <small>{escaladaTexto(masAntigua) ?? `Aviso enviado a ${primerNombre(nombre(masAntigua.asignado_a))}`} · tocar para responder</small>
        </Link>
      )}
      {!conv && (
        <div className="wa-cifras wa4-cifras" aria-label="Resumen">
          <div className="wa-cifra">
            <strong className={atender.length ? 'rojo' : undefined}>{atender.length}</strong>
            <span>
              <b>Por responder</b>
              <small className={urgentesAtender || sinDuenoLista.length ? 'rojo' : undefined}>
                {[urgentesAtender ? `${urgentesAtender} urgente${urgentesAtender === 1 ? '' : 's'}` : null,
                  `${misPendientes} tuya${misPendientes === 1 ? '' : 's'}`,
                  sinDuenoLista.length ? `${sinDuenoLista.length} sin dueño` : null].filter(Boolean).join(' · ')}
              </small>
            </span>
          </div>
          <div className="wa-cifra">
            <strong className={masDeUnaHora.length ? 'rojo' : undefined}>{masDeUnaHora.length}</strong>
            <span>
              <b>Esperando más de 1 h</b>
              <small>{masDeUnaHora[0] ? `${primerNombre(titulo(masDeUnaHora[0]))} · ${detalleMinutos(masDeUnaHora[0])} · ${duenoTexto(masDeUnaHora[0])}` : 'Ninguna'}</small>
            </span>
          </div>
          <div className="wa-cifra">
            <strong className="verde">{resumen?.mediana_util_laboral_min != null && Number(resumen.respuestas) > 0 ? `${Math.round(Number(resumen.mediana_util_laboral_min))} min` : '—'}</strong>
            <span>
              <b>Respuesta hoy</b>
              <small>
                {Number(resumen?.respuestas ?? 0) > 0
                  ? `Mediana · meta ${aviso} min${resumen?.dentro_meta_pct != null ? ` · ${Math.round(Number(resumen.dentro_meta_pct))} % dentro` : ''}`
                  : `Meta ${aviso} min · aún sin respuestas`}
              </small>
            </span>
          </div>
          <div className="wa-cifra">
            <span>
              <b>{abierto && reparto.length > 0 ? `Reparto (desde las ${horaLaPaz(cerrado!.hasta!).replace(/^0/, '')})` : 'Reparto'}</b>
              <small>{repartoPorPersona.length ? repartoPorPersona.map(([p, n]) => `${p} ${n}`).join(' · ') : 'Nadie tiene chats por responder'}</small>
            </span>
            {estado?.puede_configurar && atender.length > 0 && (
              <details className="wa-cambiar-reparto">
                <summary>Cambiar</summary>
                <div>
                  <p className="wa-ayuda">Pase cada conversación a otra persona. Queda en el historial de la conversación.</p>
                  {atender.map((c) => (
                    <FormularioAccion key={c.id} accion={pasar} boton="Pasar" clase="wa-reparto-fila">
                      <input type="hidden" name="conversacion" value={c.id} />
                      <span><strong>{titulo(c)}</strong><small>Ahora: {sinDueno(c) ? 'sin dueño' : primerNombre(nombre(c.asignado_a))}</small></span>
                      <select name="usuario" defaultValue="" aria-label={`Pasar ${titulo(c)} a`}>
                        <option value="" disabled>Pasar a…</option>
                        {equipo.filter((m) => m.id !== c.asignado_a).map((m) => (
                          <option key={m.id} value={m.id}>{m.nombre}{m.ausente ? ' (ausente)' : ''}</option>
                        ))}
                      </select>
                    </FormularioAccion>
                  ))}
                </div>
              </details>
            )}
          </div>
        </div>
      )}


      <div className="wa-columnas">
        {/* Lista */}
        <section className="wa-lista" aria-label="Conversaciones">
          <div className="wa-lista-arriba">
            <form className="wa-buscar wa4-buscar" action="/comercial/whatsapp" role="search">
              {/* key: al cambiar de filtro el cuadro siempre muestra la búsqueda vigente. */}
              <input key={q} type="search" name="q" defaultValue={sp.q ?? ''} placeholder="Buscar nombre, número o cliente" aria-label="Buscar en todos los chats" />
              {/* v4: se busca con Enter; el botón queda para lectores de pantalla. */}
              <button type="submit" className="sr-only">Buscar</button>
              {q && <Link href={enlace({ q: null, c: null })} className="wa-buscar-quitar" aria-label="Quitar búsqueda">×</Link>}
            </form>
            {q && (
              <p className="wa-busqueda-activa">
                {lista.length ? `${lista.length} chat${lista.length === 1 ? '' : 's'} con «${sp.q?.trim()}» (en todas las conversaciones, también el archivo)` : `Ningún chat con «${sp.q?.trim()}». Pruebe con parte del nombre o los últimos dígitos del número.`}
                <Link href={enlace({ q: null, c: null })}>Quitar búsqueda</Link>
              </p>
            )}
            {!q && <nav className="wa-segmento wa4-pestanas" aria-label="Filtros">
              {FILTROS.filter((f) => f !== 'archivo').map((f) => (
                <Link key={f} href={enlace({ ver: f, c: null })} className={f === ver ? 'activo' : undefined} aria-current={f === ver ? 'true' : undefined}>
                  {NOMBRE_FILTRO[f]}{cuenta[f] ? <span className="wa4-cuenta"> {cuenta[f]}</span> : null}
                </Link>
              ))}
            </nav>}
            {!q && (
              <nav className="wa4-filtros" aria-label="Filtros del análisis">
                {/* v4: los temas del análisis en un solo desplegable; «Urgentes» aparte. */}
                <details className="wa4-tema">
                  <summary>Tema: {ia && ia !== 'urgentes' ? GRUPOS_IA.find((g) => g.id === ia)?.filtro : 'todos'}</summary>
                  <div>
                    <Link href={enlace({ ia: null, c: null })} className={!ia || ia === 'urgentes' ? 'activo' : undefined}>Todos</Link>
                    {GRUPOS_IA.map((g) => (
                      <Link key={g.id} href={enlace({ ia: g.id, c: null })} className={ia === g.id ? 'activo' : undefined}>
                        {g.filtro}<span>{cuentaGrupo[g.id]}</span>
                      </Link>
                    ))}
                  </div>
                </details>
                {urgentesAtender > 0 && (
                  <Link href={enlace({ ia: ia === 'urgentes' ? null : 'urgentes', c: null })} className={`wa4-urgentes${ia === 'urgentes' ? ' activo' : ''}`}>
                    <span className="wa4-punto rojo" aria-hidden="true" />Urgentes {urgentesAtender}
                  </Link>
                )}
                <Link href={enlace({ ver: ver === 'archivo' ? 'sin' : 'archivo', ia: null, c: null })} className={`wa4-archivo${ver === 'archivo' ? ' activo' : ''}`}>Archivo</Link>
              </nav>
            )}
          </div>
          {mostradas.length === 0 && <p className="wa-vacio">{q ? 'No hay conversaciones con esa búsqueda.' : ver === 'sin' ? 'No hay conversaciones esperando respuesta.' : 'No hay conversaciones aquí.'}</p>}
          <ul className="wa-filas">
            {mostradas.map((c) => {
              const u = ultimos.get(c.id);
              const entrante = u?.direccion === 'entrante' ? u : entrantes.get(c.id);
              const g = grupo(c);
              const enPausaFila = g === 'pausada';
              const min = c.pendiente_desde && !enPausaFila ? minDe(c) : null;
              const cuentaFila = cuentaChat(c);
              const color = min != null && cuentaFila ? colorEspera(min) : 'ninguno';
              const sinDuenoFila = sinDueno(c);
              const pruebaFila = esPrueba(c);
              // Pendiente y lo último fue nuestro: solo salió la respuesta automática (una respuesta de persona quita la espera).
              const soloAutomatica = !!c.pendiente_desde && u?.direccion === 'saliente';
              const quien = nombre(c.asignado_a);
              const an = analisisVigente(c);
              const urgente = esUrgente(c);
              const intencion = intencionDe(an);
              const porClasificar = !c.tipo_contacto && !c.cliente_id && !c.archivada;
              const sugerido = porClasificar ? an?.tipo_sugerido ?? null : null;
              // Bandeja v3: toda fila muestra su dueño (Tuya, nombre o Sin dueño).
              const escalada = escaladas.get(c.id)?.escalada_a ?? null;
              const dueno = sinDuenoFila ? `Sin dueño${escalada ? ` · avisado a ${primerNombre(nombre(escalada))}` : ''}`
                : c.asignado_a === yo ? 'Tuya' : quien ? primerNombre(quien) : c.archivada ? 'Historial' : 'Sin dueño';
              return (
                <li key={c.id}>
                  <Link href={enlace({ c: c.id })} className={`wa-fila wa4-fila${c.id === id ? ' activa' : ''}${urgente || color === 'rojo' ? ' borde-rojo' : color === 'ambar' ? ' borde-ambar' : enPausaFila ? ' borde-pausa' : ''}${(cuentaFila || pruebaFila) && g !== 'cerrada' ? '' : ' apagada'}`}>
                    <span className="wa-avatar">{iniciales(c.clientes?.nombre ?? c.nombre_perfil, c.telefono)}</span>
                    <span className="wa-fila-cuerpo">
                      <span className="wa-fila-linea">
                        <strong>{titulo(c)}</strong>
                        {min != null && cuentaFila
                          ? <span className={`wa-reloj${color === 'rojo' ? ' rojo' : color === 'ambar' ? ' oro' : ''}`} aria-label={`Espera ${minutosLegibles(min)} de horario laboral`}>
                              {abierto ? minutosLegibles(min) : `${c.pendiente_desde ? `${fechaLaPaz(c.pendiente_desde) === hoy ? horaLaPaz(c.pendiente_desde) : aperturaLegible(c.pendiente_desde)} · ` : ''}${minutosLegibles(min)} laborales`}
                            </span>
                          : enPausaFila && c.pendiente_desde ? <span className="wa-hora">{fechaLaPaz(c.pendiente_desde) === hoy ? horaLaPaz(c.pendiente_desde) : aperturaLegible(c.pendiente_desde)}</span>
                          : u ? <span className="wa-hora">{momentoCorto(u.momento, hoy)}</span> : null}
                      </span>
                      <span className={`wa-fila-texto wa-fila-cita${c.no_leidos > 0 ? ' sin-leer' : ''}`} title={an?.resumen ?? undefined}>
                        {entrante ? `«${resumenMensaje(entrante)}»` : u ? resumenMensaje(u) : 'Sin mensajes'}
                      </span>
                      {/* v4: una sola línea gris (urgente · tema · dueño); sin fondos ni etiquetas de colores. */}
                      <span className="wa-fila-pie wa4-meta">
                        {urgente && <b className="wa4-urgente" title={an?.motivo_prioridad ?? undefined}>Urgente</b>}
                        {porClasificar
                          ? <span className="wa4-sin-clasificar">Sin clasificar{sugerido ? ` · parece ${nombreTipo(sugerido)}` : paisDe(c.telefono) ? ` · ${paisDe(c.telefono)}` : ''}</span>
                          : !cuentaFila && !pruebaFila && c.tipo_contacto ? <span>{nombreTipo(c.tipo_contacto)} · no cuenta</span> : null}
                        {[
                          pruebaFila ? 'Prueba · no cuenta' : null,
                          sinAnalizar.has(c.id) ? 'Sin analizar' : null,
                          an && u?.direccion !== 'saliente' && intencion && intencion !== 'cierre' ? nombreIntencion(intencion) : null,
                          an && prioridadDe(an) === 'no_requiere' && g !== 'cerrada' ? 'No requiere respuesta (análisis)' : null,
                          soloAutomatica ? 'solo respuesta automática' : null,
                          g === 'cerrada' ? 'No requiere respuesta' : dueno,
                        ].filter(Boolean).map((t) => <span key={t}>{t}</span>)}
                        {c.no_leidos > 0 && <span className="wa-no-leidos" aria-label={`${c.no_leidos} sin leer`}>{c.no_leidos}</span>}
                      </span>
                    </span>
                  </Link>
                </li>
              );
            })}
          </ul>
          {!q && ver !== 'archivo' && mostradas.length > 0 && (
            <p className="wa4-orden-nota" title={`Ámbar desde los ${aviso} min, rojo y sin dueño a la hora.`}>
              {modoOrden === 'espera' ? 'La que más espera, primero' : 'Lo último que llegó, arriba'}
            </p>
          )}
          {lista.length > mostradas.length && <p className="wa-mostrando">Mostrando {mostradas.length} de {lista.length} · use el buscador para encontrar las demás</p>}
        </section>

        {/* Conversación */}
        <section className="wa-conversacion wa4-conv" aria-label="Conversación">
          {!conv ? (
            <div className="wa-orden wa4-inicio">
              <h2>{abierto ? `Tu orden de hoy, ${primerNombre(nombre(yo))} · ${baseOrden.length}` : `Por dónde empezar el ${apertura ?? 'próximo turno'}`}</h2>
              {/* v4: el aviso de cierre pasa a ser la línea bajo el título. */}
              <p className="wa4-subtitulo">
                {!abierto && cerrado
                  ? <>Cerrado desde {aperturaLegible(cerrado.desde)} · {escribieron > 0
                      ? `escribieron ${escribieron} contacto${escribieron === 1 ? '' : 's'}: ${enPausa.length} espera${enPausa.length === 1 ? '' : 'n'} respuesta y ${noNecesitan} no la necesita${noNecesitan === 1 ? '' : 'n'}`
                      : 'todavía no escribió nadie'}{apertura ? ` · el tiempo corre desde ${apertura}` : ''}.</>
                  : 'Primero lo que lleva más tiempo esperando.'}
              </p>
              {pasosOrden.length === 0 && sinDuenoLista.length === 0 && <p className="wa-vacio">{abierto ? 'No tiene conversaciones por responder.' : 'No hay nada esperando respuesta.'}</p>}
              {(pasosOrden.length > 0 || sinDuenoLista.length > 0) && (
                <ol className="wa-orden-lista wa4-orden">
                  {pasosOrden.map((p, i) => (
                    <li key={p.clave}>
                      <Link href={p.href} className={`wa-orden-paso${p.rojo ? ' rojo' : p.ambar ? ' ambar' : ''}`}>
                        <span className="wa-orden-num">{i + 1}</span>
                        <span className="wa-orden-texto"><strong>{p.titulo}</strong><small>{p.ayuda}</small></span>
                        <span className="wa-orden-ir">{p.ir}</span>
                      </Link>
                    </li>
                  ))}
                  {/* v4: los «sin dueño» en la misma lista, con «Tomar» en la fila (antes, una caja aparte). */}
                  {sinDuenoLista.map((c, i) => {
                    const escalada = escaladas.get(c.id)?.escalada_a ?? null;
                    return (
                      <li key={`sd-${c.id}`} className="wa4-orden-sin-dueno">
                        <Link href={enlace({ c: c.id })} className={`wa-orden-paso${esUrgente(c) || colorEspera(minDe(c)) === 'rojo' ? ' rojo' : ''}`}>
                          <span className="wa-orden-num">{pasosOrden.length + i + 1}</span>
                          <span className="wa-orden-texto">
                            <strong>{titulo(c)}</strong>
                            <small>
                              Sin dueño · espera {minutosLegibles(minDe(c))}
                              {c.asignado_a ? ` · ${primerNombre(nombre(c.asignado_a))} no respondió en 1 h` : ''}
                              {escalada ? ` · avisado a ${primerNombre(nombre(escalada))}` : ''}
                            </small>
                          </span>
                          {c.asignado_a === yo && <span className="wa-orden-ir">Abrir</span>}
                        </Link>
                        {c.asignado_a !== yo && (
                          <form action={tomar} className="wa4-orden-tomar">
                            <input type="hidden" name="conversacion" value={c.id} />
                            <button className="wa4-tomar">Tomar</button>
                          </form>
                        )}
                      </li>
                    );
                  })}
                </ol>
              )}
              {pruebasPendientes.length > 0 && (
                <p className="wa4-nota-gris">
                  Chats de prueba (no cuentan): {pruebasPendientes.map((c, i) => (
                    <span key={c.id}>{i > 0 ? ', ' : ''}<Link href={enlace({ c: c.id })}>{titulo(c)}</Link></span>
                  ))}
                </p>
              )}
              {abierto && restoEquipo.length > 0 && <p className="wa4-nota-gris">Resto del equipo: {restoEquipo.join(' · ')}</p>}
              {!abierto && noNecesitan > 0 && (
                <p className="wa4-nota-gris">{noNecesitan === 1 ? 'El que no necesita respuesta está' : `Los ${noNecesitan} que no necesitan respuesta están`} en «Todas».</p>
              )}
              {/* v4: «Mi turno» (solicitudes abiertas) baja aquí, debajo del orden del día. */}
              {!errTurno && reglasAt?.solicitudes_activo !== false && (
                <MiTurno filas={(turnoData ?? []) as FilaTurno[]} verTodo={verTodoTurno} persona={personaTurno} equipo={equipo} />
              )}
            </div>
          ) : (
            <>
              <MarcarLeida conversacion={conv.id} noLeidos={conv.no_leidos} />
              <header className="wa-conv-cabecera">
                <Link href={enlace({ c: null })} className="wa-volver" aria-label="Volver a la lista">‹</Link>
                <div className="wa-conv-titulo">
                  <strong>{titulo(conv)}</strong>
                  <small>
                    {[conv.clientes || conv.nombre_perfil ? telefonoLegible(conv.telefono) : null,
                      !conv.cliente_id && !conv.tipo_contacto ? 'Número nuevo' : nombreTipo(conv.tipo_contacto),
                      paisDe(conv.telefono),
                      atiendeConv ? `atiende ${atiendeConv}` : conv.archivada ? 'historial' : 'sin asignar'].filter(Boolean).join(' · ')}
                  </small>
                </div>
                <div className="wa-conv-acciones">
                  {conv.asignado_a !== yo && (
                    // Revisión v2: «Tomar» es secundario; si ya la tiene otra persona, pide confirmar.
                    <FormularioAccion accion={tomarConfirmando} boton="Tomar" claseBoton="boton secundario" clase="wa-tomar"
                      confirmar={conv.asignado_a ? `${primerNombre(atiendeConv)} tiene asignada esta conversación. ¿Tomarla igual?` : undefined}>
                      <input type="hidden" name="conversacion" value={conv.id} />
                    </FormularioAccion>
                  )}
                  {/* v4: «No requiere respuesta» y «Pasar a» dentro de un solo menú «⋯». */}
                  <details className="wa4-mas-conv">
                    <summary aria-label="Más acciones" title="Más acciones">⋯</summary>
                    <div className="wa4-mas-conv-menu">
                  {conv.pendiente_desde && (
                    <details className="wa4-sub">
                      <summary>No requiere respuesta</summary>
                      <FormularioAccion accion={noRequiereRespuesta} boton="Quitar de pendientes">
                        <input type="hidden" name="conversacion" value={conv.id} />
                        <p className="wa-ayuda">Se quita de pendientes, se cierran las alertas y queda en el historial con su nombre, la hora y el motivo. Si el contacto vuelve a escribir, vuelve a pendientes.</p>
                        <fieldset className="wa-motivos">
                          <legend>Motivo</legend>
                          {MOTIVOS_SIN_RESPUESTA.map((m, i) => (
                            <label key={m.id}><input type="radio" name="motivo" value={m.id} defaultChecked={i === 0} /> {m.nombre}</label>
                          ))}
                        </fieldset>
                        <label>Detalle (obligatorio si es «Otro motivo»)<input name="detalle" maxLength={300} /></label>
                      </FormularioAccion>
                    </details>
                  )}
                  <details className="wa4-sub">
                    <summary>Pasar a otra persona</summary>
                    <FormularioAccion accion={pasar} boton="Pasar">
                      <input type="hidden" name="conversacion" value={conv.id} />
                      <label>
                        A quién
                        <select name="usuario" defaultValue="">
                          <option value="" disabled>Elegir…</option>
                          {equipo.filter((m) => m.id !== conv.asignado_a).map((m) => (
                            <option key={m.id} value={m.id}>{m.nombre}{m.ausente ? ' (ausente)' : ''}</option>
                          ))}
                        </select>
                      </label>
                    </FormularioAccion>
                  </details>
                    </div>
                  </details>
                </div>
              </header>
              <nav className="wa4-tabs-cel" aria-label="Ver">
                <Link href={enlace({ ficha: 'chat' })} className={!verFichaCel ? 'activa' : undefined}>Chat</Link>
                {fichas.map((f) => (
                  <Link key={f} href={enlace({ ficha: f })} className={verFichaCel && ficha === f ? 'activa' : undefined}>{NOMBRE_FICHA[f]}</Link>
                ))}
              </nav>
              {fallido && (
                <div className="wa-sin-analizar" role="alert">
                  <div>
                    <strong>{fallido.mensajes} mensaje{fallido.mensajes === 1 ? '' : 's'} sin analizar</strong>
                    <span>La IA falló 3 veces{fallido.error ? ` (${fallido.error})` : ''}. Si el contacto vuelve a escribir, se analizan junto con lo nuevo.</span>
                  </div>
                  <FormularioAccion accion={reintentarAnalisis} boton="Reintentar" clase="wa-sin-analizar-form">
                    <input type="hidden" name="conversacion" value={conv.id} />
                  </FormularioAccion>
                </div>
              )}
              {/* Revisión v2: una sola banda (espera + análisis + «Corregir»). Sin análisis, la franja de espera de siempre. */}
              {anConv ? (
                (() => {
                  // v4: tarjeta del análisis en 3 líneas. Línea 1: Urgente · qué quiere · meta gris · Corregir.
                  // Línea 2: resumen. Línea 3: un solo botón verde «Responder» y «Posponer ▾».
                  const urgentePend = prioridadDe(anConv) === 'urgente' && !!conv.pendiente_desde;
                  const intencion = nombreIntencion(intencionDe(anConv));
                  const responder = !!conv.pendiente_desde && puedeEnviar && ventanaMs > 0;
                  return (
                <div className={`wa-banda-analisis wa4-ia${urgentePend ? ' urgente' : ''}`}>
                  <div className="wa-banda-linea">
                    {urgentePend && <b className="wa4-ia-urgente">Urgente</b>}
                    {intencion && <strong className="wa4-ia-intencion">{intencion}</strong>}
                    {esperaChip && <span className={`wa4-ia-espera${esperaChip.rojo ? ' rojo' : ''}`} title={esperaRegla}>{esperaChip.texto}</span>}
                    <span className="wa-banda-meta">
                      {[`IA · ${momentoCorto(anConv.analizado_en ?? anConv.hasta_momento, hoy)}${anConv.fuera_horario ? ' (fuera de horario)' : ''}`,
                        anConv.tipo_sugerido && !conv.tipo_contacto ? nombreTipo(anConv.tipo_sugerido) : null,
                        prioridadDe(anConv) === 'urgente' ? (anConv.motivo_prioridad ?? null) : nombrePrioridad(prioridadDe(anConv)),
                        anConv.accion === 'cerro_espera' && !anConv.correccion ? 'Se quitó de pendientes (corrija si no es así)' : null,
                        anConv.correccion ? 'Corregido por el equipo' : null,
                        !anAlDia ? 'Llegaron mensajes nuevos: se están analizando' : null].filter(Boolean).join(' · ')}
                    </span>
                    {!anConv.correccion && <CorregirAnalisis a={anConv} />}
                  </div>
                  <p>{anConv.resumen ?? 'Sin resumen.'}</p>
                  {(responder || urgentePend) && (
                    <div className="wa-urgente-acciones wa4-ia-acciones">
                      {responder && (
                        <Link href={`${enlace({ modo: 'responder' })}#redactar`} className="boton">Responder</Link>
                      )}
                      {urgentePend && (
                        <details className="wa4-posponer">
                          <summary className="boton secundario">Posponer ▾</summary>
                          <div className="wa4-posponer-menu">
                            <form action={posponerUrgente}>
                              <input type="hidden" name="conversacion" value={conv.id} />
                              <button type="submit">{!abierto && apertura ? `Lo veo ${apertura}` : 'Recordar en 1 h'}</button>
                            </form>
                            <form action={noEsUrgente}>
                              <input type="hidden" name="analisis" value={anConv.id} />
                              <button type="submit">No es urgente</button>
                            </form>
                          </div>
                        </details>
                      )}
                    </div>
                  )}
                </div>
                  );
                })()
              ) : (
                <>
              {espera != null && cuentaMeta(conv.tipo_contacto) && (
                pausada(conv) ? (
                  <div className="wa-franja aviso">Llegó fuera de horario: el tiempo empieza a contar {apertura ? `el ${apertura}` : 'en la próxima apertura'}.</div>
                ) : escaladaTexto(conv) ? (
                  <div className="wa-franja rojo">{minutosLegibles(espera)} sin respuesta (horario laboral). {escaladaTexto(conv)}.</div>
                ) : sinClasificar(conv) ? (
                  <div className={`wa-franja ${colorEspera(espera) === 'rojo' ? 'rojo' : 'aviso'}`}>
                    {minutosLegibles(espera)} sin respuesta (horario laboral). Sin clasificar: a los {aviso} min avisa a {primerNombre(atiendeConv)}, pero no escala. Clasifique el contacto.
                  </div>
                ) : (
                  <div className={`wa-franja ${colorEspera(espera) === 'rojo' ? 'rojo' : 'aviso'}`}>
                    {minutosLegibles(espera)} sin respuesta (horario laboral). {esperaRegla}
                  </div>
                )
              )}
                </>
              )}
              {!conv.pendiente_desde && cuentaMeta(conv.tipo_contacto) && mensajes.at(-1)?.direccion === 'entrante' && !respondida && (
                <div className="wa-franja gris">El último mensaje del cliente no pide respuesta (cierre corto o «No requiere respuesta»).</div>
              )}
              {respondida && (
                <div className="wa-franja verde">Respondida a las {respondida.hora} ({minutosLegibles(respondida.min)}) · ya no está pendiente.</div>
              )}
              {reglasAt && reglasAt.solicitudes_activo !== false && cuentaMeta(conv.tipo_contacto) && (
                <PanelSolicitudes conversacion={conv.id} solicitudes={solicitudes} yo={yo} equipo={equipo} cotizaciones={cotizacionesConv}
                  manana={fechaLaPaz(new Date(Date.now() + 86400_000).toISOString())} />
              )}
              <div className="wa-mensajes">
                {items.length === 0 && <p className="wa-vacio">Todavía no hay mensajes guardados de esta conversación.</p>}
                {items.map((it, i) => {
                  const dia = diaLegible(it.momento, hoy);
                  const nuevoDia = i === 0 || diaLegible(items[i - 1]?.momento ?? '', hoy) !== dia;
                  return (
                    <div key={it.clave} className="wa-item">
                      {nuevoDia && <div className="wa-dia">{dia}</div>}
                      {it.nota ? (
                        <div className="wa-nota">
                          <strong>Nota interna · {nombre(it.nota.autor) ?? 'Equipo'} · {horaLaPaz(it.nota.creado_en)}</strong>
                          <p>{it.nota.texto}</p>
                        </div>
                      ) : it.mensaje ? <Burbuja m={it.mensaje} autor={autor(it.mensaje)} /> : null}
                    </div>
                  );
                })}
                <AlFinal clave={`${conv.id}-${items.length}`} />
              </div>
              <div id="redactar" className={`wa-redactar ${modo}`}>
                <nav className="wa-modos wa4-modos" aria-label="Qué escribir">
                  {puedeEnviar ? (
                    <>
                      {ventanaMs > 0
                        ? <Link href={enlace({ modo: 'responder' })} className={`wa-modo responder${modo === 'responder' ? ' activo' : ''}`} title={`Se envía por WhatsApp a ${telefonoLegible(conv.telefono)} y queda también en el celular de la oficina`}>Responder</Link>
                        : <span className="wa-modo apagado" title="Pasaron más de 24 h: solo plantilla">Responder</span>}
                      <Link href={enlace({ modo: 'plantilla' })} className={`wa-modo plantilla${modo === 'plantilla' ? ' activo' : ''}`}>Plantilla</Link>
                    </>
                  ) : <span className="wa-modo apagado">Responder</span>}
                  <Link href={enlace({ modo: 'nota' })} className={`wa-modo nota${modo === 'nota' ? ' activo' : ''}`} title="El cliente no la ve">Nota interna</Link>
                  {conv.ultimo_entrante_en && (
                    <span className={`wa4-ventana${ventanaMs > 0 ? '' : ' cerrada'}`}
                      title={ventanaMs > 0 ? 'Mientras la ventana está abierta se escribe texto libre. Después, solo plantilla aprobada por Meta.'
                        : `Venció ${aperturaLegible(new Date(Date.parse(conv.ultimo_entrante_en) + 24 * 3600_000).toISOString())}: para volver a escribir hace falta una plantilla aprobada por Meta.`}>
                      {ventanaMs > 0
                        ? `Ventana 24 h: quedan ${Math.floor(ventanaMs / 3600_000)} h ${Math.floor((ventanaMs % 3600_000) / 60_000)} min`
                        : 'Ventana 24 h cerrada: solo plantilla'}
                    </span>
                  )}
                </nav>
                {modo === 'responder' && (
                  <>
                    <Redactor conversacion={conv.id} respuestas={respuestas} precios={precios}
                      nombreContacto={(conv.nombre_perfil ?? '').split(' ')[0] ?? ''} yo={(nombre(yo) ?? '').split(' ')[0] ?? ''} />
                  </>
                )}
                {modo === 'plantilla' && (
                  <>
                    <p className="wa-ayuda">{ventanaMs > 0 ? 'Plantilla aprobada por Meta.' : 'Pasaron más de 24 h desde el último mensaje del cliente: WhatsApp solo permite una plantilla aprobada por Meta.'}</p>
                    {errorPlantillas ? <div className="mensaje-error">{errorPlantillas}</div>
                      : <SelectorPlantilla conversacion={conv.id} plantillas={plantillas} nombreCliente={conv.nombre_perfil ?? conv.clientes?.nombre ?? ''} />}
                  </>
                )}
                {modo === 'nota' && (
                  <>
                    {/* El modo prueba se ve en la cabecera; aquí solo el caso sin número. */}
                    {!conv.telefono && <p className="wa-ayuda">Esta conversación no tiene número: responda desde el celular de la oficina.</p>}
                    <FormularioAccion accion={agregarNota} boton="Guardar nota" clase="wa-form-nota">
                      <input type="hidden" name="conversacion" value={conv.id} />
                      <textarea name="nota" rows={3} maxLength={2000} placeholder="Escriba una nota para el equipo (precio acordado, qué falta, a quién llamar)…" aria-label="Nota interna" />
                    </FormularioAccion>
                  </>
                )}
              </div>
            </>
          )}
        </section>

        {/* Contacto */}
        {conv && (
          <aside className="wa-contacto wa4-ficha" aria-label="Ficha del contacto">
            <nav className="wa4-fichas" aria-label="Ficha">
              {fichas.map((f) => (
                <Link key={f} href={enlace({ ficha: f })} className={ficha === f ? 'activa' : undefined}>{NOMBRE_FICHA[f]}</Link>
              ))}
            </nav>
            <div className="wa4-ficha-cuerpo">
            {!conv.tipo_contacto && !conv.cliente_id && !conv.archivada && (
              // v4: clasificar pasa de la fila de la lista a la ficha del contacto.
              <div className="wa4-clasificar" aria-label="Clasificar este contacto">
                <span>Sin clasificar{anConv?.tipo_sugerido ? ` · parece ${nombreTipo(anConv.tipo_sugerido)}` : paisDe(conv.telefono) ? ` · ${paisDe(conv.telefono)}` : ''}</span>
                {anConv?.tipo_sugerido && (
                  <form action={ponerTipo}>
                    <input type="hidden" name="conversacion" value={conv.id} />
                    <input type="hidden" name="tipo" value={anConv.tipo_sugerido} />
                    <button className="wa4-enlace">Confirmar</button>
                  </form>
                )}
                <details className="wa-otro wa4-otro">
                  <summary>{anConv?.tipo_sugerido ? 'Otro…' : 'Clasificar…'}</summary>
                  <div>
                    {TIPOS_RAPIDOS.filter((t) => t !== anConv?.tipo_sugerido).map((t) => (
                      <form key={t} action={ponerTipo}>
                        <input type="hidden" name="conversacion" value={conv.id} />
                        <input type="hidden" name="tipo" value={t} />
                        <button>{nombreTipo(t)}</button>
                      </form>
                    ))}
                  </div>
                </details>
              </div>
            )}

            {ficha === 'cotizar' && (<>
            {anConv ? <PanelAnalisis a={anConv} conv={conv} prospecto={prospecto} /> : <p className="wa-ayuda">Todavía no hay análisis de esta conversación: los datos para cotizar aparecen cuando la IA la lea.</p>}
            {precios.length > 0 && !esProveedor(conv.tipo_contacto) && (
              <div className="wa-caja">
                <h3>Precio de lista vigente</h3>
                <ul className="wa-precios">
                  {(prospecto?.producto_id && precios.some((x) => x.producto_id === prospecto?.producto_id)
                    ? precios.filter((x) => x.producto_id === prospecto?.producto_id) : precios).slice(0, 6).map((x) => <li key={x.id}>{x.etiqueta}</li>)}
                </ul>
                <p className="wa-ayuda">Solo lectura. Para responder, use «+ Precio de lista» al escribir. El precio lo fija gerencia en Precios.</p>
              </div>
            )}
            {!conv.cliente_id && !esProveedor(conv.tipo_contacto) && (
              <details className="wa-caja oro wa4-prospecto">
                <summary>{prospecto ? 'Prospecto guardado · editar' : 'Guardar como prospecto'}</summary>
                <p className="wa-ayuda">Lo mínimo para no perderlo. Se completa después en {prospecto?.id ? <Link href={`/comercial/prospectos/${prospecto.id}`}>su ficha de prospecto</Link> : 'Prospectos'}.</p>
                <FormularioAccion accion={guardarProspecto} boton={prospecto ? 'Guardar cambios' : 'Guardar prospecto'} clase="wa-form-prospecto">
                  <input type="hidden" name="conversacion" value={conv.id} />
                  <label>Empresa o nombre<input name="empresa" maxLength={120} defaultValue={prospecto?.empresa ?? conv.nombre_perfil ?? ''} /></label>
                  <div className="wa-dos">
                    <label>País<input name="pais" maxLength={40} defaultValue={prospecto?.pais ?? paisSugerido(anConv?.datos?.destino, paisDe(conv.telefono), anConv?.pais)?.pais ?? ''} /></label>
                    <label>Camiones al mes<input name="camiones" inputMode="decimal" defaultValue={prospecto?.camiones_mes != null ? String(prospecto.camiones_mes) : ''} /></label>
                  </div>
                  <label>
                    Producto de interés
                    <select name="producto" defaultValue={prospecto?.producto_id ?? ''}>
                      <option value="">— Sin definir —</option>
                      {productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                  </label>
                  <fieldset className="wa-temperatura">
                    <legend>Temperatura</legend>
                    {TEMPERATURAS.map((t) => (
                      <label key={t.id} className={`wa-temp ${t.id}`}>
                        <input type="radio" name="temperatura" value={t.id} defaultChecked={(prospecto?.temperatura ?? 'por_aclarar') === t.id} />
                        {t.nombre}
                      </label>
                    ))}
                  </fieldset>
                  <label>Nota<textarea name="nota" rows={2} maxLength={500} defaultValue={prospecto?.nota ?? ''} /></label>
                </FormularioAccion>
              </details>
            )}
            </>)}

            {ficha === 'mercado' && (<>
            {!esProveedor(conv.tipo_contacto) && (
              <Suspense key={`mercado-${conv.id}`} fallback={<div className="wa-caja"><h3>Mercado</h3><p className="wa-ayuda">Cargando el mercado…</p></div>}>
                <PanelMercado conversacion={conv.id} />
              </Suspense>
            )}
            </>)}

            {ficha === 'contacto' && (<>
            <strong className="wa4-ficha-tel">{telefonoLegible(conv.telefono)}</strong>
            {(conv.tipo_contacto || conv.cliente_id || conv.archivada) && (<>
            <p className="wa-ayuda">Tipo de contacto (solo cliente y prospecto cuentan en la meta)</p>
            <div className="wa-tipos">
              {TIPOS_CONTACTO.map((t) => (
                <form key={t.id} action={ponerTipo}>
                  <input type="hidden" name="conversacion" value={conv.id} />
                  <input type="hidden" name="tipo" value={conv.tipo_contacto === t.id ? 'ninguno' : t.id} />
                  <button className={conv.tipo_contacto === t.id ? 'activo' : undefined} aria-pressed={conv.tipo_contacto === t.id}
                    disabled={t.id === 'cliente' && !!conv.cliente_id} title={t.id === 'cliente' && conv.cliente_id ? 'Está unida a un cliente' : undefined}>
                    {t.nombre}
                  </button>
                </form>
              ))}
            </div>
            </>)}
            {esProveedor(conv.tipo_contacto) && (
              <>
                <div className="wa-caja">
                  <h3>Transportista del catálogo</h3>
                  {!fichaTransp ? (
                    <p className="wa-ayuda">Esta función todavía no está habilitada. Avise al administrador del sistema.</p>
                  ) : fichaTransp.vinculado ? (
                    <p><strong>{fichaTransp.vinculado.nombre}</strong>{fichaTransp.vinculado.telefono ? <small> · {telefonoLegible(fichaTransp.vinculado.telefono)}</small> : null}</p>
                  ) : (
                    <p className="wa-ayuda">{fichaTransp.sugeridos.length ? 'Su número coincide con:' : 'Su número no está en Transportistas ni en Choferes. Elíjalo a mano si corresponde.'}</p>
                  )}
                  {fichaTransp?.sugeridos.map((t) => (
                    <FormularioAccion key={t.id} accion={vincularTransportista} boton="Vincular" claseBoton="boton secundario" clase="wa-sugerido-transp">
                      <input type="hidden" name="conversacion" value={conv.id} />
                      <input type="hidden" name="transportista" value={t.id} />
                      <span><strong>{t.nombre}</strong><small>{t.por === 'chofer' ? `Es el número de su chofer ${t.chofer ?? ''}` : 'Es el número del transportista'}</small></span>
                    </FormularioAccion>
                  ))}
                  {fichaTransp && (
                    <FormularioAccion accion={vincularTransportista} boton={fichaTransp.vinculado ? 'Cambiar' : 'Vincular'}>
                      <input type="hidden" name="conversacion" value={conv.id} />
                      <select name="transportista" defaultValue="" aria-label="Transportista">
                        <option value="" disabled>Buscar transportista…</option>
                        {fichaTransp.vinculado && <option value="ninguno">— Desvincular —</option>}
                        {fichaTransp.lista.filter((t) => t.id !== fichaTransp?.vinculado?.id).map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                      </select>
                    </FormularioAccion>
                  )}
                </div>
                <div className="wa-caja">
                  <h3>Qué hacer</h3>
                  {anConv?.resumen && <p>{anConv.resumen}</p>}
                  <dl className="wa-tiempos">
                    <dt>País</dt><dd>{anConv?.pais || paisDe(conv.telefono) || '—'}</dd>
                    {fichaTransp?.vinculado && <><dt>Camiones en curso</dt><dd>{fichaTransp.camiones_en_curso}</dd></>}
                  </dl>
                  {fichaTransp?.misiones.map((m) => <p key={m.id}><Link href={`/misiones/${m.id}`}>{m.codigo}</Link> · {m.etapa.replace('_', ' ')}</p>)}
                  <p className="wa-ayuda">El pago de fletes todavía no está en el sistema (módulo aparte).</p>
                </div>
              </>
            )}
            {!esProveedor(conv.tipo_contacto) && <div className="wa-caja">
              <h3>Cliente del catálogo</h3>
              {conv.clientes ? <p><strong>{conv.clientes.nombre}</strong></p> : <p className="wa-ayuda">No está unida a un cliente.</p>}
              <FormularioAccion accion={unirCliente} boton={conv.cliente_id ? 'Cambiar' : 'Unir'}>
                <input type="hidden" name="conversacion" value={conv.id} />
                <select name="cliente" defaultValue={conv.cliente_id ?? ''} aria-label="Cliente">
                  <option value="" disabled>Elegir cliente…</option>
                  {conv.cliente_id && <option value="ninguno">— Separar del cliente —</option>}
                  {clientes.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                </select>
              </FormularioAccion>
              {conv.cliente_id && contactoConv && (contactoConv.contacto_id ? (
                <div className="wa-contacto-unido">
                  <strong>✓ Unida al cliente · ¿cómo se llama este contacto?</strong>
                  <FormularioAccion accion={nombrarContacto} boton="Guardar" clase="wa-form-nombre-contacto">
                    <input type="hidden" name="conversacion" value={conv.id} />
                    <input name="nombre" maxLength={80} required aria-label="Nombre del contacto" defaultValue={contactoConv.contacto_nombre ?? ''} />
                  </FormularioAccion>
                  <small>{telefonoLegible(conv.telefono)} · el nombre viene del perfil de WhatsApp; corríjalo si es un apodo.</small>
                </div>
              ) : contactoConv.otros.length > 0 ? (
                <div className="wa-contacto-otro">
                  <strong>{telefonoLegible(conv.telefono)} ya es contacto de {contactoConv.otros.join(', ')}</strong>
                  <small>Un número solo puede ser contacto de un cliente, por eso no se agregó a {conv.clientes?.nombre ?? 'este cliente'}. Si es de otra empresa, cámbielo en Catálogos → Clientes.</small>
                </div>
              ) : contactoConv.puede ? (
                <div className="wa-contacto-unido">
                  <strong>Este número todavía no es contacto del cliente</strong>
                  <FormularioAccion accion={nombrarContacto} boton="Guardar como contacto" clase="wa-form-nombre-contacto">
                    <input type="hidden" name="conversacion" value={conv.id} />
                    <input name="nombre" maxLength={80} required aria-label="Nombre del contacto" defaultValue={conv.nombre_perfil ?? ''} />
                  </FormularioAccion>
                </div>
              ) : null)}
            </div>}
            {reglasAt && !esProveedor(conv.tipo_contacto) && (
              <div className="wa-caja">
                <h3>Llamadas</h3>
                <RegistrarLlamada conversacion={conv.id} cliente={conv.cliente_id} productos={productos.map((x) => x.nombre)} />
              </div>
            )}
            </>)}

            {ficha === 'historial' && (<>
            <div className="wa-caja gris">
              <h3>Tiempos</h3>
              <dl className="wa-tiempos">
                {conv.pendiente_desde ? (
                  <>
                    <dt>Espera desde</dt><dd>{horaLaPaz(conv.pendiente_desde)}</dd>
                    {alertas.filter((a) => a.pendiente_desde === conv.pendiente_desde).sort((a, b) => a.nivel.localeCompare(b.nivel)).map((a) => (
                      <AlertaFila key={a.nivel} a={a} nombre={nombre} aviso={aviso} />
                    ))}
                    <dt>Respuesta útil</dt><dd>Pendiente</dd>
                  </>
                ) : tiempo ? (
                  <>
                    <dt>Último mensaje del cliente</dt><dd>{horaLaPaz(tiempo.entrante_en)}</dd>
                    <dt>Primera respuesta</dt><dd>{horaLaPaz(tiempo.respondido_en)}</dd>
                    <dt>Respuesta útil</dt><dd>{tiempo.util_en ? horaLaPaz(tiempo.util_en) : 'Pendiente'}</dd>
                  </>
                ) : <><dt>Sin esperas medidas</dt><dd /></>}
              </dl>
            </div>

            <h3>Cambios de responsable y notas</h3>
            <ul className="wa-historial">
              {asignaciones.length === 0 && <li className="wa-ayuda">Sin cambios de responsable.</li>}
              {asignaciones.map((a) => (
                <li key={a.id}>
                  {momentoCorto(a.momento, hoy)} {a.a ? `Asignada a ${nombre(a.a) ?? 'otra persona'}` : 'Sin asignar'} ({MOTIVO[a.motivo] ?? a.motivo}
                  {a.motivo === 'pasar' && a.por ? ` por ${primerNombre(nombre(a.por))}` : ''})
                </li>
              ))}
              {notas.slice(-5).reverse().map((n) => <li key={n.id}>{momentoCorto(n.creado_en, hoy)} Nota interna de {nombre(n.autor) ?? 'el equipo'}</li>)}
            </ul>
            </>)}
            </div>
          </aside>
        )}
      </div>
    </div>
    </>
  );
}

type Ficha = 'cotizar' | 'mercado' | 'contacto' | 'historial';
const NOMBRE_FICHA: Record<Ficha, string> = { cotizar: 'Cotizar', mercado: 'Mercado', contacto: 'Contacto', historial: 'Historial' };

function AlertaFila({ a, nombre, aviso }: { a: Alerta; nombre: (id: string | null) => string | undefined; aviso: number }) {
  const esc = a.nivel === 'escalada' || a.nivel === 'gerencia';
  const quien = primerNombre(nombre(a.destinatario));
  return (
    <>
      <dt className={esc ? 'rojo' : undefined}>{esc ? `Sin dueño: aviso a ${quien} (1 h)` : `Aviso a ${quien} (${aviso} min)`}</dt>
      <dd className={esc ? 'rojo' : undefined}>{horaLaPaz(a.creado_en)}</dd>
    </>
  );
}

function Burbuja({ m, autor }: { m: Mensaje; autor: string | null }) {
  const sale = m.direccion === 'saliente';
  const adjunto = ETIQUETA_ADJUNTO[m.tipo];
  const disponible = m.media_estado === 'descargado' && !!m.media_ruta;
  const marca = sale ? (m.estado === 'leido' ? '✓✓ leído' : m.estado === 'entregado' ? '✓✓ entregado' : m.estado === 'fallido' ? '⚠ no enviado' : '✓ enviado') : null;
  // Enviado por el sistema (fuera de horario, proforma aceptada, copia del contrato): no es respuesta de una persona.
  const automatico = sale && m.origen === 'panel' && !m.enviado_por;
  // B3: autor visible en cada saliente (nombre de quien envió desde el panel, «desde el celular (autor desconocido)» o «automático»).
  // C10: si ya lleva el rótulo «Automático (no cuenta como respuesta)», el pie no lo repite.
  const desde = sale && !automatico ? autor : null;
  return (
    <div className={`wa-burbuja ${sale ? 'sale' : 'entra'}${automatico ? ' automatica' : ''}${m.borrado_en ? ' borrada' : ''}`}>
      {automatico && <span className="wa-burbuja-auto">Automático (no cuenta como respuesta)</span>}
      {adjunto && (
        (m.tipo === 'image' || m.tipo === 'sticker') && disponible ? (
          <a href={`/comercial/whatsapp/adjunto/${m.id}`} target="_blank" rel="noopener">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={`/comercial/whatsapp/adjunto/${m.id}`} alt={m.texto ?? 'Foto recibida'} className="wa-foto" loading="lazy" />
          </a>
        ) : (
          <div className="wa-adjunto">
            <span className="wa-adjunto-icono" aria-hidden="true">▤</span>
            <span className="wa-adjunto-texto">
              <strong>{m.nombre_archivo ?? adjunto}</strong>
              <small>{[adjunto, tamanoLegible(m.media_bytes),
                disponible ? 'guardado' : m.media_estado === 'no_disponible' ? 'ya no disponible en WhatsApp' : m.media_estado === 'fallido' ? 'no se pudo bajar' : 'bajando…'].filter(Boolean).join(' · ')}</small>
            </span>
            {disponible && <a href={`/comercial/whatsapp/adjunto/${m.id}`} target="_blank" rel="noopener">Abrir</a>}
          </div>
        )
      )}
      {!m.borrado_en && m.transcripcion && <p className="wa-transcripcion"><span>Transcripción del audio</span>{m.transcripcion}</p>}
      {!m.borrado_en && m.lectura && <p className="wa-transcripcion"><span>Leído por el análisis</span>{m.lectura}</p>}
      {m.borrado_en ? <p className="wa-ayuda">Mensaje eliminado por quien lo envió.</p>
        : m.texto ? <p>{m.texto}</p> : !adjunto ? <p className="wa-ayuda">({m.tipo === 'location' ? 'Ubicación' : m.tipo === 'contacts' ? 'Contacto' : 'Mensaje sin texto'})</p> : null}
      <small className="wa-burbuja-pie">
        {horaLaPaz(m.momento)}{m.editado_en ? ' · editado' : ''}{m.plantilla ? ' · plantilla' : ''}{desde ? ` · ${desde}` : ''}{marca ? ` · ${marca}` : ''}
      </small>
      {sale && m.estado === 'fallido' && (
        <div className="wa-fallido">
          <span>WhatsApp no lo entregó{m.error ? `: ${m.error}` : '.'}</span>
          {m.tipo === 'text' && m.texto && m.origen === 'panel' && (
            <form action={reintentar}>
              <input type="hidden" name="mensaje" value={m.id} />
              <button className="boton-texto">Reintentar</button>
            </form>
          )}
        </div>
      )}
    </div>
  );
}

/** A1: panel derecho del análisis (tipo sugerido, datos para cotizar, clasificación y «Corregir»). */
function PanelAnalisis({ a, conv, prospecto }: { a: Analisis; conv: Conversacion; prospecto: Prospecto | null }) {
  const datos = a.datos ?? {};
  // País del prospecto: guardado, o el que leyó el análisis; si no, por el destino o el código del número.
  const sugerido = paisSugerido(datos.destino, paisDe(conv.telefono), a.pais);
  const paisTel = paisDe(conv.telefono);
  const hayDatos = CAMPOS_COTIZAR.some((c) => datos[c.id]);
  const confianza = a.confianza != null ? `${Math.round(Number(a.confianza) * 100)} %` : null;
  const intencion = intencionDe(a);
  // Proveedor o transportista: no se cotiza (la ficha muestra el transportista del catálogo).
  if (esProveedor(conv.tipo_contacto)) return null;
  return (
    <>
      {/* Revisión bandeja: clasificar solo en la fila de la lista; aquí, si parece cliente, cómo unirlo. */}
      {!conv.tipo_contacto && a.tipo_sugerido === 'cliente' && (
        <p className="wa-ayuda">Parece un cliente{confianza ? ` (seguridad ${confianza})` : ''}: únalo al cliente del catálogo aquí abajo.</p>
      )}
      {(hayDatos || ['cotizar', 'pedido'].includes(intencion ?? '')) && (
        <div className="wa-caja">
          <h3>Datos para cotizar (extraídos)</h3>
          <dl className="wa-datos-cotizar">
            {CAMPOS_COTIZAR.map((c) => (
              <div key={c.id}><dt>{c.nombre}</dt><dd className={datos[c.id] ? undefined : 'falta'}>{datos[c.id] || 'Falta'}{datos[c.id] && <span className="wa-origen cliente">Cliente</span>}</dd></div>
            ))}
            {!conv.cliente_id && (prospecto?.pais || sugerido) && (
              <div><dt>País del prospecto</dt><dd>{prospecto?.pais || sugerido!.pais}<span className={`wa-origen ${prospecto?.pais ? 'guardado' : 'sugerido'}`}>{prospecto?.pais ? 'Guardado' : 'Sugerido'}</span></dd></div>
            )}
          </dl>
          {!conv.cliente_id && !prospecto?.pais && sugerido && (
            <p className="wa-ayuda wa-derecha">{sugerido.por === 'analisis' ? 'Leído por el análisis (texto y número)' : sugerido.por === 'destino'
              ? `Por el destino que dijo${paisTel && paisTel !== sugerido.pais ? `, aunque el número es de ${paisTel}` : ''}`
              : 'Por el código del número (no dijo destino)'}</p>
          )}
          <p className="wa-ayuda">«Cliente» = lo escribió el contacto (leído por la IA). Pida lo que falta antes de cotizar.</p>
          {!conv.cliente_id && prospecto?.id && (
            <p className="wa-ok">✓ Prospecto guardado: {prospecto.empresa ?? 'sin nombre'}{prospecto.pais ? ` · ${prospecto.pais}` : ''}. Ya puede cotizar.</p>
          )}
          <FormularioAccion key={`cotizar-${prospecto?.id ?? 'sin'}-${conv.cliente_id ?? ''}`} accion={cotizarDesdeWhatsapp} boton="Cotizar con estos datos" claseBoton="boton secundario" clase="wa-form-cotizar"
            confirmar={conv.cliente_id ? undefined : 'Se creará el cliente con los datos del prospecto (o se usará el que ya tiene ese NIT) y se abrirá la cotización llenada con lo que dijo en el chat. ¿Continuar?'}>
            <input type="hidden" name="conversacion" value={conv.id} />
          </FormularioAccion>
        </div>
      )}
    </>
  );
}

/** «¿Algo está mal? Corregir» del análisis: vive en la banda única del chat (revisión v2). */
function CorregirAnalisis({ a }: { a: Analisis }) {
  const intencion = intencionDe(a);
  return (
    <details className="wa-corregir">
      <summary title="¿Algo está mal? Corregir el análisis">✎ Corregir</summary>
      <FormularioAccion accion={corregirAnalisis} boton="Guardar corrección">
        <input type="hidden" name="analisis" value={a.id} />
        <label>Qué quiere
          <select name="intencion" defaultValue={intencion ?? ''}>
            {INTENCIONES.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </label>
        <label>Prioridad
          <select name="prioridad" defaultValue={prioridadDe(a) ?? 'normal'}>
            {PRIORIDADES.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </label>
        <label>Tipo de contacto
          <select name="tipo" defaultValue={a.tipo_sugerido ?? ''}>
            <option value="">—</option>
            {TIPOS_CONTACTO.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </label>
        <label>Nota (opcional)<input name="nota" maxLength={300} /></label>
        <p className="wa-ayuda">Si el análisis la quitó de pendientes y sí requiere respuesta, vuelve a pendientes.</p>
      </FormularioAccion>
    </details>
  );
}
