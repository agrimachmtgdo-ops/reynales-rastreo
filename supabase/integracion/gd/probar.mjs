/**
 * Gestión documental sobre Supabase real (Auth, PostgREST y Storage oficiales) con cuentas, archivos y datos ficticios. Entra como lo haría
 * el panel: con usuario y contraseña, por la API pública y sin privilegios. Uso, desde la raíz: `. /tmp/gd-integracion/entorno && node supabase/integracion/gd/probar.mjs`
 */
import { createClient } from '@supabase/supabase-js'; import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto'; import { execFileSync } from 'node:child_process';
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
const { GD_URL, GD_ANON, GD_SERVICIO, GD_JWT, GD_BASE } = process.env;
if (!/^http:\/\/127\.0\.0\.1:/.test(GD_URL ?? '') || !/@127\.0\.0\.1:/.test(GD_BASE ?? '')) throw new Error('Solo corre contra el Supabase aislado de este equipo.');
let bien = 0; const mal = []; const dice = (ok, que, extra) => { if (ok) bien++; else mal.push(que); console.log(`${ok ? 'ok' : 'FALLÓ'} - ${que}${ok ? '' : ` → ${JSON.stringify(extra)?.slice(0, 300)}`}`); };
const sql = (q) => execFileSync('psql', ['-XqAt', '-v', 'ON_ERROR_STOP=1', GD_BASE, '-c', q], { encoding: 'utf8' }).trim();
const cliente = (clave = GD_ANON, ficha) => createClient(GD_URL, clave, { auth: { persistSession: false, autoRefreshToken: false }, ...(ficha ? { global: { headers: { Authorization: `Bearer ${ficha}` } } } : {}) });
const servicio = cliente(GD_SERVICIO); const anonimo = cliente();
const sha = (b) => createHash('sha256').update(b).digest('hex'); const PDF = 'application/pdf';
const pdf = (t) => Buffer.from(`%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj 3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]>>endobj\n% FICTICIO ${t}\ntrailer<</Root 1 0 R>>\n%%EOF`);
const rpc = async (c, f, a = {}) => { const { data, error } = await c.rpc(f, a); return error ? { error: `${error.code} ${error.message}` } : { data }; };
const ruta = (doc, ext = 'pdf') => `${doc}/${randomUUID()}.${ext}`;
const subir = async (c, doc, b, mime = PDF, r = ruta(doc), op = {}) => { const { error } = await c.storage.from('gd').upload(r, b, { contentType: mime, ...op }); return { ruta: r, error: error?.message ?? null }; };
const bajar = async (c, r) => { const { data, error } = await c.storage.from('gd').download(r); return error ? { error: String(error.message ?? error.name) } : { b: Buffer.from(await data.arrayBuffer()), mime: data.type }; };
const registrar = (c, doc, r, b, p = {}) => rpc(c, 'gd_version_registrar', { p_documento: doc, p_ruta: r, p_sha256: sha(b), p_bytes: b.length, p_mime: PDF, p_variante: 'original_digital', p_nombre: 'ficticio.pdf', p_motivo: null, ...p });
const cargar = async (c, doc, b, p) => { const s = await subir(c, doc, b); if (s.error) return s; const v = await bajar(c, s.ruta); return { ruta: s.ruta, leido: v.b && sha(v.b) === sha(b), mime: v.mime, ...(await registrar(c, doc, s.ruta, b, p)) }; };
const firmar = async (c, r, s = 60) => { const { data, error } = await c.storage.from('gd').createSignedUrl(r, s); return error ? { error: error.message } : { url: data.signedUrl }; };
/** CUF ficticio con el algoritmo público del SIN: emisor inventado. */
const cuf = (numero, { final = 'A19E23EF34124CD', nit = '1000000600', fecha = '20260614101500123', sucursal = 0 } = {}) => { const b = nit.padStart(13, '0') + fecha + String(sucursal).padStart(4, '0') + '11101' + String(numero).padStart(10, '0') + '0000'; let s = 0; for (let k = 1; k <= 53; k++) s += +b[53 - k] * (2 + ((k - 1) % 8)); const m = s % 11; return BigInt(b + (m === 10 ? 1 : m)).toString(16).toUpperCase() + final; };

