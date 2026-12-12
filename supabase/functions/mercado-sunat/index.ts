// Función de Supabase «mercado-sunat» (Precios → Mercado, M1; crudos desde C0).
//
// Lee los archivos semanales de importaciones de la SUNAT (Aduanet) y guarda solo las
// subpartidas vigiladas de las aduanas elegidas (aduanas: «*» = todas, desde Compradores F1a;
// antes solo Desaguadero 262), con mercado_guardar_importaciones() y mercado_guardar_items()
// (migración 20270405000100_mercado_sunat.sql).
//
//   * Mira qué semanas están publicadas (unas 8) y lee las que aún no tienen lectura correcta,
//     de la más antigua a la más reciente, primero «ma» (declaraciones) y luego «mb» (ítems).
//   * C0: antes de leer un archivo lo guarda tal como lo publica Aduanet (ZIP de ~22 MB) en el
//     almacenamiento privado «mercado-crudo», con su tamaño y su SHA-256 en mercado_crudos
//     (migración 20270826000300_mercado_crudos.sql). Si el mismo hash ya está, no lo vuelve a subir.
//     Antes de subirlo revisa que sea el ZIP esperado (firma PK, DBF ma/mb adentro, tamaños, que no esté cortado; sin descomprimir, por el límite de CPU);
//     si no pasa, no lo sube ni lo anota. La subida nunca pisa un objeto (upsert: false; si la ruta ya
//     está ocupada, va a una carpeta con el SHA-256). Si el guardado falla, la lectura sigue igual.
//   * Cada fallo al guardar un crudo se cuenta por archivo (mercado_crudo_fallos). Tras 3 fallos
//     (ajuste «mercado_crudo_max_fallos») ese archivo ya no se reintenta solo y se avisa en el centro
//     de alarmas («Crudo de la SUNAT que no se pudo guardar»).
//   * Barrido: después de leer, guarda el crudo de toda semana visible que todavía no lo tenga,
//     aunque ya tenga lectura correcta.
//   * El ZIP se baja entero a la memoria (~22 MB) y el DBF de adentro (~300 MB) se descomprime
//     en flujo, sin juntarlo en memoria, pasando el ZIP en trozos de 4 KB (enTrozos en crudo.ts).
//   * Memoria (límite de ~256 MB): un solo ZIP a la vez; el barrido guarda a lo más un crudo por llamada
//     (cada turno de 10 minutos empieza por otro archivo, para que uno que mate la función no trabe al resto);
//     no se baja un ZIP de más de 60 MB (se anota el fallo); y después del primer ZIP no se empieza otro
//     si la memoria en uso creció más de 64 MB desde el comienzo de la llamada, si pasa de 96 MB en total
//     o si no se puede medir: ese archivo y los que faltan quedan para la siguiente llamada (salen en
//     «aplazados»), en vez de que la función muera sin anotar nada. Con ZIP de ~22 MB lo esperable es un
//     archivo por llamada; por eso el martes la tarea corre cada 2 horas (08:00 a 18:00 de La Paz) y el
//     miércoles hay dos llamadas de rezago (08:00 y 14:00), migración 20271005000100_mercado_sunat_horario.sql.
//   * pg_net corta a los 150 s: solo se empieza un archivo (lectura o barrido) si quedan 50 s para
//     terminarlo, más 10 s para cerrar; lo que falte queda para la siguiente llamada (también en «aplazados»).
//   * Los ZIP se piden sin compresión de transporte (Accept-Encoding: identity); si igual llegan comprimidos,
//     content-length no se usa para reservar el arreglo.
//   * La tarea temporal del barrido se borra cuando no quedan archivos que se puedan intentar o
//     cuando pasan 48 h desde que se creó (ajuste «mercado_crudo_barrido_hasta»).
//   * Reprocesar: cuerpo {"reprocesar": <id de mercado_crudos>} vuelve a leer un crudo guardado.
//     Solo un administrador con su sesión o la clave de servicio (no la tarea programada). No toca
//     mercado_lecturas (la lectura semanal queda como estaba); el resultado se anota en el crudo.
//
// La llama pg_cron (martes cada 2 horas de 08:00 a 18:00 de La Paz y miércoles 08:00 y 14:00, tareas
// mercado-sunat y mercado-sunat-rezago; llamadas sin nada pendiente solo abren la página de Aduanet) con la
// cabecera x-clave-tarea,
// o un administrador con su sesión, o la clave de servicio (prueba desde el panel de Supabase).
// Salida (JSON): { ok, leidos: [{archivo, lineas, guardadas, ms}], crudos: [{archivo, bytes, nuevo}],
//                  pendientes, crudos_pendientes, aplazados: [{archivo, motivo}], errores }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { BASE_ADUANET, PAGINA_BASES, filaImportacion, filaItem, semanasPublicadas } from './lector.ts';
import {
  anotarFallo, archivosDe, borrarTareaBarrido, BUCKET_CRUDO, faltaMigracion, FUENTE_SUNAT, intentable, juntarCuerpo, largoAnunciado, leerZip,
  MAX_FALLOS_DEFECTO, MAX_ZIP_BYTES, memoriaAlcanza, msParaBajar, pedidoReprocesar, pendientesCrudo, quedaTiempo, rutaCrudo,
  rutaSiFalta, sha256Hex, turnoBarrido, validarZip, yaExiste, type Archivo, type Fallos, type Quien,
} from './crudo.ts';

