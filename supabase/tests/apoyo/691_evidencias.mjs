// Parte de 691_evidencias_almacenamiento.sh: habla con storage-api y postgrest como lo hace el panel (misma ruta de subida, mismas funciones de la base).
import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { responderArchivo } from '../../../apps/despacho/src/lib/enlaceArchivo.ts';

const { ARCHIVOS_URL: A, DATOS_URL: D, CLAVE691, BD691 } = process.env;
const sql = (q) => execFileSync('psql', ['-XqtA', '-v', 'ON_ERROR_STOP=1', '-d', BD691, '-c', q], { encoding: 'utf8' }).trim();
const b64 = (x) => Buffer.from(typeof x === 'string' ? x : JSON.stringify(x)).toString('base64url');
const ficha = (carga) => { const t = `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64({ iss: 'prueba', iat: 1, exp: 4102444800, ...carga })}`; return `${t}.${createHmac('sha256', CLAVE691).update(t).digest('base64url')}`; };
const sha = (b) => createHash('sha256').update(b).digest('hex');
let malas = 0;
const ok = (c, m, detalle = '') => { if (c) console.log(`ok - ${m}`); else { malas++; console.log(`FALLÓ: ${m} ${detalle}`); } };

const servicio = ficha({ role: 'service_role' });
const anonimo = ficha({ role: 'anon' });
const pedir = (url, quien, op = {}) => fetch(url, { ...op, headers: { ...(quien ? { Authorization: `Bearer ${quien}`, apikey: anonimo } : {}), ...op.headers } });
const subir = (quien, dep, ruta, cuerpo, tipo, extra = {}, metodo = 'POST') => pedir(`${A}/object/${dep}/${ruta}`, quien, { method: metodo, body: cuerpo, headers: { 'Content-Type': tipo, 'x-upsert': 'false', ...extra } });
const leer = (quien, dep, ruta) => pedir(`${A}/object/authenticated/${dep}/${ruta}`, quien);
const firmar = async (quien, dep, ruta, s = 60) => { const r = await pedir(`${A}/object/sign/${dep}/${ruta}`, quien, { method: 'POST', body: JSON.stringify({ expiresIn: s }), headers: { 'Content-Type': 'application/json' } }); return r.ok ? A + (await r.json()).signedURL : null; };
const listar = async (quien, dep, carpeta) => { const r = await pedir(`${A}/object/list/${dep}`, quien, { method: 'POST', body: JSON.stringify({ prefix: carpeta, limit: 100, offset: 0 }), headers: { 'Content-Type': 'application/json' } }); return r.ok ? (await r.json()).length : 0; };
const bytes = async (r) => Buffer.from(await r.arrayBuffer());

if (process.argv[2] === 'huellas') { // Una línea por archivo registrado, con la huella de lo que se recupera de verdad.
  for (const f of sql("select bucket_id || '/' || name from storage.objects order by 1").split('\n').filter(Boolean)) {
    const r = await pedir(`${A}/object/${f}`, servicio);
    console.log(`${f} ${r.ok ? sha(await bytes(r)) : `NO SE LEE ${r.status}`}`);
  }
  process.exit(0);
}
if (process.argv[2] === 'respaldar' || process.argv[2] === 'recuperar') { // Por la dirección del almacenamiento y con la clave de servicio, como habría que hacerlo en Supabase: la carpeta queda fuera de él, con su lista de huellas.
  const dir = process.argv[3], lista = `${dir}/lista.json`;
  if (process.argv[2] === 'respaldar') {
    const f = JSON.parse(sql("select json_agg(json_build_object('dep', bucket_id, 'ruta', name, 'tipo', metadata ->> 'mimetype') order by bucket_id, name) from storage.objects"));
    for (const x of f) {
      const r = await pedir(`${A}/object/${x.dep}/${x.ruta}`, servicio); if (!r.ok) throw new Error(`No se pudo respaldar ${x.ruta}`);
      const b = await bytes(r); x.sha256 = sha(b); mkdirSync(dirname(`${dir}/${x.dep}/${x.ruta}`), { recursive: true }); writeFileSync(`${dir}/${x.dep}/${x.ruta}`, b);
    }
    writeFileSync(lista, JSON.stringify(f, null, 1));
  } else for (const x of JSON.parse(readFileSync(lista, 'utf8'))) {
    const b = readFileSync(`${dir}/${x.dep}/${x.ruta}`); if (sha(b) !== x.sha256) throw new Error(`La copia de ${x.ruta} está dañada`);
    const r = await subir(servicio, x.dep, x.ruta, b, x.tipo, { 'x-upsert': 'true' }); if (!r.ok) throw new Error(`No se pudo reponer ${x.ruta}: ${await r.text()}`);
  }
  process.exit(0);
}
if (process.argv[2] === 'faltan') { // El registro está y el archivo no: el enlace se firma igual, pero abrirlo da error. Por eso el panel lo comprueba antes de redirigir.
  const [dep, ruta] = sql("select bucket_id || ' ' || name from storage.objects where name like 'salidas/%' limit 1").split(' ');
  const enlace = await firmar(servicio, dep, ruta);
  const r = enlace && await fetch(enlace, { headers: { Range: 'bytes=0-0' } });
  ok(enlace && !r.ok, `con el registro pero sin el archivo, el enlace se firma y al abrirlo responde ${r?.status}: es el enlace roto que el panel evita`);
  const p = await responderArchivo(enlace);
  ok(p.status === 404 && !p.headers.get('location') && /falta en el almacenamiento/.test(await p.text()), 'el panel no redirige: dice que el archivo falta', p.status);
  process.exit(malas ? 1 : 0);
}