// Personas ficticias: cuentas reales de Auth, con contraseña al azar que no se muestra ni se guarda.
const marca = randomBytes(3).toString('hex'); const id = {}; const c = {}; const ficha = {}; const clave = randomBytes(18).toString('base64url');
for (const [k, nombre, perfil, cargo] of [['ger', 'Gerencia', 'gerencia', 'gerente_general'], ['con', 'Contabilidad', 'tesoreria', 'contadora'], ['com', 'Comercial', 'comercial', 'comercial'], ['otro', 'Otro comercial', 'comercial', 'comercial'], ['cex', 'Comercio Exterior', 'porteria', null], ['alm', 'Almacén', 'almacen', null], ['log', 'Logística', 'logistica', null]]) {
  const email = `${k}.${marca}@ficticio.test`; const { data, error } = await servicio.auth.admin.createUser({ email, password: clave, email_confirm: true }); if (error) throw error;
  id[k] = data.user.id; sql(`update public.usuarios set activo = true, nombre = '${nombre} ${marca}', perfiles = '{${perfil}}' where id = '${id[k]}'${cargo ? `; insert into public.erp_cargos (usuario_id, cargo) values ('${id[k]}', '${cargo}') on conflict (usuario_id) do update set cargo = excluded.cargo` : ''}`);
  c[k] = cliente(); const s = await c[k].auth.signInWithPassword({ email, password: clave }); if (s.error) throw s.error; ficha[k] = s.data.session.access_token;
}
const [planta, cli, ajeno, peru] = [`insert into public.unidades_negocio (nombre, orden) values ('Planta ${marca}', 900) returning id`, `insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Ficticios ${marca}', 'BO', '${id.com}') returning id`, `insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno ${marca}', 'BO', '${id.otro}') returning id`, `insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios ${marca}', 'PE', '${id.com}') returning id`].map((q) => sql(q).split('\n')[0]);
const bases = await servicio.storage.getBucket('gd');

console.log('\n# 1 · Privado y cerrado de entrada');
dice(bases.data?.public === false && bases.data.file_size_limit === 20971520, 'el depósito «gd» es privado y con límite de 20 MB', bases);
sql("delete from public.configuracion where clave = 'gd_respaldo'; update public.configuracion_modulos set activo = false where modulo = 'gestion_documental'");
dice(/^42501/.test((await rpc(c.com, 'gd_bandeja')).error), 'con el módulo apagado nadie abre la bandeja');
sql("update public.configuracion_modulos set activo = true where modulo = 'gestion_documental'");
const abrir = (q, p) => rpc(q, 'gd_expediente_abrir', { p: { unidad_id: planta, ...p } }); const documento = async (q, exp, tipo, p = {}) => (await rpc(q, 'gd_documento_crear', { p: { expediente_id: exp, tipo, numero: `${tipo}-${marca}`, ...p } })).data;
const nac = (await abrir(c.com, { titulo: `Nacional ${marca}`, mercado: 'nacional', cliente_id: cli })).data; const exp = (await abrir(c.com, { titulo: `Exportación ${marca}`, mercado: 'exportacion', pais: 'PE', cliente_id: peru })).data;
const guia = await documento(c.com, nac, 'guia'); dice(!!nac && !!exp && !!guia, 'Comercial abre una venta nacional y una exportación con su cuenta');
const s0 = await subir(c.com, guia, pdf('sin ensayo')); dice(/row-level security/i.test(s0.error), 'sin ensayo de restauración, Storage rechaza el original', s0);
dice(/^42501/.test((await rpc(c.con, 'gd_respaldo_registrar', { p_ensayado_en: '2026-12-22', p_archivos: 1, p_responsable: 'Prueba', p_evidencia: 'Ensayo ficticio' })).error), 'el ensayo solo lo registra la Gerencia');
await rpc(c.ger, 'gd_respaldo_registrar', { p_ensayado_en: sql("select (now() at time zone 'America/La_Paz')::date"), p_archivos: 1, p_responsable: 'Responsable ficticio', p_evidencia: 'Ensayo ficticio de restauración' });