const UA = { 'User-Agent': 'Mozilla/5.0 (compatible; reynales-mercado/1.0)' };
const LOTE = 300;

// deno-lint-ignore no-explicit-any
type Cliente = any;
type Guardado = { id: number; archivo: string; sha256: string };
type EstadoBarrido = { max_fallos?: number; hasta?: string | null; fallos?: Fallos };

Deno.serve(async (req) => {
  const t0 = Date.now();
  const memoriaAlEmpezar = memoriaUsada();
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  const quien = await autorizado(req, supabase, url, clave);
  if (!quien) return json({ ok: false, error: 'No autorizado.' }, 401);
  const cuerpo = await req.json().catch(() => ({})) as Record<string, unknown>;

  const { data: par, error: ePar } = await supabase.rpc('mercado_parametros');
  if (ePar) return json({ ok: false, error: `No se pudieron leer los parámetros: ${ePar.message}` }, 500);
  const subpartidas = new Set<string>(par.subpartidas);
  const aduanas = new Set<string>(par.aduanas);
  const leidos = new Set<string>(par.leidos);

  if (cuerpo.reprocesar !== undefined) {
    const p = pedidoReprocesar(quien, cuerpo.reprocesar);
    if ('error' in p) return json({ ok: false, error: p.error }, p.estado);
    return await reprocesar(supabase, p.id, subpartidas, aduanas);
  }

  // Crudos ya guardados y fallos por archivo. La función se publica antes que la migración de C0:
  // si la tabla todavía no existe, se sigue leyendo como antes, sin guardar crudos.
  const errores: { archivo: string; error: string }[] = [];
  const { data: gData, error: eGuardados } = await supabase.from('mercado_crudos').select('id, archivo, sha256').eq('fuente', FUENTE_SUNAT);
  const { data: bData, error: eBarrido } = eGuardados ? { data: null, error: null } : await supabase.rpc('mercado_crudo_barrido_estado');
  const eCrudos = eGuardados ?? eBarrido;
  if (eCrudos && !faltaMigracion(eCrudos)) errores.push({ archivo: '(crudos)', error: `No se pueden guardar los crudos: ${eCrudos.message}` });
  const guardados: Guardado[] | null = eCrudos ? null : (gData ?? []) as Guardado[];
  const barrido = (bData ?? {}) as EstadoBarrido;
  const maxFallos = Number.isFinite(Number(barrido.max_fallos)) ? Number(barrido.max_fallos) : MAX_FALLOS_DEFECTO;
  const fallos: Fallos = { ...(barrido.fallos ?? {}) };
  const cerrarBarridoSiVencio = async () => {
    if (guardados && borrarTareaBarrido({ pendientes: null, hasta: barrido.hasta, ahora: new Date() })) {
      await supabase.rpc('mercado_crudo_terminar_barrido');
    }
  };

  let html: string;
  try {
    const r = await fetch(PAGINA_BASES, { headers: UA, signal: AbortSignal.timeout(30000) });
    if (!r.ok) throw new Error(`Aduanet respondió ${r.status}.`);
    html = new TextDecoder('latin1').decode(new Uint8Array(await r.arrayBuffer()));
  } catch (e) {
    await anotar(supabase, null, null, null, false, 0, 0, null, `No se pudo abrir la página de bases de Aduanet: ${mensaje(e)}`);
    await cerrarBarridoSiVencio();
    return json({ ok: false, error: mensaje(e) }, 502);
  }
  const semanas = semanasPublicadas(html);
  if (!semanas.length) {
    await anotar(supabase, null, null, null, false, 0, 0, null, 'La página de bases de Aduanet no muestra archivos semanales.');
    await cerrarBarridoSiVencio();
    return json({ ok: false, error: 'Sin archivos publicados.' }, 502);
  }

  const visibles = archivosDe(semanas);
  const pendientes = visibles.filter((a) => !leidos.has(a.archivo));

  const hechos = [];
  const crudos: { archivo: string; bytes: number; nuevo: boolean }[] = [];

  // Antes de empezar un archivo: ¿queda tiempo y memoria? Si no, se para, y ese archivo y los que faltan quedan
  // para la siguiente llamada (todos salen en «aplazados», cada uno una vez, con el motivo).
  const aplazados: { archivo: string; motivo: string }[] = [];
  let zipsEnLaLlamada = 0;
  const motivoParar = (): string | null => {
    if (!quedaTiempo(Date.now() - t0)) return 'tiempo: queda para la siguiente llamada';
    if (!memoriaAlcanza({ usado: memoriaUsada(), alEmpezar: memoriaAlEmpezar, zipsEnLaLlamada })) return 'memoria: queda para la siguiente llamada';
    return null;
  };
  const aplazar = (resto: Archivo[], motivo: string) => {
    for (const a of resto) {
      if (!aplazados.some((x) => x.archivo === a.archivo)) aplazados.push({ archivo: a.archivo, motivo });
    }
  };

  const intentados = new Set<string>();
  for (const [i, a] of pendientes.entries()) {
    const motivo = motivoParar();
    if (motivo) { aplazar(pendientes.slice(i), motivo); break; }
    intentados.add(a.archivo);
    const t1 = Date.now();
    let crudoId: number | null = null;
    // Un solo ZIP a la vez: se suelta al terminar el archivo, antes de bajar el siguiente.
    let zip: Uint8Array | null = null;
    try {
      zipsEnLaLlamada++;
      zip = await bajar(BASE_ADUANET + a.archivo, msParaBajar(Date.now() - t0));
      if (guardados && intentable(a.archivo, fallos, maxFallos)) {
        try {
          const g = await guardarCrudo(supabase, a, zip, guardados);
          crudoId = g.id;
          crudos.push({ archivo: a.archivo, bytes: zip.length, nuevo: g.nuevo });
        } catch (e) {
          errores.push({ archivo: a.archivo, error: `No se guardó el crudo: ${mensaje(e)}` });
          await falloCrudo(supabase, a, e, fallos);
        }
      }
      const r = await procesar(supabase, a.archivo, a.tipo, zip, subpartidas, aduanas);
      await anotar(supabase, a.semana, a.archivo, a.tipo, true, r.lineas, r.guardadas, Date.now() - t1, null);
      if (crudoId) await supabase.rpc('mercado_crudo_procesado', { p_id: crudoId, p_ok: true, p_mensaje: null });
      hechos.push({ archivo: a.archivo, lineas: r.lineas, guardadas: r.guardadas, ms: Date.now() - t1 });
    } catch (e) {
      await anotar(supabase, a.semana, a.archivo, a.tipo, false, 0, 0, Date.now() - t1, mensaje(e));
      if (crudoId) await supabase.rpc('mercado_crudo_procesado', { p_id: crudoId, p_ok: false, p_mensaje: mensaje(e) });
      errores.push({ archivo: a.archivo, error: mensaje(e) });
    } finally {
      zip = null;
    }
  }

  // Barrido: semanas visibles sin crudo guardado (aunque ya estén leídas), salvo los archivos que ya
  // fallaron demasiadas veces y los que la lectura de arriba ya intentó. A lo más uno por llamada, cada
  // turno de 10 minutos otro (turnoBarrido), y solo si queda tiempo y memoria para terminarlo.
  let crudosPendientes: number | null = null;
  if (guardados) {
    const turno = turnoBarrido(visibles, guardados, fallos, maxFallos, intentados);
    for (const [i, a] of turno.entries()) {
      const motivo = motivoParar();
      if (motivo) { aplazar(turno.slice(i), motivo); break; }
      let zip: Uint8Array | null = null;
      try {
        zipsEnLaLlamada++;
        zip = await bajar(BASE_ADUANET + a.archivo, msParaBajar(Date.now() - t0));
        const g = await guardarCrudo(supabase, a, zip, guardados);
        crudos.push({ archivo: a.archivo, bytes: zip.length, nuevo: g.nuevo });
      } catch (e) {
        errores.push({ archivo: a.archivo, error: `No se guardó el crudo: ${mensaje(e)}` });
        await falloCrudo(supabase, a, e, fallos);
      } finally {
        zip = null;
      }
    }
    crudosPendientes = pendientesCrudo(visibles, guardados, fallos, maxFallos).length;
  }

  const quedan = pendientes.length - hechos.length;
  if (quedan === 0 || await demasiadosFallos(supabase)) await supabase.rpc('mercado_terminar_carga_inicial');
  if (guardados && borrarTareaBarrido({ pendientes: crudosPendientes, hasta: barrido.hasta, ahora: new Date() })) {
    await supabase.rpc('mercado_crudo_terminar_barrido');
  }
  return json({ ok: errores.length === 0, semanas: semanas.length, leidos: hechos, crudos, pendientes: quedan,
    crudos_pendientes: crudosPendientes, aplazados, errores, ms: Date.now() - t0 });
});