for (let i = 0; i < 60 && !(await fetch(`${D}/`).then((r) => r.ok, () => false)); i++) await new Promise((r) => setTimeout(r, 500));
const personas = Object.fromEntries(sql("select left(email, 3) || ' ' || id from auth.users where email like '%66@salidas.test'").split('\n').map((l) => l.split(' ')));
const como = (p) => ficha({ role: 'authenticated', sub: personas[p] });
const rpc = async (p, f, datos) => { const r = await pedir(`${D}/rpc/${f}`, como(p), { method: 'POST', body: JSON.stringify(datos), headers: { 'Content-Type': 'application/json' } }); const t = await r.text(); return { ok: r.ok, texto: t, dato: t ? JSON.parse(t) : null }; };
const cliente = sql("select id from public.clientes where razon_social = 'Cliente de prueba 66'");
const camion = (placa) => sql(`select a.id from public.asignaciones a join public.vehiculos v on v.id = a.vehiculo_id where v.placa = '${placa}'`);
const lote = sql("select id from public.lotes_producidos where codigo = 'P66-ANA'");
const foto = () => Buffer.concat([Buffer.from('ffd8ffe000104a46494600010100000100010000', 'hex'), randomBytes(180_000), Buffer.from('ffd9', 'hex')]);
const pdf = () => Buffer.concat([Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\n'), randomBytes(60_000), Buffer.from('\ntrailer<</Root 1 0 R>>\n%%EOF')]);

// Cada depósito: quién sube, quién lee y quién no, según las funciones de la base que muestran esos mismos datos.
const DEPOSITOS = [
  { que: 'salida irregular', dep: 'erp', carpeta: 'salidas', sube: 'gua', leen: ['gua', 'alm', 'ger'], no: ['tes', 'com', 'pla'] },
  { que: 'excepción de Calidad', dep: 'erp', carpeta: 'excepciones-calidad', sube: 'ger', leen: ['ger', 'pro', 'alm'], no: ['gua', 'pla', 'com', 'tes'] },
  { que: 'aprobación excepcional de turno', dep: 'erp', carpeta: 'turnos-excepcion', sube: 'ger', leen: ['ger', 'adm'], no: ['gua', 'pla', 'com', 'alm'] },
  { que: 'comprobante de cobro (regularización de pedido)', dep: 'erp', carpeta: 'regularizaciones', sube: 'tes', leen: ['tes', 'ger', 'adm'], no: ['gua', 'pla', 'alm', 'com'] },
  { que: 'comprobante de cobro anterior', dep: 'cobranzas', carpeta: cliente, sube: 'ger', leen: ['ger', 'adm'], no: ['gua', 'pla', 'alm', 'pro'] },
  { que: 'comprobante del libro anterior de Tesorería', dep: 'tesoreria', carpeta: 'mov', sube: 'ger', leen: ['ger', 'adm'], no: ['gua', 'pla', 'alm', 'com'] },
];
const guardados = {};
for (const d of DEPOSITOS) {
  const f = foto(), p = pdf();
  const rf = `${d.carpeta}/${randomUUID()}.jpg`, rp = `${d.carpeta}/${randomUUID()}.pdf`;
  const s1 = await subir(como(d.sube), d.dep, rf, f, 'image/jpeg'), s2 = await subir(como(d.sube), d.dep, rp, p, 'application/pdf');
  ok(s1.ok && s2.ok, `${d.que}: sube foto y PDF`, `${s1.status} ${s2.status} ${s1.ok ? '' : await s1.text()}`);
  guardados[d.carpeta] = { foto: rf, pdf: rp, f, p };
  let iguales = true;
  for (const q of d.leen) for (const [r, b, t] of [[rf, f, 'image/jpeg'], [rp, p, 'application/pdf']]) {
    const e = await firmar(como(q), d.dep, r); const x = e && await fetch(e);
    if (!x?.ok || x.headers.get('content-type') !== t || sha(await bytes(x)) !== sha(b)) { iguales = false; console.log(`  no coincide: ${q} ${r} ${x?.status ?? 'sin enlace'}`); }
  }
  ok(iguales, `${d.que}: ${d.leen.join(', ')} lo abren con enlace firmado y la huella SHA-256 es la misma`);
  const ven = [];
  for (const [q, t] of [...d.no.map((x) => [x, como(x)]), ['anónimo', anonimo], ['sin clave', null]]) {
    if ((await leer(t, d.dep, rf)).ok) ven.push(`${q} lee`);
    if (await firmar(t, d.dep, rf)) ven.push(`${q} firma`);
    if (await listar(t, d.dep, d.carpeta) > 0) ven.push(`${q} lista`);
    if ((await subir(t, d.dep, `${d.carpeta}/${randomUUID()}.jpg`, f, 'image/jpeg')).ok) ven.push(`${q} sube`);
  }
  if ((await fetch(`${A}/object/public/${d.dep}/${rf}`)).ok) ven.push('dirección pública');
  ok(ven.length === 0, `${d.que}: ${d.no.join(', ')}, un anónimo y la dirección pública no leen, no firman, no listan ni suben`, ven.join(', '));

  // Tipos y tamaños.
  const n = (x) => `${d.carpeta}/${randomUUID()}.${x}`;
  const t = [await subir(como(d.sube), d.dep, n('html'), '<script>1</script>', 'text/html'), await subir(como(d.sube), d.dep, n('svg'), '<svg/>', 'image/svg+xml'), await subir(como(d.sube), d.dep, n('exe'), randomBytes(100), 'application/octet-stream')];
  ok(t.every((x) => !x.ok), `${d.que}: rechaza HTML, SVG y ejecutables`, t.map((x) => x.status).join());
  const grande = await subir(como(d.sube), d.dep, n('pdf'), Buffer.alloc(10 * 1024 * 1024 + 1), 'application/pdf'), justo = await subir(como(d.sube), d.dep, n('pdf'), Buffer.concat([p, Buffer.alloc(10 * 1024 * 1024 - p.length)]), 'application/pdf');
  ok(!grande.ok && justo.ok, `${d.que}: 10 MB sí, un byte más no`, `${grande.status} ${justo.status}`);

  // Nadie reemplaza, mueve ni borra; tampoco quien lo subió ni el administrador.
  const toques = [];
  for (const q of [d.sube, 'adm', 'ger', 'gua']) {
    const otro = foto();
    if ((await subir(como(q), d.dep, rf, otro, 'image/jpeg')).ok) toques.push(`${q} sube encima`);
    if ((await subir(como(q), d.dep, rf, otro, 'image/jpeg', { 'x-upsert': 'true' })).ok) toques.push(`${q} reemplaza`);
    if ((await subir(como(q), d.dep, rf, otro, 'image/jpeg', {}, 'PUT')).ok) toques.push(`${q} actualiza`);
    if ((await pedir(`${A}/object/move`, como(q), { method: 'POST', body: JSON.stringify({ bucketId: d.dep, sourceKey: rf, destinationKey: n('jpg') }), headers: { 'Content-Type': 'application/json' } })).ok) toques.push(`${q} mueve`);
    await pedir(`${A}/object/${d.dep}/${rf}`, como(q), { method: 'DELETE' });
    await pedir(`${A}/object/${d.dep}`, como(q), { method: 'DELETE', body: JSON.stringify({ prefixes: [rf] }), headers: { 'Content-Type': 'application/json' } });
  }
  const queda = await leer(como(d.leen[0]), d.dep, rf);
  ok(toques.length === 0 && queda.ok && sha(await bytes(queda)) === sha(f), `${d.que}: nadie lo reemplaza, mueve ni borra; sigue idéntico`, `${toques.join(', ')} ${queda.status}`);
}

// Enlaces: vencen, y no sirven para otro archivo.
const s = guardados.salidas;
const corto = await firmar(como('gua'), 'erp', s.foto, 1);
ok((await fetch(corto)).ok && (await new Promise((r) => setTimeout(r, 2500)), !(await fetch(corto)).ok), 'el enlace firmado vence');
ok(!(await fetch((await firmar(como('gua'), 'erp', s.foto)).replace(s.foto, s.pdf))).ok, 'el enlace de un archivo no abre otro');
ok(await firmar(como('gua'), 'erp', `salidas/${randomUUID()}.jpg`) === null, 'un archivo que no existe no da enlace');

// Vincular: la base exige que el archivo haya llegado, y la ruta se obtiene de vuelta por la función que usa el panel.
const reg = (a, e) => rpc('gua', 'salida_irregular_registrar', { p: { asignacion_id: a, salida_efectiva: new Date(Date.now() - 40 * 60000).toISOString(), motivo: 'Salió sin pasar por la garita', responsable: 'Jefe de despacho de turno', evidencia: e } });
const falta = await reg(camion('066AAA'), [`salidas/${randomUUID()}.jpg`]);
ok(!falta.ok && /no se subió bien|no lleg/i.test(falta.texto), 'una salida no se vincula a un archivo que no se subió', falta.texto);
const r1 = await reg(camion('066AAA'), [s.foto]);
const idSalida = r1.dato?.id;
const evento = idSalida && sql(`select id from public.salidas_irregulares_eventos where salida_id = '${idSalida}' and accion = 'evidencia'`);
const ruta = evento && (await rpc('alm', 'salida_irregular_archivo', { p_salida: idSalida, p_evento: Number(evento) })).dato;
ok(ruta === s.foto && sha(await bytes(await fetch(await firmar(como('alm'), 'erp', ruta)))) === sha(s.f), 'salida irregular registrada con su foto: Almacén la recupera por el panel, idéntica', r1.texto);
ok((await rpc('com', 'salida_irregular_archivo', { p_salida: idSalida, p_evento: Number(evento) })).dato === null, 'Comercial no obtiene ni la ruta');
const x = await rpc('alm', 'calidad_excepcion_pedir', { p_asignacion: camion('066BBB'), p_nota: null, p_lote: lote, p_motivo: 'El laboratorio entrega mañana' });
const hoy = new Date(Date.now() + 6 * 3600000).toISOString();
const dec = await rpc('ger', 'calidad_excepcion_decidir', { p_id: x.dato, p_otorga: true, p: { motivo: 'Análisis preliminar conforme', condiciones: 'Descarga separada en destino', evidencia: guardados['excepciones-calidad'].pdf, vence_en: hoy } });
ok(dec.ok && sql(`select evidencia from public.calidad_excepciones where id = '${x.dato}'`) === guardados['excepciones-calidad'].pdf, 'excepción de Calidad otorgada con su documento', `${x.texto} ${dec.texto}`);
// Hoy un cobro lleva archivo solo al reconocerlo en la regularización de un pedido; las pantallas anteriores de cobros quedaron cerradas y de ellas solo se leen sus archivos.
const c = guardados.regularizaciones;
const pedido = sql("select id from public.pedidos where producto = 'Harina de prueba 66' order by codigo limit 1");
const cobro = { motivo: 'Cobro sin registrar', respaldo: 'Extracto del banco', cobro_monto: '100', cobro_moneda: 'BOB', cobro_fecha: sql('select public.erp__hoy()'), cobro_cuenta: 'Banco 691', cobro_operacion: 'OP-691' };
const sinSubir = await rpc('tes', 'reg_pedido_proponer', { p_pedido: pedido, p_datos: { ...cobro, archivo: `regularizaciones/${randomUUID()}.jpg` } });
ok(!sinSubir.ok && /no terminó de subirse/.test(sinSubir.texto), 'un cobro no se vincula a un comprobante que no se subió', sinSubir.texto);
const ab = await rpc('tes', 'reg_pedido_proponer', { p_pedido: pedido, p_datos: { ...cobro, archivo: c.foto } });
ok(ab.ok && sql(`select archivo from public.regularizaciones_pedido where id = '${ab.dato}'`) === c.foto, 'cobro reconocido con su comprobante', ab.texto);
for (const f of ['registrar_abono', 'registrar_movimiento_tesoreria']) ok(/42501/.test((await rpc('ger', f, { p_datos: {} })).texto), `${f} sigue cerrada: nadie agrega comprobantes por la pantalla anterior`);
const abre = await responderArchivo(await firmar(como('ger'), 'erp', c.foto)), viejo = await responderArchivo(`${A}/object/sign/erp/${c.foto}?token=x`);
ok(abre.status === 302 && sha(await bytes(await fetch(abre.headers.get('location')))) === sha(c.f), 'el panel comprueba el archivo y lleva a él', abre.status);
ok(viejo.status !== 302, 'el panel no redirige a un enlace que el almacenamiento rechaza', viejo.status);
process.exit(malas ? 1 : 0);