console.log('\n# 2 · Carga, versiones y huella');
const b1 = pdf('guía v1'); const v1 = await cargar(c.com, guia, b1); dice(v1.data?.numero === 1 && v1.leido && v1.mime === PDF, 'sube, vuelve a leer lo guardado, coincide la huella y queda como versión 1', v1);
const meta = JSON.parse(sql(`select jsonb_build_object('size', metadata ->> 'size', 'mime', metadata ->> 'mimetype', 'dueno', owner_id) from storage.objects where name = '${v1.ruta}'`)); dice(+meta.size === b1.length && meta.mime === PDF && meta.dueno === id.com, 'Storage guarda el tamaño, el tipo y la persona que lo subió', meta);
const b2 = pdf('guía v2 firmada'); const sm = await cargar(c.com, guia, b2); dice(/motivo de la nueva versión/.test(sm.error), 'una versión nueva exige motivo', sm);
const v2 = await cargar(c.com, guia, b2, { p_variante: 'firmado', p_motivo: 'Copia firmada por el cliente' }); dice(v2.data?.numero === 2 && !v2.data.repetida, 'la copia firmada queda como versión 2 del mismo documento', v2);
dice((await cargar(c.com, guia, b1, { p_motivo: 'Otra vez el mismo' })).data?.repetida === true, 'el mismo archivo no crea otra versión');
const s3 = await subir(c.com, guia, pdf('tamaño')); dice(/tamaño/.test((await registrar(c.com, guia, s3.ruta, pdf('otro contenido más largo'), { p_motivo: 'Tamaño falso' })).error), 'declarar otro tamaño se rechaza contra lo que guardó Storage');
dice(/tipo del archivo/.test((await registrar(c.com, guia, s3.ruta, pdf('tamaño'), { p_mime: 'image/png', p_motivo: 'Tipo falso' })).error), 'declarar otro tipo también');
const five = await Promise.all([1, 2, 3, 4, 5].map((n) => cargar(c.com, guia, pdf(`simultánea ${n}`), { p_motivo: `Carga simultánea ${n}` }))); dice(five.map((x) => x.data?.numero).sort().join() === '3,4,5,6,7', 'cinco cargas simultáneas se numeran sin repetir ni saltar', five.map((x) => x.error ?? x.data));
dice(!!(await subir(c.com, guia, Buffer.from('MZ ejecutable'), 'application/x-msdownload', `${guia}/${randomUUID()}.exe`)).error && !!(await subir(c.com, guia, Buffer.from('<h1>x</h1>'), 'text/html')).error, 'Storage rechaza tipos no admitidos');
dice(!!(await subir(c.com, guia, Buffer.alloc(20971521, 1))).error, 'y archivos de más de 20 MB');
dice(!!(await subir(c.com, guia, pdf('ruta'), PDF, `clientes/${marca}.pdf`)).error && !!(await subir(c.com, guia, pdf('ruta'), PDF, `${guia}/../${randomUUID()}.pdf`)).error, 'y rutas que no son la opaca del documento');

console.log('\n# 3 · Nadie cambia ni borra un original');
const st = c.com.storage.from('gd'); const g = c.ger.storage.from('gd');
dice(!!(await subir(c.com, guia, pdf('encima'), PDF, v1.ruta, { upsert: true })).error && !!(await st.update(v1.ruta, pdf('encima'), { contentType: PDF })).error, 'no se sobrescribe, ni quien lo subió');
await st.remove([v1.ruta]); await g.remove([v1.ruta]); const mv = await st.move(v1.ruta, ruta(guia)); const cp = await g.copy(v1.ruta, ruta(guia)); dice(!!mv.error && !!cp.error && sql(`select count(*) from storage.objects where name = '${v1.ruta}'`) === '1', 'ni se borra, mueve o copia, tampoco Gerencia');
const ap = await c.ger.from('gd_versiones').update({ sha256: '0'.repeat(64) }).eq('ruta', v1.ruta).select(); const de = await c.ger.from('gd_versiones').delete().eq('ruta', v1.ruta).select(); const ins = await c.ger.from('gd_eventos').insert({ tipo: 'apertura' }).select(); dice(!!ap.error && !!de.error && !!ins.error, 'ni se editan por la API las versiones o la bitácora', [ap, de, ins]);