/**
 * Baja el ZIP entero (~22 MB) de Aduanet a la memoria, sin pasar el tiempo que queda.
 * Con content-length lo junta en un solo arreglo reservado de una vez; si pasa MAX_ZIP_BYTES no lo baja.
 * Pide el archivo sin compresión de transporte (Accept-Encoding: identity).
 */
async function bajar(url: string, plazoMs: number): Promise<Uint8Array> {
  // Sin compresión de transporte: el ZIP ya viene comprimido y así content-length es el tamaño que llega.
  const r = await fetch(url, { headers: { ...UA, 'Accept-Encoding': 'identity' }, signal: AbortSignal.timeout(plazoMs) });
  if (!r.ok) {
    await r.body?.cancel().catch(() => {});
    throw new Error(`El archivo no está disponible (${r.status}).`);
  }
  // Si igual vino comprimido (content-encoding), content-length no es el tamaño del cuerpo: se toma como desconocido.
  const codificacion = r.headers.get('content-encoding');
  const largo = largoAnunciado(r.headers.get('content-length'), codificacion);
  if (!r.body) throw new Error('Aduanet entregó un archivo vacío.');
  const bytes = await juntarCuerpo(r.body, largo, MAX_ZIP_BYTES, codificacion);
  if (!bytes.length) throw new Error('Aduanet entregó un archivo vacío.');
  if (largo && bytes.length !== largo) throw new Error(`Descarga incompleta: ${bytes.length} de ${largo} bytes.`);
  return bytes;
}

