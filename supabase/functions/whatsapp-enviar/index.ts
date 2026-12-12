// Función de Supabase «whatsapp-enviar» (W2c · WhatsApp comercial).
//
// Envía desde el panel por la API de 360dialog (coexistencia: lo enviado aparece también en la app
// WhatsApp Business del celular de la oficina). Acciones (POST JSON { accion, ... }):
//   «texto»        { conversacion, texto }                       respuesta libre (ventana de 24 h abierta)
//   «plantilla»    { conversacion, nombre, idioma, parametros[] } plantilla aprobada por Meta (siempre se puede)
//   «plantillas»   { todas? }                                    plantillas aprobadas (o todas, con su estado)
//   «fuera_horario» {}                                           mensaje automático (pg_cron, cabecera x-clave-tarea)
//   «proforma»     { cotizacion, contacto }                      W4b: PDF de la proforma con botones «Acepto» / «Consulta»
//   «proforma_respuestas» {}                                     W4b: respuestas automáticas a los botones (pg_cron)
//   «contrato»     { contrato, contacto }                        W5b: enlace de firma de un solo uso (con el PDF del contrato)
//   «contrato_copias» {}                                         W5b: copia final firmada al cliente (pg_cron)
//   «contrato_codigo» { token }                                  E3: código de 6 dígitos para firmar (página pública /f/, sin sesión)
//
// Las tres primeras exigen la sesión del panel (cabecera Authorization): la función revisa que la
// persona pueda ver la conversación (wa_exigir) y enviar (wa_puede_enviar: modo prueba = solo
// administración). Necesita el secreto D360_API_KEY.
// Lo enviado se guarda con wa_registrar_envio; el estado (entregado, leído, fallido) llega después
// por el webhook. 360dialog bloquea 30 minutos con 20 errores en una hora: el cron se detiene al 3.er error.
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { avisoPlantilla, botonesConPayload, revisarPlantillaProforma } from './plantillaProforma.ts';

const BASE = 'https://waba-v2.360dialog.io';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const VENTANA_MS = 24 * 3600 * 1000;

type Plantilla = { name: string; language: string; status: string; category: string; components?: { type: string; text?: string; format?: string; buttons?: { type?: string; text?: string }[] }[] };

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
const fallo = (mensaje: string, estado = 400) => json({ error: mensaje }, estado);

function clavePublica(): string {
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  if (anon) return anon;
  try {
    const claves = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') ?? '{}') as Record<string, string>;
    return claves.default ?? Object.values(claves)[0] ?? '';
  } catch {
    return '';
  }
}

/** Envía a 360dialog. Devuelve el wamid o el error legible. */
async function enviar(apiKey: string, cuerpo: Record<string, unknown>): Promise<{ id?: string; error?: string; estado: number }> {
  try {
    const r = await fetch(`${BASE}/messages`, {
      method: 'POST',
      headers: { 'D360-API-KEY': apiKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ messaging_product: 'whatsapp', recipient_type: 'individual', ...cuerpo }),
    });
    const datos = await r.json().catch(() => ({})) as { messages?: { id?: string }[]; error?: unknown; code?: string };
    const id = datos.messages?.[0]?.id;
    if (r.ok && id) return { id, estado: r.status };
    const detalle = typeof datos.error === 'string' ? datos.error
      : (datos.error as { message?: string; error_data?: { details?: string } } | undefined)?.error_data?.details
        ?? (datos.error as { message?: string } | undefined)?.message ?? `HTTP ${r.status}`;
    if (r.status === 403 || datos.code === 'insufficient_balance') return { error: `360dialog no permite enviar (saldo o bloqueo): ${detalle}`, estado: 502 };
    if (r.status === 429) return { error: 'Demasiados envíos seguidos: espere un minuto e intente de nuevo.', estado: 429 };
    return { error: `WhatsApp rechazó el mensaje: ${detalle}`, estado: 502 };
  } catch (e) {
    return { error: `No se pudo conectar con 360dialog: ${(e as Error).message}`, estado: 502 };
  }
}