console.log('\n# 4 · Descargas');
const [f1, f2] = sql(`select id from public.gd_versiones where documento_id = '${guia}' and numero < 3 order by numero`).split('\n');
dice(!!(await bajar(c.com, v1.ruta)).error && !!(await firmar(c.com, v1.ruta)).error, 'sin abrirlo por el sistema no hay descarga ni enlace, aunque se conozca la ruta');
const a1 = await rpc(c.com, 'gd_version_abrir', { p_version: f1 }); const e1 = await firmar(c.com, a1.data?.ruta); const r1 = await fetch(e1.url ?? GD_URL); const d1 = Buffer.from(await r1.arrayBuffer());
dice(a1.data?.permitido && r1.status === 200 && sha(d1) === sha(b1) && r1.headers.get('content-type') === PDF, 'al abrir la versión 1 se descarga el original exacto, aunque ya exista la 2', e1);
const a2 = await rpc(c.com, 'gd_version_abrir', { p_version: f2 }); dice(sha((await bajar(c.com, a2.data.ruta)).b) === sha(b2), 'y la versión 2 es la copia firmada');
dice(sql(`select count(*) from public.gd_eventos where tipo = 'apertura' and version_id = '${f1}' and actor = '${id.com}'`) === '1', 'cada apertura queda en la bitácora con su autor');
const corto = await firmar(c.com, v1.ruta, 1); await new Promise((r) => setTimeout(r, 2500)); dice((await fetch(corto.url)).status === 400, 'el enlace vencido ya no abre');
const otroArchivo = e1.url.replace(v1.ruta, v2.ruta); dice((await fetch(otroArchivo)).status === 400 && (await fetch(`${GD_URL}/storage/v1/object/public/gd/${v1.ruta}`)).status === 400, 'un enlace no sirve para otro archivo y no existe dirección pública');