/**
 * Valida, sube (si ese contenido no estaba) y anota el crudo. Devuelve el id de mercado_crudos.
 * Nunca pisa un objeto: si la ruta normal ya está ocupada (por ejemplo, una subida anterior que no
 * se llegó a anotar), sube a SUNAT_PE/<año>/<semana>/<sha256>/<archivo>; si esa también existe,
 * es el mismo contenido (la ruta lleva el hash) y solo se anota.
 */
async function guardarCrudo(supabase: Cliente, a: Archivo, zip: Uint8Array, guardados: Guardado[]) {
  const sha = await sha256Hex(zip);
  let ruta = rutaSiFalta(a, sha, guardados);
  if (!ruta) return { id: guardados.find((g) => g.sha256 === sha)!.id, nuevo: false };
  // Solo la estructura del ZIP (sin descomprimir): el CRC-32 del DBF entero en JavaScript pasa el límite de
  // 2 s de CPU de la función con los archivos grandes (visto en producción el 12-dic, v19). La lectura
  // semanal igual descomprime el archivo entero al procesarlo, y un ZIP dañado falla ahí.
  await validarZip(zip, a, false);
  const subir = (r: string) => supabase.storage.from(BUCKET_CRUDO).upload(r, zip, { contentType: 'application/zip', upsert: false });
  let { error: eSubir } = await subir(ruta);
  if (eSubir && yaExiste(eSubir)) {
    const conHash = rutaCrudo(a.semana, a.archivo, sha, true);
    if (conHash !== ruta) {
      ruta = conHash;
      ({ error: eSubir } = await subir(ruta));
    }
    if (eSubir && yaExiste(eSubir)) eSubir = null; // ya está ese mismo contenido
  }
  if (eSubir) throw new Error(`El almacenamiento no aceptó el archivo: ${eSubir.message}`);
  const { data: id, error } = await supabase.rpc('mercado_crudo_registrar', {
    p_semana: a.semana, p_archivo: a.archivo, p_tipo: a.tipo, p_bytes: zip.length, p_sha256: sha, p_ruta: ruta,
  });
  if (error) throw new Error(`No se pudo anotar el crudo: ${error.message}`);
  guardados.push({ id: Number(id), archivo: a.archivo, sha256: sha });
  return { id: Number(id), nuevo: true };
}