async function listarPlantillas(apiKey: string, todas = false): Promise<{ plantillas?: Plantilla[]; error?: string }> {
  try {
    const r = await fetch(`${BASE}/message_templates?limit=200&fields=name,language,status,category,components`, {
      headers: { 'D360-API-KEY': apiKey },
    });
    if (!r.ok) return { error: `360dialog respondió ${r.status} al leer las plantillas.` };
    const datos = await r.json() as { data?: Plantilla[]; waba_templates?: Plantilla[] };
    const lista = (datos.data ?? datos.waba_templates ?? []).filter((p) => todas || String(p.status).toUpperCase() === 'APPROVED');
    return { plantillas: lista.map((p) => ({ name: p.name, language: p.language, status: p.status, category: p.category, components: p.components })) };
  } catch (e) {
    return { error: `No se pudo leer las plantillas: ${(e as Error).message}` };
  }
}

/** Texto de la plantilla con los parámetros puestos (para guardarlo en la conversación). */
function textoPlantilla(p: Plantilla | undefined, parametros: string[]): string {
  const cuerpo = p?.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
  return cuerpo.replace(/\{\{(\d+)\}\}/g, (_, n) => parametros[Number(n) - 1] ?? `{{${n}}}`) || `Plantilla ${p?.name ?? ''}`;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return fallo('Use POST.', 405);
  const url = Deno.env.get('SUPABASE_URL');
  const claveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return fallo('Falta la configuración del servidor.', 500);
  const servicio = createClient(url, claveServicio, { auth: { persistSession: false } });
  const apiKey = Deno.env.get('D360_API_KEY') ?? '';
  if (!apiKey) return fallo('Falta el secreto D360_API_KEY en Supabase.', 503);

  let entrada: Record<string, unknown>;
  try {
    entrada = await req.json();
  } catch {
    return fallo('La solicitud no es válida.');
  }

  // ── Mensaje automático fuera de horario (pg_cron) ────────────────────────────────────────────
  if (entrada.accion === 'fuera_horario') {
    const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
    if (valida !== true) return fallo('No autorizado.', 401);
    const { data, error } = await servicio.rpc('wa_fuera_horario_pendientes');
    if (error) return fallo(error.message, 500);
    let enviados = 0;
    let errores = 0;
    for (const p of (data ?? []) as { conversacion_id: string; telefono: string; texto: string }[]) {
      if (errores >= 3 || !p.texto) break;
      const r = await enviar(apiKey, { to: p.telefono, type: 'text', text: { body: p.texto, preview_url: false } });
      if (!r.id) { errores++; continue; }
      await servicio.rpc('wa_registrar_envio', {
        p_conversacion: p.conversacion_id, p_wa_id: r.id, p_tipo: 'text', p_texto: p.texto, p_usuario: null, p_automatico: true,
      });
      enviados++;
    }
    return json({ enviados, errores });
  }

  // ── W4b · respuestas automáticas a «Acepto la proforma» (pg_cron) ────────────────────────────
  if (entrada.accion === 'proforma_respuestas') {
    const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
    if (valida !== true) return fallo('No autorizado.', 401);
    const { data, error } = await servicio.rpc('wa_proforma_respuestas_pendientes');
    if (error) return fallo(error.message, 500);
    let enviados = 0;
    let errores = 0;
    for (const p of (data ?? []) as { envio_id: string; conversacion_id: string; telefono: string | null; texto: string }[]) {
      if (errores >= 3) break;
      const r = p.telefono ? await enviar(apiKey, { to: p.telefono, type: 'text', text: { body: p.texto, preview_url: false } })
        : { error: 'La conversación no tiene número.', estado: 400 };
      await servicio.rpc('wa_proforma_respuesta_resultado', { p_envio: p.envio_id, p_wa_id: r.id ?? null, p_error: r.error ?? null });
      if (!r.id) { errores++; continue; }
      await servicio.rpc('wa_registrar_envio', {
        p_conversacion: p.conversacion_id, p_wa_id: r.id, p_tipo: 'text', p_texto: p.texto, p_usuario: null,
        p_automatico: true, // P1: cierra la espera, pero no cuenta como respuesta del equipo
      });
      enviados++;
    }
    return json({ enviados, errores });
  }

  // ── W5b · copia final del contrato firmado (pg_cron) ─────────────────────────────────────────
  if (entrada.accion === 'contrato_copias') {
    const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
    if (valida !== true) return fallo('No autorizado.', 401);
    const { data, error } = await servicio.rpc('contrato_copias_pendientes');
    if (error) return fallo(error.message, 500);
    let enviados = 0;
    let errores = 0;
    let plantillas: Plantilla[] | null = null;
    type Copia = { enlace_id: string; conversacion_id: string; telefono: string | null; token: string; numero: string; contacto: string;
      ventana_abierta: boolean; panel: string; plantilla: string };
    for (const p of (data ?? []) as Copia[]) {
      const archivo = `Contrato-${p.numero.replace('/', '-')}-firmado.pdf`;
      const documento = { link: `${p.panel}/f/${p.token}/pdf`, filename: archivo };
      const texto = `Estimado(a) ${p.contacto}:\nLe enviamos la copia del contrato N.º ${p.numero} firmado por ambas partes, con su hoja de constancia.\n\nGracias por su confianza.`;
      let r: { id?: string; error?: string; estado: number };
      let guardado = texto;
      let plantillaUsada: string | null = null;
      if (errores >= 3 || !p.telefono) {
        r = { error: p.telefono ? 'Se detuvo el envío por errores seguidos.' : 'La conversación no tiene número.', estado: 400 };
      } else if (p.ventana_abierta) {
        r = await enviar(apiKey, { to: p.telefono, type: 'document', document: { ...documento, caption: texto } });
      } else {
        plantillas ??= (await listarPlantillas(apiKey)).plantillas ?? [];
        const opciones = plantillas.filter((x) => x.name === p.plantilla);
        const pl = opciones.find((x) => x.language.startsWith('es')) ?? opciones[0];
        if (!pl) {
          r = { error: `Pasaron más de 24 h desde el último mensaje del cliente y la plantilla «${p.plantilla}» no está aprobada por Meta.`, estado: 400 };
        } else {
          const cuerpo = pl.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
          const necesarios = new Set([...cuerpo.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1])).size;
          const valores = [p.contacto, p.numero].slice(0, necesarios);
          const componentes: Record<string, unknown>[] = [];
          if (pl.components?.some((c) => c.type?.toUpperCase() === 'HEADER' && c.format?.toUpperCase() === 'DOCUMENT')) {
            componentes.push({ type: 'header', parameters: [{ type: 'document', document: documento }] });
          }
          if (valores.length) componentes.push({ type: 'body', parameters: valores.map((t) => ({ type: 'text', text: t })) });
          r = await enviar(apiKey, { to: p.telefono, type: 'template',
            template: { name: pl.name, language: { code: pl.language }, ...(componentes.length ? { components: componentes } : {}) } });
          guardado = textoPlantilla(pl, valores);
          plantillaUsada = pl.name;
        }
      }
      await servicio.rpc('contrato_copia_resultado', { p_enlace: p.enlace_id, p_wa_id: r.id ?? null, p_error: r.error ?? null });
      if (!r.id) { errores++; continue; }
      await servicio.rpc('wa_registrar_envio', {
        p_conversacion: p.conversacion_id, p_wa_id: r.id, p_tipo: plantillaUsada ? 'template' : 'document',
        p_texto: `📄 ${archivo}\n${guardado}`, p_usuario: null, p_plantilla: plantillaUsada,
        p_automatico: true, // P1: copia automática, no es respuesta del equipo
      });
      enviados++;
    }
    return json({ enviados, errores });
  }

  // ── E3 · código para firmar el contrato (página pública del enlace, sin sesión) ──────────────
  // La base valida el enlace, limita los pedidos (1 por minuto, 5 por enlace) y guarda el código cifrado.
  // El código va solo al número del enlace y no queda escrito en la conversación del panel.
  if (entrada.accion === 'contrato_codigo') {
    const token = typeof entrada.token === 'string' ? entrada.token : '';
    if (!/^[0-9a-f]{32}$/.test(token)) return fallo('El enlace no es válido.');
    const { data, error } = await servicio.rpc('contrato_codigo_generar', { p_token: token });
    if (error) return fallo(error.message, 500);
    const g = data as { estado: string; enlace?: string; codigo?: string; telefono?: string; conversacion?: string; numero?: string;
      ventana_abierta?: boolean; plantilla?: string };
    if (g.estado !== 'ok' || !g.codigo || !g.telefono || !g.enlace) return json({ estado: g.estado });
    const texto = `Su código para firmar el contrato N.º ${g.numero} de ${await nombreEmpresa(servicio)} es ${g.codigo}. Vence en 10 minutos. No lo comparta con nadie.`;
    let r: { id?: string; error?: string; estado: number };
    let plantillaUsada: string | null = null;
    if (g.ventana_abierta) {
      r = await enviar(apiKey, { to: g.telefono, type: 'text', text: { body: texto, preview_url: false } });
    } else {
      // Fuera de las 24 h: plantilla de autenticación de Meta (cuerpo con el código y, si lo tiene, botón «Copiar código»).
      const opciones = ((await listarPlantillas(apiKey)).plantillas ?? []).filter((x) => x.name === g.plantilla);
      const pl = opciones.find((x) => x.language.startsWith('es')) ?? opciones[0];
      if (!pl) {
        r = { error: `La plantilla «${g.plantilla}» no está aprobada por Meta.`, estado: 400 };
      } else {
        const componentes: Record<string, unknown>[] = [{ type: 'body', parameters: [{ type: 'text', text: g.codigo }] }];
        if (pl.components?.some((c) => c.type?.toUpperCase() === 'BUTTONS')) {
          componentes.push({ type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: g.codigo }] });
        }
        r = await enviar(apiKey, { to: g.telefono, type: 'template', template: { name: pl.name, language: { code: pl.language }, components: componentes } });
        plantillaUsada = pl.name;
      }
    }
    await servicio.rpc('contrato_codigo_resultado', { p_enlace: g.enlace, p_wa_id: r.id ?? null, p_error: r.error ?? null });
    if (!r.id) return json({ estado: 'fallido', error: r.error }, 502);
    if (g.conversacion) {
      await servicio.rpc('wa_registrar_envio', {
        p_conversacion: g.conversacion, p_wa_id: r.id, p_tipo: plantillaUsada ? 'template' : 'text',
        p_texto: `🔒 Código para firmar el contrato N.º ${g.numero} (oculto)`, p_usuario: null, p_plantilla: plantillaUsada, p_automatico: true,
      });
    }
    return json({ estado: 'enviado' });
  }

  // ── Acciones del panel: sesión, acceso a la conversación y permiso de envío ──────────────────
  const autorizacion = req.headers.get('Authorization') ?? '';
  if (!autorizacion.startsWith('Bearer ')) return fallo('Inicie sesión en el panel.', 401);
  const usuario = createClient(url, clavePublica(), {
    global: { headers: { Authorization: autorizacion } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: sesion, error: errSesion } = await usuario.auth.getUser(autorizacion.slice(7));
  if (errSesion || !sesion.user) return fallo('No se pudo verificar su sesión. Vuelva a iniciar sesión.', 401);
  // Ver las plantillas (y su estado de aprobación) puede quien atiende, aunque el envío esté en prueba.
  if (entrada.accion === 'plantillas') {
    const { data: atiende } = await usuario.rpc('wa_puede_atender');
    if (atiende !== true) return fallo('Sin permiso.', 403);
    const r = await listarPlantillas(apiKey, entrada.todas === true);
    return r.error ? fallo(r.error, 502) : json({ plantillas: r.plantillas });
  }

  const { data: puede } = await usuario.rpc('wa_puede_enviar');
  if (puede !== true) return fallo('Enviar desde el panel todavía no está habilitado para usted (modo de prueba).', 403);

  // ── W4b · proforma por WhatsApp: PDF fijo + botones «Acepto la proforma» / «Tengo una consulta» ──
  if (entrada.accion === 'proforma') {
    const cotizacion = typeof entrada.cotizacion === 'string' && UUID.test(entrada.cotizacion) ? entrada.cotizacion : '';
    const contacto = typeof entrada.contacto === 'string' && UUID.test(entrada.contacto) ? entrada.contacto : '';
    if (!cotizacion || !contacto) return fallo('Elija el contacto.');
    const { data: prep, error: errPrep } = await usuario.rpc('wa_proforma_preparar', { p_cotizacion: cotizacion, p_contacto: contacto });
    if (errPrep) return fallo(errPrep.message, errPrep.code === '42501' ? 403 : 400);
    const d = prep as {
      conversacion: string; telefono: string; contacto: string; ventana_abierta: boolean; documento: string; ruta: string;
      codigo: string; archivo: string; cliente: string; total: string; vence: string; plantilla: string;
    };
    // Meta descarga el PDF desde este enlace firmado al momento de enviar.
    const { data: firmado, error: errFirma } = await servicio.storage.from('comercial').createSignedUrl(d.ruta, 6 * 3600);
    if (errFirma || !firmado?.signedUrl) return fallo('No se pudo leer el PDF de la proforma.', 500);
    const documento = { link: firmado.signedUrl, filename: d.archivo };
    // D3 + E9 · Detalle que arma el panel con los mismos datos que imprime la proforma: productos y toneladas,
    // Incoterm y lugar, puerto de embarque y plazo (una línea por dato; texto plano, acotado).
    const entrega = typeof entrada.entrega === 'string'
      ? entrada.entrega.split('\n')
          .map((l) => l.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim())
          .filter(Boolean).slice(0, 6).join('\n').slice(0, 700)
      : '';
    // Las variables de una plantilla no admiten saltos de línea: el detalle va en una sola línea.
    const entregaLinea = entrega.split('\n').join(' · ').slice(0, 700);
    const empresa = await nombreEmpresa(servicio);
    const texto = `Estimado(a) ${d.contacto}:\nLe enviamos la proforma N.º ${d.codigo} de ${empresa} por ${d.total}, válida hasta el ${d.vence}.\n\n`
      + (entrega ? `${entrega}\n\n` : '')
      + 'Si está de acuerdo, pulse «Acepto la proforma». Si tiene dudas, pulse «Tengo una consulta».';
    let r: { id?: string; error?: string; estado: number };
    let modo: 'interactivo' | 'plantilla';
    let guardado = texto;
    if (d.ventana_abierta) {
      modo = 'interactivo';
      r = await enviar(apiKey, {
        to: d.telefono,
        type: 'interactive',
        interactive: {
          type: 'button',
          header: { type: 'document', document: documento },
          body: { text: texto },
          footer: { text: empresa.slice(0, 60) },
          action: { buttons: [
            { type: 'reply', reply: { id: 'acepto', title: 'Acepto la proforma' } },
            { type: 'reply', reply: { id: 'consulta', title: 'Tengo una consulta' } },
          ] },
        },
      });
    } else {
      modo = 'plantilla';
      const lista = await listarPlantillas(apiKey);
      const opciones = (lista.plantillas ?? []).filter((x) => x.name === d.plantilla);
      const p = opciones.find((x) => x.language.startsWith('es')) ?? opciones[0];
      if (!p) {
        return fallo(`Pasaron más de 24 h desde el último mensaje de ${d.contacto}: hace falta la plantilla «${d.plantilla}» aprobada por Meta, y todavía no lo está.`);
      }
      // E8: antes de enviar, la plantilla debe traer el PDF como encabezado y los dos botones.
      const revision = revisarPlantillaProforma(p.components);
      if (!revision.ok) return fallo(avisoPlantilla(p.name, revision.faltas));
      const cuerpo = p.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
      const necesarios = new Set([...cuerpo.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1])).size;
      // E9: {{5}} (si la plantilla la tiene) = detalle de la proforma en una línea.
      const valores = [d.contacto, d.codigo, d.total, d.vence, entregaLinea || '—'].slice(0, necesarios);
      const componentes: Record<string, unknown>[] = [];
      componentes.push({ type: 'header', parameters: [{ type: 'document', document: documento }] });
      if (valores.length) componentes.push({ type: 'body', parameters: valores.map((t) => ({ type: 'text', text: t })) });
      componentes.push(...botonesConPayload(revision));
      r = await enviar(apiKey, {
        to: d.telefono,
        type: 'template',
        template: { name: p.name, language: { code: p.language }, ...(componentes.length ? { components: componentes } : {}) },
      });
      guardado = textoPlantilla(p, valores);
    }
    if (!r.id) return fallo(r.error ?? 'No se pudo enviar.', r.estado);
    const { error: e1 } = await servicio.rpc('wa_registrar_envio', {
      p_conversacion: d.conversacion, p_wa_id: r.id, p_tipo: modo === 'interactivo' ? 'interactive' : 'template',
      p_texto: `📄 ${d.archivo}\n${guardado}`, p_usuario: sesion.user.id, p_plantilla: modo === 'plantilla' ? d.plantilla : null,
    });
    const { error: e2 } = await servicio.rpc('wa_proforma_registrar', {
      p_cotizacion: cotizacion, p_contacto: contacto, p_conversacion: d.conversacion, p_documento: d.documento,
      p_wa_id: r.id, p_modo: modo, p_usuario: sesion.user.id,
    });
    const aviso = e1 || e2 ? `Se envió, pero no se guardó el registro: ${(e1 ?? e2)!.message}` : undefined;
    return json({ ok: true, id: r.id, modo, aviso });
  }

  // ── W5b · contrato: enlace de firma de un solo uso, con el PDF del contrato ───────────────────
  if (entrada.accion === 'contrato') {
    const contrato = typeof entrada.contrato === 'string' && UUID.test(entrada.contrato) ? entrada.contrato : '';
    const contacto = typeof entrada.contacto === 'string' && UUID.test(entrada.contacto) ? entrada.contacto : '';
    if (!contrato || !contacto) return fallo('Elija el contacto.');
    const { data: prep, error: errPrep } = await usuario.rpc('contrato_enlace_preparar', { p_contrato: contrato, p_contacto: contacto });
    if (errPrep) return fallo(errPrep.message, errPrep.code === '42501' ? 403 : 400);
    const d = prep as { enlace: string; token: string; conversacion: string; telefono: string; contacto: string; ventana_abierta: boolean;
      numero: string; cliente: string; archivo: string; vence: string; panel: string; plantilla: string };
    const enlace = `${d.panel}/f/${d.token}`;
    const documento = { link: `${enlace}/pdf`, filename: d.archivo };
    const empresa = await nombreEmpresa(servicio);
    const texto = `Estimado(a) ${d.contacto}:\nLe enviamos el contrato N.º ${d.numero} de ${empresa}, ya firmado por nuestra parte.\n\n`
      + `Para firmarlo desde su celular, pulse «Revisar y firmar» (enlace personal de un solo uso, vence el ${d.vence}).\n`
      + 'Si prefiere papel, imprímalo, fírmelo y envíenos la foto por este chat.';
    let r: { id?: string; error?: string; estado: number };
    let modo: 'interactivo' | 'plantilla';
    let guardado = `${texto}\n${enlace}`;
    if (d.ventana_abierta) {
      modo = 'interactivo';
      r = await enviar(apiKey, {
        to: d.telefono,
        type: 'interactive',
        interactive: {
          type: 'cta_url',
          header: { type: 'document', document: documento },
          body: { text: texto },
          footer: { text: empresa.slice(0, 60) },
          action: { name: 'cta_url', parameters: { display_text: 'Revisar y firmar', url: enlace } },
        },
      });
    } else {
      modo = 'plantilla';
      const lista = await listarPlantillas(apiKey);
      const opciones = (lista.plantillas ?? []).filter((x) => x.name === d.plantilla);
      const p = opciones.find((x) => x.language.startsWith('es')) ?? opciones[0];
      if (!p) {
        await servicio.rpc('contrato_enlace_descartar', { p_enlace: d.enlace });
        return fallo(`Pasaron más de 24 h desde el último mensaje de ${d.contacto}: hace falta la plantilla «${d.plantilla}» aprobada por Meta, y todavía no lo está.`);
      }
      const cuerpo = p.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
      const necesarios = new Set([...cuerpo.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1])).size;
      const valores = [d.contacto, d.numero, enlace, d.vence].slice(0, necesarios);
      const componentes: Record<string, unknown>[] = [];
      if (p.components?.some((c) => c.type?.toUpperCase() === 'HEADER' && c.format?.toUpperCase() === 'DOCUMENT')) {
        componentes.push({ type: 'header', parameters: [{ type: 'document', document: documento }] });
      }
      if (valores.length) componentes.push({ type: 'body', parameters: valores.map((t) => ({ type: 'text', text: t })) });
      r = await enviar(apiKey, { to: d.telefono, type: 'template',
        template: { name: p.name, language: { code: p.language }, ...(componentes.length ? { components: componentes } : {}) } });
      guardado = textoPlantilla(p, valores);
    }
    if (!r.id) {
      await servicio.rpc('contrato_enlace_descartar', { p_enlace: d.enlace });
      return fallo(r.error ?? 'No se pudo enviar.', r.estado);
    }
    const { error: e1 } = await servicio.rpc('wa_registrar_envio', {
      p_conversacion: d.conversacion, p_wa_id: r.id, p_tipo: modo === 'interactivo' ? 'interactive' : 'template',
      p_texto: `📄 ${d.archivo}\n${guardado}`, p_usuario: sesion.user.id, p_plantilla: modo === 'plantilla' ? d.plantilla : null,
    });
    const { error: e2 } = await servicio.rpc('contrato_enlace_registrar', { p_enlace: d.enlace, p_wa_id: r.id, p_modo: modo, p_usuario: sesion.user.id });
    const aviso = e1 || e2 ? `Se envió, pero no se guardó el registro: ${(e1 ?? e2)!.message}` : undefined;
    return json({ ok: true, id: r.id, modo, aviso });
  }

  const conversacion = typeof entrada.conversacion === 'string' && UUID.test(entrada.conversacion) ? entrada.conversacion : '';
  if (!conversacion) return fallo('Falta la conversación.');
  const { error: errAcceso } = await usuario.rpc('wa_exigir', { p_conversacion: conversacion });
  if (errAcceso) return fallo('No tiene acceso a esta conversación.', 403);
  const { data: conv } = await servicio.from('wa_conversaciones')
    .select('telefono, ultimo_entrante_en').eq('id', conversacion).maybeSingle();
  if (!conv?.telefono) return fallo('Esta conversación no tiene número de teléfono (solo identificador de usuario): responda desde el celular.');

  if (entrada.accion === 'texto') {
    const texto = typeof entrada.texto === 'string' ? entrada.texto.trim() : '';
    if (!texto) return fallo('Escriba la respuesta.');
    if (texto.length > 4096) return fallo('WhatsApp admite hasta 4.096 caracteres por mensaje.');
    const abierta = conv.ultimo_entrante_en && Date.now() - Date.parse(conv.ultimo_entrante_en) < VENTANA_MS;
    if (!abierta) return fallo('Pasaron más de 24 h desde el último mensaje del cliente: WhatsApp solo permite una plantilla aprobada.');
    const r = await enviar(apiKey, { to: conv.telefono, type: 'text', text: { body: texto, preview_url: false } });
    if (!r.id) return fallo(r.error ?? 'No se pudo enviar.', r.estado);
    const { error } = await servicio.rpc('wa_registrar_envio', {
      p_conversacion: conversacion, p_wa_id: r.id, p_tipo: 'text', p_texto: texto, p_usuario: sesion.user.id,
    });
    return json({ ok: true, id: r.id, aviso: error ? `Se envió, pero no se guardó en la bandeja: ${error.message}` : undefined });
  }

  if (entrada.accion === 'plantilla') {
    const nombre = typeof entrada.nombre === 'string' ? entrada.nombre : '';
    const idioma = typeof entrada.idioma === 'string' ? entrada.idioma : '';
    const parametros = Array.isArray(entrada.parametros)
      ? entrada.parametros.map((p) => String(p ?? '').trim().slice(0, 1000)) : [];
    if (!nombre || !idioma) return fallo('Elija la plantilla.');
    const lista = await listarPlantillas(apiKey);
    const p = lista.plantillas?.find((x) => x.name === nombre && x.language === idioma);
    if (!p) return fallo(lista.error ?? 'La plantilla no está aprobada por Meta.');
    const cuerpo = p.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
    const necesarios = new Set([...cuerpo.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1])).size;
    if (parametros.length < necesarios || parametros.slice(0, necesarios).some((x) => !x)) return fallo('Complete todos los datos de la plantilla.');
    const r = await enviar(apiKey, {
      to: conv.telefono,
      type: 'template',
      template: {
        name: nombre,
        language: { code: idioma },
        ...(necesarios ? { components: [{ type: 'body', parameters: parametros.slice(0, necesarios).map((t) => ({ type: 'text', text: t })) }] } : {}),
      },
    });
    if (!r.id) return fallo(r.error ?? 'No se pudo enviar.', r.estado);
    const { error } = await servicio.rpc('wa_registrar_envio', {
      p_conversacion: conversacion, p_wa_id: r.id, p_tipo: 'template', p_texto: textoPlantilla(p, parametros),
      p_usuario: sesion.user.id, p_plantilla: nombre,
    });
    return json({ ok: true, id: r.id, aviso: error ? `Se envió, pero no se guardó en la bandeja: ${error.message}` : undefined });
  }

  return fallo('Acción no reconocida.');
});

/** Nombre corto de la empresa (tabla empresa, Fase 0 B). Si no se puede leer: «nuestra empresa». */
// deno-lint-ignore no-explicit-any
async function nombreEmpresa(servicio: any): Promise<string> {
  const { data } = await servicio.from('empresa').select('nombre_corto').maybeSingle();
  const nombre = typeof data?.nombre_corto === 'string' ? data.nombre_corto.trim() : '';
  return nombre || 'nuestra empresa';
}