console.log('\n# 5 · Aislamiento entre personas');
for (const [k, q, n] of [['otro', c.otro, 'otro comercial'], ['cex', c.cex, 'Comercio Exterior'], ['alm', c.alm, 'Almacén'], ['log', c.log, 'Logística'], ['', anonimo, 'sin sesión']]) {
  const ab = await rpc(q, 'gd_version_abrir', { p_version: f1 }); const filas = await Promise.all(['gd_expedientes', 'gd_documentos', 'gd_versiones', 'gd_facturas', 'gd_vinculos', 'gd_eventos'].map((t) => q.from(t).select('*'))); const lista = await q.storage.from('gd').list(guia);
  dice(!ab.data?.permitido && filas.every((x) => !x.data?.length) && !lista.data?.length && !!(await bajar(q, v1.ruta)).error && !!(await firmar(q, v1.ruta)).error && !!(await subir(q, guia, pdf(`intruso ${n}`))).error, `venta nacional ajena, ${n}: ni datos, ni lista, ni descarga, ni enlace, ni carga`, [ab, filas.map((x) => x.data?.length ?? x.error?.code), lista]);
  if (k) dice(sql(`select count(*) from public.gd_eventos where tipo = 'acceso_denegado' and actor = '${id[k]}'`) === '1', `y el intento de ${n} queda anotado`);
}
// Con el PR de Usuarios aplicado tiene su propio perfil; sin él, se le asigna con la lista del módulo.
if (sql("select to_regprocedure('public.gd_comercio_exterior_asignar(uuid, boolean)') is not null") === 't') await rpc(c.ger, 'gd_comercio_exterior_asignar', { p_usuario: id.cex, p_asignado: true }); else sql(`update public.usuarios set perfiles = '{comercio_exterior}' where id = '${id.cex}'`);
const le = await documento(c.com, exp, 'lista_empaque'); await cargar(c.com, le, pdf('lista de empaque')); const vle = sql(`select id from public.gd_versiones where documento_id = '${le}'`);
const pasa = await rpc(c.com, 'gd_expediente_cambiar', { p_id: exp, p_revision: 1, p: { responsable_id: id.cex }, p_motivo: 'Pasa a Comercio Exterior' }); const ve = await c.cex.from('gd_expedientes').select('id');
dice(!pasa.error && ve.data?.length === 1 && ve.data[0].id === exp && (await rpc(c.cex, 'gd_version_abrir', { p_version: vle })).data?.permitido && !(await rpc(c.cex, 'gd_version_abrir', { p_version: f1 })).data?.permitido, 'Comercio Exterior ve la exportación asignada y sigue sin ver la nacional', [pasa, ve]);
const dex = await documento(c.cex, exp, 'dex', { fecha: '2026-06-16' }); dice((await cargar(c.cex, dex, pdf('dex'))).data?.numero === 1, 'y carga la DEX en ella');
dice(!!(await registrar(c.com, dex, (await subir(c.cex, dex, pdf('ajena'))).ruta, pdf('ajena'), { p_motivo: 'Archivo de otra persona' })).error, 'nadie registra un archivo que subió otra persona');
const sin = await documento(c.con, nac, 'reporte_sin'); await cargar(c.con, sin, pdf('consulta SIN')); const vs = sql(`select id from public.gd_versiones where documento_id = '${sin}'`); dice(!(await rpc(c.com, 'gd_version_abrir', { p_version: vs })).data?.permitido && !(await c.com.from('gd_documentos').select('id').eq('id', sin)).data?.length && (await rpc(c.ger, 'gd_version_abrir', { p_version: vs })).data?.permitido, 'la comprobación reservada del SIN la abre Gerencia y no Comercial');
const [cab, cue] = ficha.com.split('.'); const falsa = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(cue, 'base64url')), sub: id.ger })).toString('base64url'); const vencida = (() => { const p = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(cue, 'base64url')), exp: 1 })).toString('base64url'); const h = Buffer.from('{"alg":"HS256","typ":"JWT"}').toString('base64url'); return `${h}.${p}.${createHmac('sha256', GD_JWT).update(`${h}.${p}`).digest('base64url')}`; })();
const q1 = await cliente(GD_ANON, `${cab}.${falsa}.${ficha.com.split('.')[2]}`).from('gd_expedientes').select('id'); const q2 = await cliente(GD_ANON, vencida).from('gd_expedientes').select('id'); dice(!!q1.error && !!q2.error, 'una sesión alterada o vencida se rechaza', [q1, q2]);
sql(`update public.usuarios set activo = false where id = '${id.com}'`); const baja = await c.com.from('gd_expedientes').select('id'); const bajaD = await bajar(c.com, v1.ruta); sql(`update public.usuarios set activo = true where id = '${id.com}'`); dice(!baja.data?.length && !!bajaD.error, 'al desactivar a alguien pierde el acceso en el acto, aunque su sesión siga abierta', [baja, bajaD]);