/** Lee el DBF del ZIP y guarda las filas vigiladas. */
async function procesar(supabase: Cliente, archivo: string, tipo: 'ma' | 'mb', zip: Uint8Array, subpartidas: Set<string>, aduanas: Set<string>) {
  let guardadas = 0;
  const fn = tipo === 'ma' ? 'mercado_guardar_importaciones' : 'mercado_guardar_items';
  const r = await leerZip(zip, { subpartidas, aduanas }, async (filas) => {
    const { data, error } = await supabase.rpc(fn, { p_archivo: archivo, p_filas: filas.map((f) => (tipo === 'ma' ? filaImportacion(f) : filaItem(f))) });
    if (error) throw new Error(`No se pudo guardar: ${error.message}`);
    guardadas += Number(data) || 0;
  }, LOTE);
  return { lineas: r.lineas, guardadas };
}

/** Cuenta un fallo al guardar el crudo de un archivo (en la base y en la copia local). */
async function falloCrudo(supabase: Cliente, a: Archivo, e: unknown, fallos: Fallos) {
  const { data } = await supabase.rpc('mercado_crudo_fallo', { p_semana: a.semana, p_archivo: a.archivo, p_mensaje: mensaje(e) });
  anotarFallo(fallos, a.archivo, typeof data === 'number' ? data : null);
}

/**
 * Vuelve a leer un crudo guardado (comprueba que el contenido sea el mismo que se guardó).
 * No escribe en mercado_lecturas: la lectura semanal (estado del panel, alertas y reintentos de la
 * carga) queda como estaba. El resultado se anota solo en el crudo (procesado_ok, procesado_en, mensaje).
 */
