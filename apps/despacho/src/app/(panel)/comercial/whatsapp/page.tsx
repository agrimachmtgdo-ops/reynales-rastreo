import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import RefrescoPeriodico from '@/componentes/RefrescoPeriodico';
import {
  CAMPOS_COTIZAR, COLUMNAS_ANALISIS, ETIQUETA_ADJUNTO, FILTROS, INTENCIONES, PRIORIDADES, TIPOS_CONTACTO, cuentaMeta, diaLegible, dolares,
  fechaLaPaz, horaLaPaz, horarioTexto, iniciales, intencionDe, minutosLegibles, momentoCorto, nombreIntencion, nombrePrioridad, nombreTipo,
  paisDe, prioridadDe, resumenMensaje, tamanoLegible, telefonoLegible,
  type Analisis, type EstadoAnalisis, type Filtro, type ResumenCerrado,
} from '@/lib/whatsapp';
import { paisSugerido } from '@/lib/lugarPedido';
import { agregarNota, cambiarAusente, configurarEnvio, corregirAnalisis, cotizarDesdeWhatsapp, guardarProspecto, leerPlantillas, noEsUrgente, noRequiereRespuesta, pasar, posponerUrgente, ponerTipo, reintentar, tomar, nombrarContacto, unirCliente, type Plantilla } from './acciones';
import Redactor, { type PrecioLista, type RespuestaRapida } from './Redactor';
import SelectorPlantilla from './Plantillas';
import { AlFinal, MarcarLeida } from './Cliente';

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
const NOMBRE_FILTRO: Record<Filtro, string> = { sin: 'Sin responder', mias: 'Mías', sinasignar: 'Sin asignar', todas: 'Todas', archivo: 'Archivo (historial)' };
const MOTIVO: Record<string, string> = { automatica: 'por turno', cliente: 'por ser su cliente', tomar: 'la tomó', pasar: 'se la pasaron' };

const primerNombre = (n: string | undefined) => (n ?? '').split(' ')[0] || 'quien atiende';
type Espera = { conversacion_id: string; minutos: number; escalada_a?: string | null; escalada_en?: string | null };
type Grupo = 'responder' | 'pausada' | 'cerrada' | 'otra';
const TITULO_GRUPO: Record<Grupo, string> = { responder: 'Por responder', pausada: 'Pausadas', cerrada: 'Cerradas por el cliente', otra: 'Otras' };
/** «lun 8:00» en hora de La Paz. */
const aperturaLegible = (iso: string) => {
  const d = new Date(iso);
  const dia = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', weekday: 'short' }).format(d).replace('.', '');
  const hora = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', hour: 'numeric', minute: '2-digit', hour12: false }).format(d);
  return `${dia} ${hora}`;
};
const MOTIVOS_SIN_RESPUESTA = [
  { id: 'cerro', nombre: 'El cliente cerró o solo confirmó' },
  { id: 'llamada', nombre: 'Se resolvió por llamada o en persona' },
  { id: 'otro_numero', nombre: 'Se respondió desde otro número' },
  { id: 'otro', nombre: 'Otro motivo (escribir)' },
] as const;
const TIPOS_RAPIDOS = ['cliente', 'prospecto', 'proveedor', 'interno'] as const;

/** Bandeja de WhatsApp comercial (W2b): leer y organizar. Responder desde el panel llega en W2c. */
type ContactoConversacion = { telefono: string; nombre_perfil: string | null; contacto_id: string | null; contacto_nombre: string | null; puede: boolean; otros: string[] };