console.log('\n# 5b · Requisitos y vigencia por la API');
const req = async (q, e, t) => (await rpc(q, 'gd_requisitos_estado', { p_expediente: e })).data?.find((x) => x.tipo === t); const regla = (q, p) => rpc(q, 'gd_requisito_regla', { p: { mercado: 'exportacion', area: 'comercio_exterior', ...p } });
dice(/^42501/.test((await regla(c.com, { tipo: 'contrato' })).error) && /^42501/.test((await regla(c.con, { tipo: 'contrato' })).error) && !(await c.com.from('gd_requisitos').select('id').is('expediente_id', null)).data?.length && (await c.con.from('gd_requisitos').select('id').is('expediente_id', null)).data?.length > 10, 'las reglas las cambia Gerencia; Contabilidad las lee y Comercial no');
const flojo = await regla(c.ger, { tipo: 'certificado_origen', cliente_id: peru, obligatorio: false }); const suyo = await regla(c.ger, { tipo: 'certificado_analisis', cliente_id: peru }); const eximido = await regla(c.ger, { tipo: 'fitosanitario', cliente_id: peru, exime: true, motivo: 'Exención ficticia sin nombrar el país' });
const exp2 = (await abrir(c.com, { titulo: `Reglas ${marca}`, mercado: 'exportacion', pais: 'PE', cliente_id: peru, modalidad: 'terrestre' })).data; const rq = await Promise.all(['certificado_origen', 'certificado_analisis', 'fitosanitario', 'informe_inspeccion', 'dex'].map((t) => req(c.com, exp2, t)));
dice(!flojo.error && !suyo.error && !eximido.error && rq.every((x) => x?.obligatorio) && rq[1].origen.join() === 'cliente', 'una regla floja del cliente no quita el general, la suya se suma y su exención no levanta lo que exige Perú', [flojo, suyo, eximido, rq]);
const co = await documento(c.com, exp2, 'certificado_origen'); await cargar(c.com, co, pdf('certificado sin fechas')); const v0 = await req(c.com, exp2, 'certificado_origen'); const ni = await rpc(c.com, 'gd_documento_vigencia', { p_id: co, p: { vigente_desde: '2026-01-01', sin_vencimiento: true }, p_motivo: 'Lo dice el papel' }); const directo = await c.com.from('gd_documentos').update({ vigencia: 'sin_vencimiento' }).eq('id', co).select();
dice(v0?.estado === 'sin_vigencia' && /^42501/.test(ni.error) && !!directo.error, 'un certificado cargado sin fechas no cubre, y Comercial no puede darlo por «no vence» ni por la API', [v0, ni, directo]);
await rpc(c.con, 'gd_documento_vigencia', { p_id: co, p: { vigente_desde: '2026-01-01', sin_vencimiento: true }, p_motivo: 'El certificado dice «validez indefinida»' }); dice((await req(c.com, exp2, 'certificado_origen'))?.estado === 'cubierto', 'confirmado por Contabilidad con su motivo, cubre');

console.log('\n# 6 · Identificación fiscal: NIT del emisor + CUF');
const fac = (q, e, numero, k, p = {}) => rpc(q, 'gd_factura_registrar', { p: { expediente_id: e, emisor_nit: '1000000600', numero: String(numero), cuf: k, moneda: 'BOB', total: 100, ...p } });
const n0 = 100000 + Math.floor(Math.random() * 8e5); const k1 = cuf(n0);
const x1 = await fac(c.com, nac, n0, k1); const x2 = await fac(c.com, nac, n0, cuf(n0, { sucursal: 1 })); const x2b = await fac(c.com, nac, n0, cuf(n0, { fecha: '20270103090000000' })); const x2c = await fac(c.com, nac, n0, cuf(n0, { nit: '1000000709' }), { emisor_nit: '1000000709' });
const conviven = [x1, x2, x2b, x2c]; dice(new Set(conviven.map((x) => x.data?.id)).size === 4 && conviven.every((x) => x.data?.id && !x.data.repetida && !x.data.provisional) && sql(`select count(*) from public.gd_facturas where numero = '${n0}' and etapa = 'registrada'`) === '4', 'igual número y distinto CUF: conviven cuatro facturas (otra sucursal, otra gestión y otro emisor)', conviven);
const xf = await fac(c.com, nac, n0, cuf(n0, { final: 'B19E23EF34124CD' })); dice(xf.data?.provisional === true, 'mismos datos y otro final de CUF: no crea otra factura registrada, queda por revisar', xf);
const x3 = await fac(c.com, nac, n0, k1.toLowerCase()); dice(x3.data?.repetida === true && x3.data.id === x1.data.id, 'CUF duplicado, aunque venga en minúsculas: se detecta y devuelve la que ya estaba', x3);
const x4 = await fac(c.con, exp, n0, k1); dice(x4.data?.repetida === true, 'también si se intenta en otro expediente y con otra persona', x4);
const x5 = await fac(c.otro, (await abrir(c.otro, { titulo: `Otro ${marca}`, mercado: 'nacional', cliente_id: ajeno })).data, n0, k1); dice(x5.data?.repetida === true && !x5.data.id && !x5.data.expediente_id, 'a quien no ve la original solo se le avisa que ya existe', x5);
const k6 = cuf(n0 + 1); const ocho = await Promise.all(Array.from({ length: 8 }, (_, i) => fac(i % 2 ? c.com : c.con, nac, n0 + 1, k6))); dice(ocho.filter((x) => x.data && !x.data.repetida).length === 1 && ocho.every((x) => x.data) && sql(`select count(*) from public.gd_facturas where cuf = '${k6}'`) === '1', 'ocho registros simultáneos del mismo CUF: una sola factura', ocho);
dice((await fac(c.com, nac, n0 + 2, null)).data?.provisional === true && (await fac(c.com, nac, n0 + 3, cuf(n0 + 4))).data?.provisional === true, 'sin CUF, o con un CUF que no corresponde al número: queda provisional');