async function reprocesar(supabase: Cliente, id: number, subpartidas: Set<string>, aduanas: Set<string>) {
  const t1 = Date.now();
  const { data: c, error } = await supabase.from('mercado_crudos').select('id, semana, archivo, tipo, sha256, ruta').eq('id', id).maybeSingle();
  if (error) return json({ ok: false, error: `No se pudo buscar el crudo: ${error.message}` }, 500);
  if (!c) return json({ ok: false, error: `No existe el crudo ${id}.` }, 404);
  try {
    const zip = await abrirCrudo(supabase, c.ruta);
    if ((await sha256Hex(zip)) !== c.sha256) throw new Error('El crudo guardado no coincide con su SHA-256: no se reprocesa.');
    const r = await procesar(supabase, c.archivo, c.tipo, zip, subpartidas, aduanas);
    await supabase.rpc('mercado_crudo_procesado', { p_id: id, p_ok: true, p_mensaje: `Reprocesado: ${r.lineas} líneas, ${r.guardadas} guardadas.` });
    return json({ ok: true, reprocesado: { id, archivo: c.archivo, lineas: r.lineas, guardadas: r.guardadas, ms: Date.now() - t1 } });
  } catch (e) {
    await supabase.rpc('mercado_crudo_procesado', { p_id: id, p_ok: false, p_mensaje: `Reproceso: ${mensaje(e)}` });
    return json({ ok: false, error: mensaje(e) }, 500);
  }
}

/** Baja un crudo guardado a la memoria (sin quedarse con el Blob de la descarga). */
async function abrirCrudo(supabase: Cliente, ruta: string): Promise<Uint8Array> {
  const { data: blob, error } = await supabase.storage.from(BUCKET_CRUDO).download(ruta);
  if (error || !blob) throw new Error(`No se pudo abrir el crudo guardado: ${error?.message ?? 'sin datos'}`);
  return new Uint8Array(await blob.arrayBuffer());
}

/** Memoria en uso de esta función (montón de V8 + arreglos), o null si el entorno no la informa. */
function memoriaUsada(): number | null {
  try {
    const u = Deno.memoryUsage();
    return u.heapUsed + u.external;
  } catch {
    return null;
  }
}

async function anotar(supabase: Cliente, semana: string | null, archivo: string | null, tipo: string | null, ok: boolean,
  leidas: number, guardadas: number, ms: number | null, msg: string | null) {
  await supabase.rpc('mercado_registrar_lectura', {
    p_semana: semana, p_archivo: archivo, p_tipo: tipo, p_ok: ok, p_leidas: leidas, p_guardadas: guardadas, p_ms: ms, p_mensaje: msg,
  });
}

/** Si la carga inicial falla una y otra vez (6 en 2 horas), se detiene para no insistir cada 10 minutos. */
async function demasiadosFallos(supabase: Cliente) {
  const { count } = await supabase.from('mercado_lecturas').select('id', { count: 'exact', head: true })
    .eq('ok', false).gte('leido_en', new Date(Date.now() - 2 * 3600_000).toISOString());
  return (count ?? 0) >= 6;
}

// La tarea programada (clave de Vault), la clave de servicio o un administrador con sesión.
async function autorizado(req: Request, supabase: Cliente, url: string, claveServicio: string): Promise<Quien | null> {
  const claveTarea = req.headers.get('x-clave-tarea');
  if (claveTarea) {
    const { data } = await supabase.rpc('clave_tarea_valida', { p_clave: claveTarea });
    return data === true ? 'tarea' : null;
  }
  const sesion = req.headers.get('Authorization');
  if (!sesion) return null;
  if (sesion === `Bearer ${claveServicio}`) return 'servicio';
  const publica = Deno.env.get('SUPABASE_ANON_KEY');
  if (!publica) return null;
  const usuario = createClient(url, publica, { auth: { persistSession: false }, global: { headers: { Authorization: sesion } } });
  const { data } = await usuario.rpc('es_administrador');
  return data === true ? 'administrador' : null;
}

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