export default async function PaginaWhatsapp({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: claims }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getClaims()]);
  if (!permisos.vePrecios) {
    return <section className="tarjeta"><h1>WhatsApp comercial</h1><p>La bandeja de WhatsApp solo la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section>;
  }
  const yo = claims?.claims.sub ?? '';
  const ver: Filtro = FILTROS.includes(sp.ver as Filtro) ? (sp.ver as Filtro) : 'sin';
  // A1: filtros del análisis («Urgentes», «Quieren cotizar»), sobre la bandeja activa.
  const ia = sp.ia === 'urgentes' || sp.ia === 'cotizar' ? sp.ia : null;
  const q = (sp.q ?? '').trim().toLowerCase();
  const hoy = fechaLaPaz(new Date().toISOString());

  const [{ data: activasData, error }, { data: estadoData, error: errEstado }, { data: equipoData }, { data: esperasData }, { data: resumenData }, { data: aperturaData }] = await Promise.all([
    supabase.from('wa_conversaciones').select(COLUMNAS).eq('archivada', false).limit(1000),
    supabase.rpc('wa_estado_bandeja'),
    supabase.rpc('wa_equipo'),
    supabase.rpc('wa_esperas'),
    supabase.rpc('wa_resumen_tiempos', { p_desde: hoy, p_hasta: hoy }),
    // P1: próxima apertura (sin la migración falla y no se muestra).
    supabase.rpc('wa_proxima_apertura'),
  ]);
  // A1: análisis 24/7 (sin la migración fallan y no se muestran).
  const [{ data: analisisEstadoData }, { data: cerradoData }, { data: analisisData }, { data: horarioData }] = await Promise.all([
    supabase.rpc('wa_analisis_estado'),
    supabase.rpc('wa_resumen_cerrado'),
    supabase.from('wa_analisis').select(COLUMNAS_ANALISIS).eq('estado', 'hecho')
      .gte('hasta_momento', new Date(Date.now() - 14 * 86400_000).toISOString()).order('hasta_momento', { ascending: false }).limit(3000),
    supabase.from('configuracion').select('valor').eq('clave', 'whatsapp_horario').maybeSingle(),
  ]);
  const analisisEstado = (analisisEstadoData ?? null) as EstadoAnalisis | null;
  const cerrado = (cerradoData ?? null) as ResumenCerrado | null;
  const analisisDe = new Map<string, Analisis>();
  for (const a of (analisisData ?? []) as Analisis[]) if (!analisisDe.has(a.conversacion_id)) analisisDe.set(a.conversacion_id, a);
  const horarioLinea = horarioTexto((horarioData as { valor?: Record<string, unknown> } | null)?.valor ?? null);
  if (error) {
    return <section className="tarjeta"><h1>WhatsApp comercial</h1><div className="mensaje-error">No se pudo leer la bandeja: {error.message}</div></section>;
  }
  if (errEstado) {
    return <section className="tarjeta"><h1>WhatsApp comercial</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de la bandeja (W2b: 20270424000100_whatsapp_w2b).</div></section>;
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
  const escalar = Number(estado?.escalar_min ?? 45);
  const escalaA = nombre(estado?.escalar_a ?? null);
  const escalaRespaldo = nombre(estado?.escalar_respaldo ?? null);
  const activas = (activasData ?? []) as unknown as Conversacion[];

  // P1: solo lo que de verdad espera respuesta. Fuera de horario, lo que llegó sin minutos laborales queda en pausa;
  // un cierre del cliente (o «No requiere respuesta») ya no espera.
  const minDe = (c: Conversacion) => esperas.get(c.id) ?? 0;
  const sinClasificar = (c: Conversacion) => !c.tipo_contacto;
  const pausada = (c: Conversacion) => !!c.pendiente_desde && !abierto && minDe(c) === 0;
  const esperaReal = (c: Conversacion) => !!c.pendiente_desde && cuentaMeta(c.tipo_contacto);
  const cerradaCliente = (c: Conversacion) => !c.pendiente_desde && cuentaMeta(c.tipo_contacto) && !!c.ultimo_entrante_en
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
  const grupo = (c: Conversacion): Grupo => (esperaReal(c) ? (pausada(c) ? 'pausada' : 'responder') : cerradaCliente(c) ? 'cerrada' : 'otra');
  const pasaron = pendientes.filter((c) => escaladas.has(c.id)).length;
  const mas15 = pendientes.filter((c) => minDe(c) >= aviso && minDe(c) < escalar).length;
  const deHoy = activas.filter((c) => c.ultimo_entrante_en && fechaLaPaz(c.ultimo_entrante_en) === hoy);
  const nuevasHoy = deHoy.filter((c) => fechaLaPaz(c.creado_en) === hoy).length;
  const noCuentanHoy = deHoy.filter((c) => !cuentaMeta(c.tipo_contacto)).length;
  const resumen = ((resumenData ?? []) as { respuestas: number; dentro_meta_pct: number | null; mediana_util_laboral_min: number | null; util_pct: number | null }[])[0];

  // Lista según el filtro.
  let lista: Conversacion[];
  if (ver === 'archivo') {
    const { data } = await supabase.from('wa_conversaciones').select(COLUMNAS).eq('archivada', true)
      .order('ultimo_entrante_en', { ascending: false, nullsFirst: false }).limit(500);
    lista = (data ?? []) as unknown as Conversacion[];
  } else {
    lista = activas.filter((c) => (ver === 'sin' ? grupo(c) !== 'otra' : ver === 'mias' ? c.asignado_a === yo : ver === 'sinasignar' ? !c.asignado_a : true));
  }
  if (ia) lista = lista.filter((c) => (ia === 'urgentes' ? esUrgente(c) : ['cotizar', 'pedido'].includes(intencionDe(analisisVigente(c)) ?? '')));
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
  const ultimaActividad = (c: Conversacion) => Math.max(Date.parse(c.ultimo_entrante_en ?? '') || 0, Date.parse(c.ultimo_saliente_en ?? '') || 0, Date.parse(c.creado_en));
  const ORDEN_GRUPO: Record<Grupo, number> = { responder: 0, pausada: 1, cerrada: 2, otra: 3 };
  lista.sort((a, b) => {
    if (ver === 'sin' && !q && grupo(a) !== grupo(b)) return ORDEN_GRUPO[grupo(a)] - ORDEN_GRUPO[grupo(b)];
    if (esUrgente(a) !== esUrgente(b)) return esUrgente(a) ? -1 : 1;
    if (ver === 'sin' && !q && grupo(a) === 'pausada') return Date.parse(a.pendiente_desde ?? '') - Date.parse(b.pendiente_desde ?? '');
    if (!!a.pendiente_desde !== !!b.pendiente_desde) return a.pendiente_desde ? -1 : 1;
    if (a.pendiente_desde && b.pendiente_desde) {
      if (cuentaMeta(a.tipo_contacto) !== cuentaMeta(b.tipo_contacto)) return cuentaMeta(a.tipo_contacto) ? -1 : 1;
      return minDe(b) - minDe(a);
    }
    return ultimaActividad(b) - ultimaActividad(a);
  });
  const mostradas = lista.slice(0, 150);
  const { data: ultimosData } = mostradas.length
    ? await supabase.rpc('wa_ultimos_mensajes', { p_ids: mostradas.map((c) => c.id) })
    : { data: [] };
  const ultimos = new Map(((ultimosData ?? []) as Ultimo[]).map((u) => [u.conversacion_id, u]));
  const cuenta: Record<Filtro, number | null> = {
    sin: pendientes.length + enPausa.length,
    mias: activas.filter((c) => c.asignado_a === yo).length,
    sinasignar: activas.filter((c) => !c.asignado_a).length,
    todas: null,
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
      supabase.from('precios_referencia').select('id, producto_id, incoterm, lugar_id, precio_lista, vigente_desde, vigente_hasta')
        .lte('vigente_desde', hoy).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoy}`).not('precio_lista', 'is', null),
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
    // A1b: lo que el análisis leyó de fotos y PDF, y la transcripción de los audios (sin la migración, no se muestra).
    const conAdjunto = mensajes.filter((x) => x.direccion === 'entrante' && ETIQUETA_ADJUNTO[x.tipo]).map((x) => x.id);
    if (conAdjunto.length) {
      const { data: lecturas } = await supabase.from('wa_mensajes').select('id, media_lectura, transcripcion').in('id', conAdjunto);
      const porId = new Map(((lecturas ?? []) as { id: string; media_lectura: string | null; transcripcion: string | null }[]).map((x) => [x.id, x]));
      mensajes = mensajes.map((x) => ({ ...x, lectura: porId.get(x.id)?.media_lectura ?? null, transcripcion: porId.get(x.id)?.transcripcion ?? null }));
    }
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
    const base: Record<string, string | null> = { ver, ia, q: q || null, c: id, modo: null, ...cambios };
    for (const [k, v] of Object.entries(base)) if (v && !(k === 'ver' && v === 'sin')) p.set(k, v);
    const s = p.toString();
    return `/comercial/whatsapp${s ? `?${s}` : ''}`;
  };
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

  return (
    <div className={`wa-bandeja${conv ? ' con-conversacion' : ''}`}>
      <RefrescoPeriodico segundos={30} />
      <header className="wa-cabecera">
        <div>
          <h1>WhatsApp comercial</h1>
          <p className={`wa-pildora-celular${abierto ? '' : ' cerrado'}`}>{abierto ? `Abierto · turno ${primerNombre(nombre(estado?.atiende_ahora ?? estado?.responsable ?? null))}` : `Cerrado${apertura ? ` · abre ${apertura}` : ''}`}</p>
          <p className="wa-subtitulo">+591 633 65043 · {horarioLinea} (Perú: una hora menos) · Ahora: {estado?.abierto ? 'abierto' : 'cerrado'}</p>
          {analisisEstado?.activo && (
            <p className="wa-pildora-analisis" title="La IA lee y clasifica cada mensaje, de día y de noche. Nunca responde al cliente.">
              <span className="wa-aviso-punto" aria-hidden="true" /> Análisis 24/7 activo · {analisisEstado.analizados_hoy} analizado{analisisEstado.analizados_hoy === 1 ? '' : 's'} hoy · {dolares(Number(analisisEstado.gasto_mes))} este mes
            </p>
          )}
          {analisisEstado && !analisisEstado.activo && analisisEstado.apagado_motivo === 'limite' && (
            <p className="wa-pildora-analisis apagado">Análisis 24/7 apagado: llegó al límite de gasto del mes</p>
          )}
        </div>
        <div className="wa-cabecera-acciones">
          <Link href="/comercial/whatsapp/resumen" className="boton secundario wa-enlace-reglas">Resumen de la mañana</Link>
          <Link href="/comercial/whatsapp/clasificar" className="boton secundario wa-enlace-reglas">Clasificar</Link>
          <Link href="/comercial/whatsapp/reglas" className="boton secundario wa-enlace-reglas">Reglas de atención</Link>
          {estado?.es_admin && (
            <details className="wa-config">
              <summary>Configurar</summary>
              <div>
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
            </details>
          )}
          <div className="wa-turno">
            <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><circle cx="12" cy="8" r="3.5" /><path d="M5 20c.8-3.5 3.6-5.5 7-5.5s6.2 2 7 5.5" /></svg>
            <span>
              <strong>De turno: {nombre(estado?.responsable ?? null) ?? 'sin turno hoy'}</strong>
              <small>Respaldo: {nombre(estado?.respaldo ?? null) ?? '—'}{estado?.atiende_ahora && estado.atiende_ahora !== estado.responsable ? ` · Ahora recibe: ${nombre(estado.atiende_ahora)}` : ''}</small>
            </span>
          </div>
          <form action={cambiarAusente}>
            <input type="hidden" name="ausente" value={estado?.yo_ausente ? 'no' : 'si'} />
            <button className={`wa-boton-ausente${estado?.yo_ausente ? ' activo' : ''}`} title={estado?.yo_ausente ? 'Lo nuevo y los avisos vuelven a usted' : 'Lo nuevo y los avisos van a su respaldo'}>
              {estado?.yo_ausente ? 'Estoy de vuelta' : 'Ausente'}
            </button>
          </form>
        </div>
      </header>
      {!conv && masAntigua && (
        <Link href={enlace({ c: masAntigua.id })} className={`wa-alerta-celular ${escaladaTexto(masAntigua) ? 'rojo' : 'oro'}`}>
          <strong>{titulo(masAntigua)} espera hace {minutosLegibles(minDe(masAntigua))}</strong>
          <small>{escaladaTexto(masAntigua) ?? `Aviso enviado a ${primerNombre(nombre(masAntigua.asignado_a))}`} · tocar para responder</small>
        </Link>
      )}
      {!abierto && !conv && (
        <div className="wa-franja aviso wa-fuera-horario">
          <strong>Fuera de horario: no corre el tiempo.</strong> Lo que llega ahora se mide desde {apertura ? `el ${apertura}` : 'la próxima apertura'}. No se envían avisos ni escaladas.
          {analisisEstado?.activo ? ' El análisis 24/7 sigue leyendo y ordenando lo que llega.' : ''}
        </div>
      )}
      {!conv && cerrado && cerrado.conversaciones > 0 && (
        <div className="wa-mientras-cerrado" aria-label="Lo que llegó mientras estaba cerrado">
          <div>
            <strong>{cerrado.hasta ? 'Mientras estaba cerrado' : 'Desde que se cerró'} (desde {momentoCorto(cerrado.desde, hoy)}{cerrado.hasta ? ` hasta ${horaLaPaz(cerrado.hasta)}` : ''}) escribieron {cerrado.conversaciones} contacto{cerrado.conversaciones === 1 ? '' : 's'}</strong>
            <small>Ya están leídos y ordenados por el análisis. Empiece por los urgentes. <Link href="/comercial/whatsapp/resumen">Ver el orden sugerido</Link></small>
          </div>
          <div className="wa-mientras-chips">
            {cerrado.urgentes > 0 && <Link href={enlace({ ia: 'urgentes', c: null })} className="rojo">{cerrado.urgentes} urgente{cerrado.urgentes === 1 ? '' : 's'}</Link>}
            {cerrado.cotizar > 0 && <Link href={enlace({ ia: 'cotizar', c: null })} className="oro">{cerrado.cotizar} quiere{cerrado.cotizar === 1 ? '' : 'n'} cotizar</Link>}
            {cerrado.envio_pago > 0 && <span>{cerrado.envio_pago} consulta{cerrado.envio_pago === 1 ? '' : 's'} de envío o pago</span>}
            {cerrado.no_requiere > 0 && <span className="gris">{cerrado.no_requiere} no requiere{cerrado.no_requiere === 1 ? '' : 'n'} respuesta</span>}
          </div>
        </div>
      )}
      {!conv && (
        <div className="wa-resumen-p1" aria-label="Resumen">
          <span className="rojo"><strong>{pendientes.length}</strong> por responder</span>
          <span><strong>{enPausa.length}</strong> pausada{enPausa.length === 1 ? '' : 's'}</span>
          <span className="gris"><strong>{cerradas.length}</strong> cerrada{cerradas.length === 1 ? '' : 's'} por el cliente</span>
        </div>
      )}
      {estado?.yo_ausente && <div className="wa-franja aviso">Usted está ausente: lo nuevo y los avisos van a su respaldo. Pulse «Estoy de vuelta» al regresar.</div>}

      <div className="wa-indicadores">
        <div className="wa-indicador rojo">
          <span>Sin responder</span>
          <strong>{pendientes.length}</strong>
          <small>{pasaron ? `${pasaron} escalada${pasaron === 1 ? '' : 's'}` : `Ninguna escalada`}{enPausa.length ? ` · ${enPausa.length} en pausa hasta ${apertura ?? 'la apertura'}` : ''}</small>
        </div>
        <div className="wa-indicador oro">
          <span>Más de {aviso} min</span>
          <strong>{mas15}</strong>
          <small>Aviso enviado a quien la atiende</small>
        </div>
        <div className="wa-indicador">
          <span>Respuesta útil hoy (mediana)</span>
          <strong className="verde">{resumen?.mediana_util_laboral_min != null ? `${Math.round(Number(resumen.mediana_util_laboral_min))} min` : '—'}</strong>
          <small>Meta {aviso} min{resumen?.dentro_meta_pct != null ? ` · ${Math.round(Number(resumen.dentro_meta_pct))} % dentro` : ''} · solo clientes y prospectos</small>
        </div>
        <div className="wa-indicador">
          <span>Conversaciones hoy</span>
          <strong>{deHoy.length}</strong>
          <small>{nuevasHoy} nueva{nuevasHoy === 1 ? '' : 's'}{noCuentanHoy ? ` · ${noCuentanHoy} proveedores e internos (no cuentan)` : ''}</small>
        </div>
      </div>

      <div className="wa-columnas">
        {/* Lista */}
        <section className="wa-lista" aria-label="Conversaciones">
          <div className="wa-lista-arriba">
            <form className="wa-buscar" action="/comercial/whatsapp" role="search">
              {/* key: al cambiar de filtro el cuadro siempre muestra la búsqueda vigente. */}
              <input key={q} type="search" name="q" defaultValue={sp.q ?? ''} placeholder="Buscar en todos los chats: nombre, número o cliente" aria-label="Buscar en todos los chats" />
              <button type="submit" className="boton secundario">Buscar</button>
              {q && <Link href={enlace({ q: null, c: null })} className="wa-buscar-quitar" aria-label="Quitar búsqueda">×</Link>}
            </form>
            {q && (
              <p className="wa-busqueda-activa">
                {lista.length ? `${lista.length} chat${lista.length === 1 ? '' : 's'} con «${sp.q?.trim()}» (en todas las conversaciones, también el archivo)` : `Ningún chat con «${sp.q?.trim()}». Pruebe con parte del nombre o los últimos dígitos del número.`}
                <Link href={enlace({ q: null, c: null })}>Quitar búsqueda</Link>
              </p>
            )}
            {!q && <nav className="wa-filtros" aria-label="Filtros">
              {FILTROS.map((f) => (
                <Link key={f} href={enlace({ ver: f, c: null })} className={f === ver ? 'activo' : undefined} aria-current={f === ver ? 'true' : undefined}>
                  {NOMBRE_FILTRO[f]}{f === 'sin' ? ` · ${pendientes.length}${enPausa.length ? ` + ${enPausa.length} en pausa` : ''}` : cuenta[f] != null ? ` · ${cuenta[f]}` : ''}
                </Link>
              ))}
            </nav>}
            {!q && analisisDe.size > 0 && ver !== 'archivo' && (
              <nav className="wa-filtros wa-filtros-ia" aria-label="Filtros del análisis">
                <Link href={enlace({ ia: null, c: null })} className={!ia ? 'activo' : undefined}>Todo</Link>
                <Link href={enlace({ ia: 'urgentes', c: null })} className={`rojo${ia === 'urgentes' ? ' activo' : ''}`}>Urgentes · {activas.filter(esUrgente).length}</Link>
                <Link href={enlace({ ia: 'cotizar', c: null })} className={ia === 'cotizar' ? 'activo' : undefined}>
                  Quieren cotizar · {activas.filter((c) => ['cotizar', 'pedido'].includes(intencionDe(analisisVigente(c)) ?? '')).length}
                </Link>
              </nav>
            )}
          </div>
          {mostradas.length === 0 && <p className="wa-vacio">{q ? 'No hay conversaciones con esa búsqueda.' : ver === 'sin' ? 'No hay conversaciones esperando respuesta.' : 'No hay conversaciones aquí.'}</p>}
          <ul className="wa-filas">
            {mostradas.map((c, i) => {
              const u = ultimos.get(c.id);
              const g = grupo(c);
              const enPausaFila = g === 'pausada';
              const min = c.pendiente_desde && !enPausaFila ? minDe(c) : null;
              const cuentaFila = cuentaMeta(c.tipo_contacto);
              const sc = sinClasificar(c) && !!c.pendiente_desde;
              const nivel = enPausaFila ? 'pausa'
                : min != null && cuentaFila ? (min >= escalar && !sc ? 'rojo' : min >= aviso || sc ? 'oro' : 'verde') : null;
              const nuevo = !c.cliente_id && !c.tipo_contacto;
              const quien = nombre(c.asignado_a);
              const an = analisisVigente(c);
              const urgente = esUrgente(c);
              const intencion = intencionDe(an);
              const encabezado = ver === 'sin' && !q && (i === 0 || grupo(mostradas[i - 1]!) !== g);
              const totalGrupo = g === 'responder' ? pendientes.length : g === 'pausada' ? enPausa.length : g === 'cerrada' ? cerradas.length : 0;
              return (
                <li key={c.id}>
                  {encabezado && (
                    <div className={`wa-grupo ${g}`}>
                      <strong>{TITULO_GRUPO[g]}{g === 'pausada' && apertura ? ` hasta ${apertura}` : ''} · {totalGrupo}</strong>
                      {g === 'cerrada' && <small>«Ya», «Gracias», «A usted»… después de nuestra respuesta. No piden respuesta ni cuentan para la meta.</small>}
                      {g === 'pausada' && <small>Llegaron fuera de horario: se miden desde la apertura.</small>}
                    </div>
                  )}
                  <Link href={enlace({ c: c.id })} className={`wa-fila${c.id === id ? ' activa' : ''}${urgente ? ' urgente' : ''}${nivel === 'rojo' ? ' borde-rojo' : nivel === 'oro' ? ' borde-oro' : nivel === 'pausa' ? ' borde-pausa' : ''}${cuentaFila && g !== 'cerrada' ? '' : ' apagada'}`}>
                    <span className="wa-avatar">{iniciales(c.clientes?.nombre ?? c.nombre_perfil, c.telefono)}</span>
                    <span className="wa-fila-cuerpo">
                      <span className="wa-fila-linea">
                        <strong>{titulo(c)}</strong>
                        {min != null && cuentaFila ? <span className={`wa-reloj ${nivel}`} aria-label={`Espera ${minutosLegibles(min)} de horario laboral`}>{minutosLegibles(min)}</span>
                          : enPausaFila && c.pendiente_desde ? <span className="wa-hora">llegó {momentoCorto(c.pendiente_desde, hoy)}</span>
                          : u ? <span className="wa-hora">{momentoCorto(u.momento, hoy)}</span> : null}
                      </span>
                      {an?.resumen && u?.direccion !== 'saliente'
                        ? <span className={`wa-fila-texto wa-fila-resumen${c.no_leidos > 0 ? ' sin-leer' : ''}`} title={u ? resumenMensaje(u) : undefined}>{an.resumen}</span>
                        : <span className={`wa-fila-texto${c.no_leidos > 0 ? ' sin-leer' : ''}`}>{u ? resumenMensaje(u) : 'Sin mensajes'}</span>}
                      {an && u?.direccion !== 'saliente' && (
                        <span className="wa-fila-ia">
                          {urgente && <span className="wa-chip-ia urgente" title={an.motivo_prioridad ?? undefined}>Urgente</span>}
                          {intencion && intencion !== 'cierre' && <span className={`wa-chip-ia ${intencion}`}>{nombreIntencion(intencion)}</span>}
                          {prioridadDe(an) === 'no_requiere' && <span className="wa-chip-ia gris">No requiere respuesta (análisis)</span>}
                          {!c.tipo_contacto && an.tipo_sugerido && <span className="wa-chip-ia sugerido">Sugerido: {nombreTipo(an.tipo_sugerido)}</span>}
                        </span>
                      )}
                      <span className="wa-fila-pie">
                        <span className={`wa-chip-tipo ${nuevo ? 'nuevo' : c.tipo_contacto ?? ''}`}>
                          {nuevo ? `Nuevo${paisDe(c.telefono) ? ` · ${paisDe(c.telefono)}` : ''}` : `${nombreTipo(c.tipo_contacto)}${cuentaFila ? '' : ' · no cuenta'}`}
                        </span>
                        {nivel === 'rojo' ? <span className="wa-escalada">{escaladaTexto(c) ?? `Pasó ${escalar} min`}</span>
                          : sc && !enPausaFila ? <span className="wa-sin-clasificar">Sin clasificar · aviso, no escala</span>
                          : g === 'cerrada' ? <span>No requiere respuesta</span>
                          : <span>{quien ?? (c.archivada ? 'Historial' : 'Sin asignar')}</span>}
                        {c.no_leidos > 0 && <span className="wa-no-leidos" aria-label={`${c.no_leidos} sin leer`}>{c.no_leidos}</span>}
                      </span>
                    </span>
                  </Link>
                  {sc && ver === 'sin' && (
                    <div className="wa-fila-tipos" aria-label="Clasificar este contacto">
                      {TIPOS_RAPIDOS.map((t) => (
                        <form key={t} action={ponerTipo}>
                          <input type="hidden" name="conversacion" value={c.id} />
                          <input type="hidden" name="tipo" value={t} />
                          <button>{nombreTipo(t)}</button>
                        </form>
                      ))}
                    </div>
                  )}
                </li>
              );
            })}
          </ul>
          {lista.length > mostradas.length && <p className="wa-vacio">Se muestran 150 de {lista.length}. Use el buscador para encontrar las demás.</p>}
        </section>

        {/* Conversación */}
        <section className="wa-conversacion" aria-label="Conversación">
          {!conv ? (
            <div className="wa-sin-elegir">
              <p>Elija una conversación de la lista.</p>
              <p className="wa-ayuda">Por ahora se responde desde el celular de la oficina; aquí se ve todo, se toma, se pasa y se anotan notas internas.</p>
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
                    <form action={tomar}>
                      <input type="hidden" name="conversacion" value={conv.id} />
                      <button className="boton"><span className="wa-texto-largo">Tomar conversación</span><span className="wa-texto-corto">Mía</span></button>
                    </form>
                  )}
                  {conv.pendiente_desde && (
                    <details className="wa-pasar wa-sin-respuesta">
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
                  <details className="wa-pasar">
                    <summary>Pasar a</summary>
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
              </header>
              {espera != null && cuentaMeta(conv.tipo_contacto) && (
                pausada(conv) ? (
                  <div className="wa-franja aviso">Llegó fuera de horario: el tiempo empieza a contar {apertura ? `el ${apertura}` : 'en la próxima apertura'}.</div>
                ) : escaladaTexto(conv) ? (
                  <div className="wa-franja rojo">{minutosLegibles(espera)} sin respuesta (horario laboral). {escaladaTexto(conv)}.</div>
                ) : sinClasificar(conv) ? (
                  <div className={`wa-franja ${espera >= aviso ? 'rojo' : 'aviso'}`}>
                    {minutosLegibles(espera)} sin respuesta (horario laboral). Sin clasificar: a los {aviso} min avisa a {primerNombre(atiendeConv)}, pero no escala. Clasifique el contacto.
                  </div>
                ) : (
                  <div className={`wa-franja ${espera >= aviso ? 'rojo' : 'aviso'}`}>
                    {minutosLegibles(espera)} sin respuesta (horario laboral). {aviso} min: aviso a {primerNombre(atiendeConv)} · {escalar} min: se escala a {primerNombre(escalaA)} (si es suya o está de turno, a {primerNombre(escalaRespaldo)}).
                  </div>
                )
              )}
              {!conv.pendiente_desde && cuentaMeta(conv.tipo_contacto) && mensajes.at(-1)?.direccion === 'entrante' && !respondida && (
                <div className="wa-franja gris">El último mensaje del cliente no pide respuesta (cierre corto o «No requiere respuesta»).</div>
              )}
              {respondida && (
                <div className="wa-franja verde">Respondida a las {respondida.hora} ({minutosLegibles(respondida.min)}) · ya no está pendiente.</div>
              )}
              {anConv && (
                <div className={`wa-banda-analisis${prioridadDe(anConv) === 'urgente' && conv.pendiente_desde ? ' urgente' : ''}`}>
                  <strong>Análisis automático · {horaLaPaz(anConv.analizado_en ?? anConv.hasta_momento)}{anConv.fuera_horario ? ' (fuera de horario)' : ''}</strong>
                  <p>{anConv.resumen ?? 'Sin resumen.'}</p>
                  <small>
                    {[nombreIntencion(intencionDe(anConv)),
                      prioridadDe(anConv) === 'urgente' ? `Urgente: ${anConv.motivo_prioridad ?? ''}` : nombrePrioridad(prioridadDe(anConv)),
                      anConv.accion === 'cerro_espera' && !anConv.correccion ? 'Se quitó de pendientes (corrija si no es así)' : null,
                      anConv.correccion ? 'Corregido por el equipo' : null,
                      !anAlDia ? 'Llegaron mensajes nuevos: se están analizando' : null].filter(Boolean).join(' · ')}
                  </small>
                  {prioridadDe(anConv) === 'urgente' && conv.pendiente_desde && (
                    <div className="wa-urgente-acciones">
                      {puedeEnviar && ventanaMs > 0 && (
                        <Link href={`${enlace({ modo: 'responder' })}#redactar`} className="boton">Responder ahora</Link>
                      )}
                      <form action={posponerUrgente}>
                        <input type="hidden" name="conversacion" value={conv.id} />
                        <button type="submit" className="boton secundario">{!abierto && apertura ? `Lo veo ${apertura}` : 'Recordar en 1 h'}</button>
                      </form>
                      <form action={noEsUrgente}>
                        <input type="hidden" name="analisis" value={anConv.id} />
                        <button type="submit" className="boton secundario">No es urgente</button>
                      </form>
                    </div>
                  )}
                </div>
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
                      ) : it.mensaje ? <Burbuja m={it.mensaje} nombre={nombre} /> : null}
                    </div>
                  );
                })}
                {conv.ultimo_entrante_en && (
                  <div className={`wa-ventana${ventanaMs > 0 ? '' : ' cerrada'}`}>
                    <span className="wa-aviso-punto" aria-hidden="true" />
                    {ventanaMs > 0
                      ? `Ventana de 24 h abierta: quedan ${Math.floor(ventanaMs / 3600_000)} h ${Math.floor((ventanaMs % 3600_000) / 60_000)} min de texto libre. Después, solo plantilla aprobada.`
                      : 'Ventana de 24 h cerrada: para volver a escribir hará falta una plantilla aprobada por Meta.'}
                  </div>
                )}
                <AlFinal clave={`${conv.id}-${items.length}`} />
              </div>
              <div id="redactar" className={`wa-redactar ${modo}`}>
                <nav className="wa-modos" aria-label="Qué escribir">
                  {puedeEnviar ? (
                    <>
                      {ventanaMs > 0
                        ? <Link href={enlace({ modo: 'responder' })} className={`wa-modo responder${modo === 'responder' ? ' activo' : ''}`}>Responder al cliente</Link>
                        : <span className="wa-modo apagado" title="Pasaron más de 24 h: solo plantilla">Responder al cliente</span>}
                      <Link href={enlace({ modo: 'plantilla' })} className={`wa-modo plantilla${modo === 'plantilla' ? ' activo' : ''}`}>Plantilla</Link>
                    </>
                  ) : <span className="wa-modo apagado">Responder al cliente</span>}
                  <Link href={enlace({ modo: 'nota' })} className={`wa-modo nota${modo === 'nota' ? ' activo' : ''}`}>Nota interna (el cliente no la ve)</Link>
                </nav>
                {modo === 'responder' && (
                  <>
                    <p className="wa-ayuda verde">Modo respuesta: se envía por WhatsApp a {telefonoLegible(conv.telefono)} y queda también en el celular de la oficina.</p>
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
                    {!puedeEnviar && (
                      <p className="wa-ayuda">
                        {!conv.telefono ? 'Esta conversación no tiene número: responda desde el celular de la oficina.'
                          : estado?.envio_modo === 'prueba' ? 'Responder desde el panel está en prueba (solo administración). Por ahora responda desde el celular de la oficina: la respuesta aparece aquí sola.'
                          : 'Responder desde el panel está apagado: responda desde el celular de la oficina.'}
                      </p>
                    )}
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
          <aside className="wa-contacto" aria-label="Contacto">
            <h2>Contacto</h2>
            <strong>{telefonoLegible(conv.telefono)}</strong>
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

            {anConv && <PanelAnalisis a={anConv} conv={conv} prospecto={prospecto} />}

            <div className="wa-caja">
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
            </div>

            {!conv.cliente_id && (
              <div className="wa-caja oro">
                <h3>Prospecto rápido</h3>
                <p className="wa-ayuda">Lo mínimo para no perderlo. Se completa después en {prospecto?.id ? <Link href={`/comercial/prospectos/${prospecto.id}`}>su ficha de prospecto</Link> : 'Prospectos'}.</p>
                <FormularioAccion accion={guardarProspecto} boton={prospecto ? 'Guardar cambios' : 'Guardar prospecto'} clase="wa-form-prospecto">
                  <input type="hidden" name="conversacion" value={conv.id} />
                  <label>Empresa o nombre<input name="empresa" maxLength={120} defaultValue={prospecto?.empresa ?? conv.nombre_perfil ?? ''} /></label>
                  <div className="wa-dos">
                    <label>País<input name="pais" maxLength={40} defaultValue={prospecto?.pais ?? paisSugerido(anConv?.datos?.destino, paisDe(conv.telefono))?.pais ?? ''} /></label>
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
              </div>
            )}

            {precios.length > 0 && (
              <div className="wa-caja">
                <h3>Precio de lista vigente</h3>
                <ul className="wa-precios">
                  {(prospecto?.producto_id && precios.some((x) => x.producto_id === prospecto?.producto_id)
                    ? precios.filter((x) => x.producto_id === prospecto?.producto_id) : precios).slice(0, 6).map((x) => <li key={x.id}>{x.etiqueta}</li>)}
                </ul>
                <p className="wa-ayuda">Solo lectura. Para responder, use «+ Precio de lista» al escribir. El precio lo fija gerencia en Precios.</p>
              </div>
            )}

            <div className="wa-caja gris">
              <h3>Tiempos de esta conversación</h3>
              <dl className="wa-tiempos">
                {conv.pendiente_desde ? (
                  <>
                    <dt>Espera desde</dt><dd>{horaLaPaz(conv.pendiente_desde)}</dd>
                    {alertas.filter((a) => a.pendiente_desde === conv.pendiente_desde).sort((a, b) => a.nivel.localeCompare(b.nivel)).map((a) => (
                      <AlertaFila key={a.nivel} a={a} nombre={nombre} aviso={aviso} escalar={escalar} />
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

            <h3>Historial</h3>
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
          </aside>
        )}
      </div>
    </div>
  );
}

function AlertaFila({ a, nombre, aviso, escalar }: { a: Alerta; nombre: (id: string | null) => string | undefined; aviso: number; escalar: number }) {
  const esc = a.nivel === 'escalada';
  return (
    <>
      <dt className={esc ? 'rojo' : undefined}>{esc ? `Escala a ${primerNombre(nombre(a.destinatario))} (${escalar} min)` : `Aviso a ${primerNombre(nombre(a.destinatario))} (${aviso} min)`}</dt>
      <dd className={esc ? 'rojo' : undefined}>{horaLaPaz(a.creado_en)}</dd>
    </>
  );
}

function Burbuja({ m, nombre }: { m: Mensaje; nombre: (id: string | null) => string | undefined }) {
  const sale = m.direccion === 'saliente';
  const adjunto = ETIQUETA_ADJUNTO[m.tipo];
  const disponible = m.media_estado === 'descargado' && !!m.media_ruta;
  const marca = sale ? (m.estado === 'leido' ? '✓✓ leído' : m.estado === 'entregado' ? '✓✓ entregado' : m.estado === 'fallido' ? '⚠ no enviado' : '✓ enviado') : null;
  const desde = sale ? (m.origen === 'panel' ? `panel${m.enviado_por ? ` · ${nombre(m.enviado_por) ?? ''}` : ''}` : m.origen === 'historial' ? 'historial' : 'celular') : null;
  return (
    <div className={`wa-burbuja ${sale ? 'sale' : 'entra'}${m.borrado_en ? ' borrada' : ''}`}>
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
  // Corrección 3: país del prospecto (guardado, o sugerido por el destino que dijo / el código del número).
  const sugerido = paisSugerido(datos.destino, paisDe(conv.telefono));
  const paisTel = paisDe(conv.telefono);
  const hayDatos = CAMPOS_COTIZAR.some((c) => datos[c.id]);
  const confianza = a.confianza != null ? `${Math.round(Number(a.confianza) * 100)} %` : null;
  const intencion = intencionDe(a);
  return (
    <>
      {!conv.tipo_contacto && a.tipo_sugerido && (
        <div className="wa-caja oro wa-sugerido">
          <h3>Tipo de contacto sugerido</h3>
          <p><strong>{nombreTipo(a.tipo_sugerido)}</strong>{confianza ? ` · seguridad ${confianza}` : ''}</p>
          {a.tipo_sugerido === 'cliente' ? (
            <p className="wa-ayuda">Parece un cliente: únalo al cliente del catálogo aquí abajo.</p>
          ) : (
            <div className="wa-sugerido-botones">
              <form action={ponerTipo}>
                <input type="hidden" name="conversacion" value={conv.id} />
                <input type="hidden" name="tipo" value={a.tipo_sugerido} />
                <button className="boton">Confirmar {nombreTipo(a.tipo_sugerido).toLowerCase()}</button>
              </form>
              <span className="wa-ayuda">u «Otro…» con los botones de arriba</span>
            </div>
          )}
        </div>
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
            <p className="wa-ayuda wa-derecha">{sugerido.por === 'destino'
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
      <div className="wa-caja gris">
        <h3>Clasificación del análisis</h3>
        <dl className="wa-tiempos">
          <dt>Qué quiere</dt><dd>{nombreIntencion(intencion)}</dd>
          <dt>Prioridad</dt><dd className={prioridadDe(a) === 'urgente' ? 'rojo' : undefined}>{nombrePrioridad(prioridadDe(a))}</dd>
          {a.motivo_prioridad && <><dt>Por qué</dt><dd>{a.motivo_prioridad}</dd></>}
          <dt>Idioma · país</dt><dd>{[a.idioma, a.pais].filter(Boolean).join(' · ') || '—'}</dd>
          {confianza && <><dt>Seguridad</dt><dd>{confianza}</dd></>}
        </dl>
        {a.correccion ? (
          <p className="wa-ayuda">Corregido por el equipo{a.correccion.nota ? `: ${a.correccion.nota}` : '.'}</p>
        ) : (
          <details className="wa-corregir">
            <summary>¿Algo está mal? Corregir</summary>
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
        )}
      </div>
    </>
  );
}