console.log('\n# 7 · Copia externa y restauración completa');
const fuera = fs.mkdtempSync(path.join(os.tmpdir(), 'gd-copia-')); const { data: lista } = await servicio.rpc('gd_manifiesto'); const t0 = Date.now(); let malas = 0;
for (const x of lista) { const r = await bajar(servicio, x.ruta); if (!r.b || sha(r.b) !== x.sha256 || r.b.length !== x.bytes) { malas++; continue; } fs.mkdirSync(path.join(fuera, path.dirname(x.ruta)), { recursive: true }); fs.writeFileSync(path.join(fuera, x.ruta), r.b, { flag: 'wx' }); }
dice(lista.length >= 10 && malas === 0, `se copian fuera de Supabase los ${lista.length} archivos del manifiesto y cada huella coincide`);
await servicio.storage.from('gd').remove(lista.map((x) => x.ruta)); await rpc(c.com, 'gd_version_abrir', { p_version: f1 }); dice(!!(await bajar(c.com, v1.ruta)).error && sql(`select count(*) from storage.objects where bucket_id = 'gd' and name in (select ruta from public.gd_versiones)`) === '0', 'se simula la pérdida: el depósito queda sin ningún original');
for (const x of lista) await servicio.storage.from('gd').upload(x.ruta, fs.readFileSync(path.join(fuera, x.ruta)), { contentType: sql(`select mime from public.gd_versiones where id = '${x.version_id}'`), upsert: false });
let iguales = 0; for (const x of lista) { const r = await bajar(servicio, x.ruta); if (r.b && sha(r.b) === x.sha256) iguales++; } dice(iguales === lista.length, `se restauran en su misma ruta y las ${iguales} huellas coinciden con la base (${((Date.now() - t0) / 1000).toFixed(1)} s en total)`);
await rpc(c.com, 'gd_version_abrir', { p_version: f1 }); dice(sha((await bajar(c.com, v1.ruta)).b ?? Buffer.alloc(0)) === sha(b1) && !!(await bajar(c.otro, v1.ruta)).error && !!(await subir(c.com, guia, pdf('encima'), PDF, v1.ruta, { upsert: true })).error, 'tras restaurar, cada persona ve lo mismo que antes y nadie puede sobrescribir');
fs.appendFileSync(path.join(fuera, v2.ruta), 'x'); dice(sha(fs.readFileSync(path.join(fuera, v2.ruta))) !== lista.find((x) => x.ruta === v2.ruta).sha256, 'una copia dañada se detecta por su huella'); fs.rmSync(fuera, { recursive: true });

console.log(`\n${bien} comprobaciones correctas, ${mal.length} con falla`); if (mal.length) { console.log(mal.map((x) => `  · ${x}`).join('\n')); process.exit(1); }
