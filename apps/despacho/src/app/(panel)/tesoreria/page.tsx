import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError, mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import PestanasTesoreria from './Pestanas';
import { leerEstado } from '@/lib/tipoCambio';
import {
  CONDICION_TRIBUTARIA, GRUPO_FLUJO, MEDIO_PAGO, ROL_TERCERO, TIPO_CONCEPTO, TIPO_CUENTA, USO_CUENTA, VISTAS,
  fechaCorta, monto, textoCuentas, textoDe, textoFaltan, totalEnBs, totalesPorMoneda, vistaValida,
  type Moneda, type VistaTesoreria,
} from '@/lib/tesoreria';
import {
  cargarSaldoApertura, guardarCentro, guardarConcepto, guardarCuentaDinero, guardarFechaCorte,
  guardarTercero, guardarUnidad, marcarDistintos, revisarSaldoApertura, unirTerceros,
} from './acciones';

export const dynamic = 'force-dynamic';

interface Unidad { id: string; nombre: string; activa: boolean }
interface Cuenta {
  id: string; banco: string; moneda: Moneda; tipo: string; ultimos4: string | null; titular: string | null; uso: string;
  activa: boolean; clase: 'banco' | 'caja'; unidad_id: string | null; custodio_id: string | null; fondo_fijo: number | null;
}
interface Saldo {
  id: string; cuenta_id: string; fecha_corte: string; moneda: Moneda; monto: number; soporte: string;
  cargado_por: string | null; revisado_por: string | null; revisado_en: string | null;
}
interface Persona { id: string; nombre: string; perfiles: string[] }
interface Tercero {
  id: string; nombre: string; roles: string[]; detalle: string | null; pais: string | null; documento: string | null;
  documento_valido: boolean; tipo_persona: string | null; tipo_documento: string | null; condicion_tributaria: string | null;
  pago_medio: string | null; pago_moneda: string | null; notas: string | null; faltan: number; documento_origen: string | null;
}
interface Duplicado { tercero_a: string; nombre_a: string; tercero_b: string; nombre_b: string; motivo: string }
interface Concepto { id: string; codigo: string; nombre: string; tipo: string; grupo: string; pide_centro: boolean; activo: boolean }
interface Centro {
  id: string; codigo: string; nombre: string; unidad_id: string | null; responsable_id: string | null; activo: boolean;
}

const INICIALES_BANCO = (n: string) => n.split(/\s+/).filter((p) => !/^(banco|caja|de|del|s\.?a\.?)$/i.test(p)).map((p) => p[0]).join('').slice(0, 2).toUpperCase() || n.slice(0, 2).toUpperCase();
const MONEDA_CORTA: Record<Moneda, string> = { USD: 'USD', BOB: 'Bs' };

function Opciones({ valores, vacio }: { valores: Record<string, string>; vacio?: string }) {
  return (
    <>
      {vacio !== undefined && <option value="">{vacio}</option>}
      {Object.entries(valores).map(([v, t]) => <option key={v} value={v}>{t}</option>)}
    </>
  );
}

/** Gestión · Tesorería (ERP · E1, una sola empresa): cuentas y cajas, terceros, conceptos y centros de costo. */
export default async function PaginaTesoreria({ searchParams }: {
  searchParams: Promise<{ ver?: string; rol?: string; q?: string; faltan?: string }>;
}) {
  const sp = await searchParams;
  const ver: VistaTesoreria = vistaValida(sp.ver);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const { data: sesion } = await supabase.auth.getClaims();
  const yo = (sesion?.claims?.sub as string | undefined) ?? null;

  const [uni, cor, ctas, sal, per, con, cen, ter, dup, tcData, pend] = await Promise.all([
    supabase.from('unidades_negocio').select('id, nombre, activa').order('orden'),
    supabase.rpc('tesoreria_fecha_corte'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, tipo, ultimos4, titular, uso, activa, clase, unidad_id, custodio_id, fondo_fijo')
      .order('clase').order('banco'),
    supabase.from('saldos_apertura').select('id, cuenta_id, fecha_corte, moneda, monto, soporte, cargado_por, revisado_por, revisado_en').eq('vigente', true),
    supabase.rpc('personas_tesoreria'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, tipo, grupo, pide_centro, activo').order('orden'),
    supabase.from('centros_costo').select('id, codigo, nombre, unidad_id, responsable_id, activo').order('orden'),
    ver === 'terceros' ? supabase.rpc('terceros_lista') : Promise.resolve({ data: null, error: null }),
    supabase.rpc('terceros_posibles_duplicados'),
    supabase.rpc('estado_tipo_cambio'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (uni.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><div className="mensaje-error">{mensajeLectura('esta información', uni.error)}</div></section></>;
  }
  const fechaCorte = (cor.data as string | null) ?? null;
  const unidades = (uni.data ?? []) as Unidad[];
  const cuentas = ((ctas.data ?? []) as Cuenta[]).map((c) => ({ ...c, fondo_fijo: c.fondo_fijo === null ? null : Number(c.fondo_fijo) }));
  const saldos = ((sal.data ?? []) as Saldo[]).map((s) => ({ ...s, monto: Number(s.monto) }));
  const personas = (per.data ?? []) as Persona[];
  const conceptos = (con.data ?? []) as Concepto[];
  const centros = (cen.data ?? []) as Centro[];
  const terceros = (ter.data ?? []) as Tercero[];
  const duplicados = (dup.data ?? []) as Duplicado[];
  const tc = leerEstado(tcData.data)?.valor_hoy ?? null;
  const pendientes = pend.error ? null : pend.count ?? 0;
  const nombrePersona = (id: string | null) => (id && personas.find((p) => p.id === id)?.nombre) || null;
  const nombreUnidad = (id: string | null) => unidades.find((u) => u.id === id)?.nombre ?? null;
  const cuentasActivas = cuentas.filter((c) => c.activa).length;
  const conteos: Record<VistaTesoreria, number> = {
    cuentas: cuentasActivas, terceros: terceros.length || 0,
    conceptos: conceptos.filter((c) => c.activo).length, centros: centros.filter((c) => c.activo).length,
  };

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería</p>
          <h1>{VISTAS.find((v) => v.clave === ver)?.texto}</h1>
          <p className="ayuda">{{
            cuentas: 'Dónde está el dinero de la empresa. Cada cobro y cada pago sale o entra a una de estas cuentas.',
            terceros: 'Cada persona o empresa con la que hay dinero de por medio, una sola vez, aunque sea cliente y transportista a la vez.',
            conceptos: 'Para qué entra o sale el dinero. Concepto, centro de costo y cuenta contable son cosas distintas.',
            centros: 'A qué parte del negocio y a qué planta corresponde cada gasto o ingreso.',
          }[ver]}</p>
        </div>
      </div>
      <PestanasTesoreria activa={ver} conteos={{ ...conteos, ...(terceros.length ? {} : { terceros: undefined }), revisar: pendientes ?? undefined }} />

      {ver === 'cuentas' && (
        <VistaCuentas fechaCorte={fechaCorte} cuentas={cuentas}
          saldos={saldos} unidades={unidades} personas={personas} tc={tc} yo={yo}
          configura={configura} nombreUnidad={nombreUnidad} nombrePersona={nombrePersona} />
      )}
      {ver === 'terceros' && (
        <VistaTerceros terceros={terceros} duplicados={duplicados} configura={configura} rol={sp.rol} q={sp.q} soloFaltan={sp.faltan === '1'} error={(ter.error ? detalleError(ter.error) : null) ?? null} />
      )}
      {ver === 'conceptos' && <VistaConceptos conceptos={conceptos} configura={configura} />}
      {ver === 'centros' && (
        <VistaCentros centros={centros} unidades={unidades} personas={personas} configura={configura}
          nombreUnidad={nombreUnidad} nombrePersona={nombrePersona} />
      )}
    </div>
    </>
  );
}

// ---------------------------------------------------------------------------
// Centros de costo
// ---------------------------------------------------------------------------
function TablaCentros({ centros, nombreUnidad, nombrePersona, editar }: {
  centros: Centro[]; nombreUnidad: (id: string | null) => string | null;
  nombrePersona: (id: string | null) => string | null; editar?: (c: Centro) => React.ReactNode;
}) {
  return (
    <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-centros">
      <div className="teso-tabla-cabeza">
        <div>
          <h2 id="titulo-centros">Centros de costo</h2>
          <p className="ayuda">Todo gasto o ingreso lleva centro. Un centro con movimientos no se borra: se desactiva.</p>
        </div>
        {centros.some((c) => !c.responsable_id) && <span className="teso-aviso-chip">Responsables por confirmar en E0</span>}
      </div>
      <div className="tabla-desplazable">
        <table className="tabla-tarjetas teso-tabla">
          <thead><tr><th>Código</th><th>Centro</th><th>Planta</th><th>Responsable</th><th>Estado</th>{editar && <th><span className="sr-only">Editar</span></th>}</tr></thead>
          <tbody>
            {centros.map((c) => {
              return (
                <tr key={c.id} className={c.activo ? undefined : 'teso-inactiva'}>
                  <td><strong className="teso-codigo">{c.codigo}</strong></td>
                  <td data-etiqueta="Centro">{c.nombre}</td>
                  <td data-etiqueta="Planta">{nombreUnidad(c.unidad_id) ?? 'General'}</td>
                  <td data-etiqueta="Responsable" className={c.responsable_id ? undefined : 'ayuda'}>{nombrePersona(c.responsable_id) ?? 'Falta'}</td>
                  <td><span className={`teso-estado${c.activo ? '' : ' inactivo'}`}>{c.activo ? 'Activo' : 'Inactivo'}</span></td>
                  {editar && <td>{editar(c)}</td>}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// Cuentas y cajas
// ---------------------------------------------------------------------------
function CamposCuenta({ c, clase, unidades, personas }: { c?: Cuenta; clase: 'banco' | 'caja'; unidades: Unidad[]; personas: Persona[] }) {
  return (
    <>
      <label>{clase === 'caja' ? 'Nombre de la caja' : 'Banco'}
        <input name="nombre" required maxLength={80} defaultValue={c?.banco} placeholder={clase === 'caja' ? 'Ej. Caja Monteagudo' : 'Ej. Banco Fortaleza S.A.'} /></label>
      <label>Moneda<select name="moneda" defaultValue={c?.moneda ?? (clase === 'caja' ? 'BOB' : 'USD')}><option value="BOB">Bolivianos (Bs)</option><option value="USD">Dólares (USD)</option></select></label>
      {clase === 'banco' ? (
        <>
          <label>4 últimos dígitos<input name="ultimos4" required inputMode="numeric" maxLength={30} defaultValue={c?.ultimos4 ?? ''} placeholder="1831" />
            <span className="ayuda-campo">Si pega el número completo, se guardan solo los 4 últimos.</span></label>
          <label>Tipo<select name="tipo" defaultValue={c?.tipo ?? 'corriente'}><option value="corriente">Cuenta corriente</option><option value="ahorro">Caja de ahorro</option></select></label>
          <label>Titular<input name="titular" maxLength={120} defaultValue={c?.titular ?? ''} /></label>
          <label>Uso<select name="uso" defaultValue={c?.uso ?? 'cobros'}>
            {['cobros', 'pagos', 'cobros_pagos', 'otro'].map((u) => <option key={u} value={u}>{USO_CUENTA[u]}</option>)}</select></label>
        </>
      ) : (
        <label>Fondo fijo (Bs)<input name="fondo_fijo" inputMode="decimal" defaultValue={c?.fondo_fijo ?? ''} placeholder="Ej. 8.000" /></label>
      )}
      <label>Planta<select name="unidad_id" defaultValue={c?.unidad_id ?? ''}><option value="">General</option>
        {unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
      <label>Responsable<select name="custodio_id" defaultValue={c?.custodio_id ?? ''}><option value="">Sin responsable</option>
        {personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
      {c && <label>Estado<select name="activa" defaultValue={c.activa ? 'on' : 'off'}><option value="on">Activa</option><option value="off">Inactiva (se conserva el historial)</option></select></label>}
    </>
  );
}

function VistaCuentas({ fechaCorte, cuentas, saldos, unidades, personas, tc, yo, configura, nombreUnidad, nombrePersona }: {
  fechaCorte: string | null; cuentas: Cuenta[]; saldos: Saldo[]; unidades: Unidad[]; personas: Persona[];
  tc: number | null; yo: string | null; configura: boolean;
  nombreUnidad: (id: string | null) => string | null; nombrePersona: (id: string | null) => string | null;
}) {
  const activas = cuentas.filter((c) => c.activa);
  const saldoDe = (id: string) => saldos.find((s) => s.cuenta_id === id) ?? null;
  const totales = totalesPorMoneda(activas.map((c) => ({ moneda: c.moneda, clase: c.clase, saldo: saldoDe(c.id)?.monto ?? null })));
  const conSaldo = activas.filter((c) => saldoDe(c.id)).length;
  const enBs = totalEnBs(totales, tc);

  const fila = (c: Cuenta) => {
    const s = saldoDe(c.id);
    const otro = s && s.cargado_por !== yo;
    return (
      <tr key={c.id} className={c.activa ? (s ? undefined : 'teso-falta') : 'teso-inactiva'}>
        <td>
          <div className="teso-cuenta">
            <span className={`teso-sello chico ${c.clase === 'caja' ? 'tono-2' : c.moneda === 'USD' ? 'tono-0' : 'tono-1'}`} aria-hidden="true">{INICIALES_BANCO(c.banco)}</span>
            <span><strong>{c.banco} · {MONEDA_CORTA[c.moneda]}</strong>
              <small>{c.clase === 'caja' ? (c.fondo_fijo ? `Fondo fijo ${monto(c.fondo_fijo, 'BOB')}` : 'Fondo fijo por definir') : `${TIPO_CUENTA[c.tipo] ?? c.tipo} · •••• ${c.ultimos4}`}{nombreUnidad(c.unidad_id) ? ` · ${nombreUnidad(c.unidad_id)}` : ''}</small></span>
          </div>
        </td>
        <td data-etiqueta="Uso">{textoDe(USO_CUENTA, c.uso)}</td>
        <td data-etiqueta="Responsable" className={c.custodio_id ? undefined : 'ayuda'}>{nombrePersona(c.custodio_id) ?? 'Sin responsable'}</td>
        <td className="num" data-etiqueta={`Saldo inicial ${fechaCorta(fechaCorte)}`}>{s ? monto(s.monto, c.moneda) : <span className="ayuda">Falta</span>}</td>
        <td data-etiqueta="Estado">
          {!c.activa ? <span className="teso-estado inactivo">Inactiva</span>
            : !s ? <span className="teso-estado falta">Cargar saldo inicial</span>
              : s.revisado_por ? <span className="teso-estado">Revisado</span>
                : <span className="teso-estado espera">Por revisar</span>}
        </td>
        <td className="teso-acciones">
            <details className="teso-editar">
              <summary>{s ? 'Saldo y datos' : 'Cargar saldo'}</summary>
              {s && <p className="ayuda">Soporte: {s.soporte}. Cargó {nombrePersona(s.cargado_por) ?? 'otra persona'}{s.revisado_por ? `; revisó ${nombrePersona(s.revisado_por) ?? 'otra persona'}` : ''}.</p>}
              {s && !s.revisado_por && otro && (
                <FormularioAccion accion={revisarSaldoApertura.bind(null, s.id)} boton="Lo revisé contra el soporte" claseBoton="boton secundario" clase="teso-form"
                  confirmar={`Se marcará como revisado el saldo ${monto(s.monto, c.moneda)}. ¿Coincide con el soporte?`}>
                  <span />
                </FormularioAccion>
              )}
              {(!s || !s.revisado_por || configura) && (
                <FormularioAccion accion={cargarSaldoApertura.bind(null, c.id)} boton={s ? 'Corregir saldo' : 'Guardar saldo inicial'} clase="teso-form">
                  <label>Saldo al {fechaCorta(fechaCorte)} ({MONEDA_CORTA[c.moneda]})<input name="monto" required inputMode="decimal" defaultValue={s ? String(s.monto) : ''} /></label>
                  <label>Soporte<input name="soporte" required maxLength={300} defaultValue={s?.soporte ?? ''} placeholder={c.clase === 'caja' ? 'Arqueo del 31-dic por billete' : 'Extracto al 31-dic'} /></label>
                  {s && <label>Motivo del cambio<input name="motivo" required minLength={10} maxLength={300} /></label>}
                </FormularioAccion>
              )}
              <FormularioAccion accion={guardarCuentaDinero.bind(null, c.id)} boton="Guardar datos" claseBoton="boton secundario" clase="teso-form">
                <input type="hidden" name="clase" value={c.clase} />
                <CamposCuenta c={c} clase={c.clase} unidades={unidades} personas={personas} />
              </FormularioAccion>
            </details>
        </td>
      </tr>
    );
  };
  const bancos = cuentas.filter((c) => c.clase === 'banco');
  const cajas = cuentas.filter((c) => c.clase === 'caja');

  return (
      <>
          <div className="teso-aviso" role="note">
            <p>{fechaCorte
              ? `Saldos iniciales al cierre del ${fechaCorta(fechaCorte)}, tomados de la plantilla E0. Un saldo que falta se muestra como «Falta», nunca como cero. Los movimientos del año se registran en el Libro.`
              : 'Todavía no hay fecha de corte. La anota administración o gerencia antes de cargar saldos.'}</p>
            <strong>{conSaldo} de {activas.length} con saldo inicial</strong>
          </div>
          {configura && (
            <details className="teso-editar">
              <summary>Cambiar la fecha de corte</summary>
              <FormularioAccion accion={guardarFechaCorte} boton="Guardar fecha de corte" clase="teso-form teso-form-linea">
                <label>Fecha de corte<input type="date" name="fecha_corte" required defaultValue={fechaCorte ?? ''} />
                  <span className="ayuda-campo">Los saldos iniciales son al cierre de este día. No cambia si ya hay saldos cargados.</span></label>
              </FormularioAccion>
            </details>
          )}
          <div className="franja-cifras teso-cifras">
            {totales.map((t, i) => (
              <div key={t.moneda} className={i === 0 ? 'destacada' : undefined}>
                <span>Saldo inicial · {MONEDA_CORTA[t.moneda]}</span>
                <strong>{monto(t.total, t.moneda)}</strong>
                <small>{textoCuentas(t.bancos, t.cajas)}{t.faltan ? ` · ${t.faltan} sin saldo` : ''}</small>
              </div>
            ))}
            {totales.length > 1 && (
              <div>
                <span>Todo en Bs al T/C del día</span>
                <strong>{enBs === null ? 'Sin tipo de cambio' : monto(enBs, 'BOB')}</strong>
                <small>{tc ? `T/C ${tc.toLocaleString('es-BO')} · solo referencia` : 'Cárguelo en Tipo de cambio'}</small>
              </div>
            )}
          </div>
          <section className="tarjeta teso-tabla-tarjeta">
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas teso-tabla">
                <thead><tr><th>Cuenta o caja</th><th>Uso</th><th>Responsable</th><th className="num">Saldo inicial {fechaCorta(fechaCorte)}</th><th>Estado</th><th><span className="sr-only">Acciones</span></th></tr></thead>
                <tbody>
                  <tr className="teso-grupo"><td colSpan={6}>Bancos</td></tr>
                  {bancos.length ? bancos.map(fila) : <tr><td colSpan={6} className="ayuda">Sin cuentas bancarias.</td></tr>}
                  <tr className="teso-grupo"><td colSpan={6}>Cajas de efectivo <span className="ayuda">· fondo fijo, tope por gasto Bs 1.000, rendición semanal</span></td></tr>
                  {cajas.length ? cajas.map(fila) : <tr><td colSpan={6} className="ayuda">Sin cajas.</td></tr>}
                </tbody>
              </table>
            </div>
          </section>
          <div className="teso-nuevas">
            <details className="tarjeta teso-editar">
              <summary>+ Nueva cuenta bancaria</summary>
              <FormularioAccion accion={guardarCuentaDinero.bind(null, null)} boton="Agregar cuenta" clase="teso-form">
                <input type="hidden" name="clase" value="banco" />
                <CamposCuenta clase="banco" unidades={unidades} personas={personas} />
              </FormularioAccion>
            </details>
            <details className="tarjeta teso-editar">
              <summary>+ Nueva caja</summary>
              <FormularioAccion accion={guardarCuentaDinero.bind(null, null)} boton="Agregar caja" clase="teso-form">
                <input type="hidden" name="clase" value="caja" />
                <CamposCuenta clase="caja" unidades={unidades} personas={personas} />
              </FormularioAccion>
            </details>
          </div>
          <p className="ayuda">El saldo inicial lo carga tesorería con su soporte y lo revisa otra persona. Una vez revisado, solo administración o gerencia lo corrigen, con motivo; la versión anterior se conserva. Cobranzas sigue ofreciendo solo los bancos.</p>
      </>
  );
}

// ---------------------------------------------------------------------------
// Terceros
// ---------------------------------------------------------------------------
function VistaTerceros({ terceros, duplicados, configura, rol, q, soloFaltan, error }: {
  terceros: Tercero[]; duplicados: Duplicado[]; configura: boolean; rol?: string; q?: string; soloFaltan: boolean; error: string | null;
}) {
  if (error) return <div className="mensaje-error">{error}</div>;
  const busca = (q ?? '').trim().toLowerCase();
  const lista = terceros.filter((t) =>
    (!rol || t.roles.includes(rol)) && (!soloFaltan || t.faltan > 0)
    && (!busca || t.nombre.toLowerCase().includes(busca) || (t.documento ?? '').toLowerCase().includes(busca)));
  const cuenta = (r: string) => terceros.filter((t) => t.roles.includes(r)).length;
  const conFaltan = terceros.filter((t) => t.faltan > 0).length;
  const enlace = (extra: Record<string, string | undefined>) => {
    const p = new URLSearchParams({ ver: 'terceros' });
    for (const [k, v] of Object.entries({ rol, q, faltan: soloFaltan ? '1' : undefined, ...extra })) if (v) p.set(k, v);
    return `/tesoreria?${p}`;
  };
  return (
    <>
      <div className="teso-filtros">
        <nav className="segmento-estado" aria-label="Rol">
          <Link href={enlace({ rol: undefined, faltan: undefined })} aria-current={!rol && !soloFaltan ? 'page' : undefined} className={!rol && !soloFaltan ? 'activo' : undefined}>Todos <small>{terceros.length}</small></Link>
          {Object.entries(ROL_TERCERO).map(([r, t]) => (
            <Link key={r} href={enlace({ rol: r, faltan: undefined })} aria-current={rol === r && !soloFaltan ? 'page' : undefined} className={rol === r && !soloFaltan ? 'activo' : undefined}>{t}s <small>{cuenta(r)}</small></Link>
          ))}
          <Link href={enlace({ rol: undefined, faltan: '1' })} aria-current={soloFaltan ? 'page' : undefined} className={`teso-filtro-falta${soloFaltan ? ' activo' : ''}`}>Faltan datos <small>{conFaltan}</small></Link>
        </nav>
        <form action="/tesoreria" className="teso-buscar">
          <input type="hidden" name="ver" value="terceros" />
          <input type="search" name="q" defaultValue={q ?? ''} placeholder="Buscar por nombre o NIT / CI" aria-label="Buscar tercero" />
        </form>
      </div>

      {duplicados.map((d) => (
        <section key={`${d.tercero_a}-${d.tercero_b}`} className="tarjeta teso-duplicado" aria-label="Posible repetido">
          <div>
            <strong>¿Es la misma persona? {d.nombre_a} / {d.nombre_b}</strong>
            <p className="ayuda">{d.motivo}. Si es la misma, se ve en un solo lugar lo que nos debe y lo que le debemos. Un nombre parecido es solo una pista: confírmelo antes de unir.</p>
          </div>
          <div className="botones">
            <FormularioAccion accion={marcarDistintos.bind(null, d.tercero_a, d.tercero_b)} boton="No es la misma" claseBoton="boton secundario" clase="teso-form-linea"><span /></FormularioAccion>
            {configura ? (
              <FormularioAccion accion={unirTerceros.bind(null, d.tercero_a, d.tercero_b)} boton="Sí, unir"
                confirmar={{ titulo: `¿Unir «${d.nombre_b}» en «${d.nombre_a}»?`, texto: 'Sus registros de catálogo pasan a una sola ficha. La ficha que sale se conserva como unida.', accion: 'Sí, unir', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                <span />
              </FormularioAccion>
            ) : <span className="ayuda">Unir lo hacen administración o gerencia.</span>}
          </div>
        </section>
      ))}

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas teso-tabla">
            <thead><tr><th>Nombre</th><th>Rol</th><th>NIT / CI / RUC</th><th>Condición tributaria</th><th>Pago habitual</th><th>Datos</th><th><span className="sr-only">Editar</span></th></tr></thead>
            <tbody>
              {lista.map((t) => (
                <tr key={t.id} className={duplicados.some((d) => d.tercero_a === t.id || d.tercero_b === t.id) ? 'teso-falta' : undefined}>
                  <td><strong>{t.nombre}</strong><span className="sub-celda">{duplicados.some((d) => d.tercero_a === t.id || d.tercero_b === t.id) ? 'Posible repetido · ver aviso arriba' : t.detalle ?? (t.pais === 'BO' || !t.pais ? 'Bolivia' : t.pais)}</span></td>
                  <td data-etiqueta="Rol"><span className="teso-chips">{t.roles.map((r) => <span key={r} className={`teso-chip rol-${r}`}>{ROL_TERCERO[r] ?? r}</span>)}</span></td>
                  <td data-etiqueta="Documento" className={t.documento ? undefined : t.documento_origen ? 'teso-rojo' : 'ayuda'}>
                    {t.documento ?? (t.documento_origen ? `${t.documento_origen} (no válido)` : 'Sin dato')}</td>
                  <td data-etiqueta="Condición" className={t.condicion_tributaria ? undefined : 'ayuda'}>{textoDe(CONDICION_TRIBUTARIA, t.condicion_tributaria)}</td>
                  <td data-etiqueta="Pago" className={t.pago_medio ? undefined : 'ayuda'}>{t.pago_medio ? `${MEDIO_PAGO[t.pago_medio]}${t.pago_moneda ? ` · ${MONEDA_CORTA[t.pago_moneda as Moneda]}` : ''}` : 'Por definir'}</td>
                  <td data-etiqueta="Datos"><span className={`teso-estado${t.faltan ? ' falta' : ''}`}>{textoFaltan(t.faltan)}</span></td>
                  <td className="teso-acciones">
                    <details className="teso-editar">
                      <summary>Completar</summary>
                      <FormularioAccion accion={guardarTercero.bind(null, t.id)} boton="Guardar" clase="teso-form">
                        <label>Tipo de persona<select name="tipo_persona" defaultValue={t.tipo_persona ?? ''}><option value="">Sin dato</option><option value="natural">Persona natural</option><option value="juridica">Empresa</option></select></label>
                        <label>País (2 letras)<input name="pais" maxLength={2} defaultValue={t.pais ?? ''} placeholder="BO" /></label>
                        <label>Tipo de documento<select name="tipo_documento" defaultValue={t.tipo_documento ?? ''}><option value="">Sin dato</option><option value="nit">NIT</option><option value="ci">CI</option><option value="ruc">RUC</option><option value="otro">Otro</option></select></label>
                        <label>Documento<input name="documento" maxLength={30} defaultValue={t.documento ?? ''} /><span className="ayuda-campo">Déjelo vacío si no lo conoce; «0» no es válido.</span></label>
                        <label>Condición tributaria<select name="condicion_tributaria" defaultValue={t.condicion_tributaria ?? ''}><Opciones valores={CONDICION_TRIBUTARIA} vacio="Por definir" /></select></label>
                        <label>Pago habitual<select name="pago_medio" defaultValue={t.pago_medio ?? ''}><Opciones valores={MEDIO_PAGO} vacio="Por definir" /></select></label>
                        <label>Moneda<select name="pago_moneda" defaultValue={t.pago_moneda ?? ''}><option value="">Por definir</option><option value="BOB">Bs</option><option value="USD">USD</option></select></label>
                        <label>Notas<input name="notas" maxLength={500} defaultValue={t.notas ?? ''} /></label>
                      </FormularioAccion>
                    </details>
                  </td>
                </tr>
              ))}
              {!lista.length && <tr><td colSpan={7} className="ayuda">Ningún tercero con ese filtro.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>
      <p className="ayuda">Un tercero es una sola ficha aunque sea cliente y transportista a la vez; lo que nos debe y lo que le debemos se verá por moneda, sin compensar solo. Las otras empresas del grupo, si nos compran o nos venden, son un tercero más. Los clientes, proveedores, transportistas y cuadrillas se siguen editando en Catálogos; aquí se completan los datos de dinero y se unen los repetidos.</p>
    </>
  );
}

// ---------------------------------------------------------------------------
// Conceptos y centros
// ---------------------------------------------------------------------------
function VistaConceptos({ conceptos, configura }: { conceptos: Concepto[]; configura: boolean }) {
  return (
    <>
      {(['ingreso', 'egreso', 'neutro'] as const).map((tipo) => (
        <section key={tipo} className="tarjeta teso-tabla-tarjeta">
          <div className="teso-tabla-cabeza"><h2>{TIPO_CONCEPTO[tipo]}s</h2><span className="ayuda">{conceptos.filter((c) => c.tipo === tipo && c.activo).length} activos</span></div>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas teso-tabla">
              <thead><tr><th>Código</th><th>Concepto</th><th>Grupo del flujo</th><th>Centro de costo</th><th>Estado</th>{configura && <th><span className="sr-only">Editar</span></th>}</tr></thead>
              <tbody>
                {conceptos.filter((c) => c.tipo === tipo).map((c) => (
                  <tr key={c.id} className={c.activo ? undefined : 'teso-inactiva'}>
                    <td><strong className="teso-codigo">{c.codigo}</strong></td>
                    <td data-etiqueta="Concepto">{c.nombre}</td>
                    <td data-etiqueta="Grupo">{GRUPO_FLUJO[c.grupo]}</td>
                    <td data-etiqueta="Centro">{c.pide_centro ? 'Obligatorio' : 'No lleva'}</td>
                    <td><span className={`teso-estado${c.activo ? '' : ' inactivo'}`}>{c.activo ? 'Activo' : 'Inactivo'}</span></td>
                    {configura && (
                      <td className="teso-acciones">
                        <details className="teso-editar">
                          <summary>Editar</summary>
                          <FormularioAccion accion={guardarConcepto.bind(null, c.id)} boton="Guardar" clase="teso-form">
                            <input type="hidden" name="tipo" value={c.tipo} />
                            <label>Nombre<input name="nombre" defaultValue={c.nombre} required maxLength={80} /></label>
                            {c.tipo !== 'neutro' && <label>Grupo<select name="grupo" defaultValue={c.grupo}><option value="operacion">Operación</option><option value="inversion">Inversión</option><option value="financiamiento">Financiamiento</option></select></label>}
                            <label>Estado<select name="activo" defaultValue={c.activo ? 'on' : 'off'}><option value="on">Activo</option><option value="off">Inactivo</option></select></label>
                          </FormularioAccion>
                        </details>
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      ))}
      {configura && (
        <details className="tarjeta teso-editar">
          <summary>+ Nuevo concepto</summary>
          <FormularioAccion accion={guardarConcepto.bind(null, null)} boton="Agregar concepto" clase="teso-form">
            <label>Nombre<input name="nombre" required maxLength={80} /></label>
            <label>Tipo<select name="tipo" defaultValue="egreso"><Opciones valores={TIPO_CONCEPTO} /></select></label>
            <label>Grupo (no aplica a neutros)<select name="grupo" defaultValue="operacion"><option value="operacion">Operación</option><option value="inversion">Inversión</option><option value="financiamiento">Financiamiento</option></select></label>
          </FormularioAccion>
        </details>
      )}
      <p className="ayuda">Los neutros (transferencias propias, compra de dólares, fondos en tránsito) no son ingreso ni gasto y no llevan centro. El tipo de un concepto no cambia: se desactiva y se crea otro. Los cambian administración o gerencia.</p>
    </>
  );
}

function VistaCentros({ centros, unidades, personas, configura, nombreUnidad, nombrePersona }: {
  centros: Centro[]; unidades: Unidad[]; personas: Persona[]; configura: boolean;
  nombreUnidad: (id: string | null) => string | null; nombrePersona: (id: string | null) => string | null;
}) {
  const campos = (c?: Centro) => (
    <>
      <label>Código<input name="codigo" required maxLength={8} defaultValue={c?.codigo ?? ''} placeholder="YAC-003" /></label>
      <label>Nombre<input name="nombre" required maxLength={60} defaultValue={c?.nombre ?? ''} /></label>
      <label>Planta<select name="unidad_id" defaultValue={c?.unidad_id ?? ''}><option value="">General</option>
        {unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
      <label>Responsable<select name="responsable_id" defaultValue={c?.responsable_id ?? ''}><option value="">Falta</option>
        {personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
      {c && <label>Estado<select name="activo" defaultValue={c.activo ? 'on' : 'off'}><option value="on">Activo</option><option value="off">Inactivo</option></select></label>}
    </>
  );
  return (
    <>
      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-plantas">
        <div className="teso-tabla-cabeza">
          <div>
            <h2 id="titulo-plantas">Plantas</h2>
            <p className="ayuda">Ordenan los centros de costo, las cajas y las cuentas. Un centro sin planta es general.</p>
          </div>
        </div>
        <div className="teso-chips">
          {unidades.map((u) => <span key={u.id} className="teso-chip">{u.nombre}{u.activa ? '' : ' (inactiva)'}</span>)}
        </div>
        {configura && (
          <FormularioAccion accion={guardarUnidad} boton="Agregar planta" clase="teso-form teso-form-linea">
            <label>Nueva planta<input name="nombre" required maxLength={60} placeholder="Ej. Planta Santa Cruz" /></label>
          </FormularioAccion>
        )}
      </section>
      <TablaCentros centros={centros} nombreUnidad={nombreUnidad} nombrePersona={nombrePersona}
        editar={configura ? (c) => (
          <details className="teso-editar">
            <summary>Editar</summary>
            <FormularioAccion accion={guardarCentro.bind(null, c.id)} boton="Guardar" clase="teso-form">{campos(c)}</FormularioAccion>
          </details>
        ) : undefined} />
      {configura && (
        <details className="tarjeta teso-editar">
          <summary>+ Nuevo centro de costo</summary>
          <FormularioAccion accion={guardarCentro.bind(null, null)} boton="Agregar centro" clase="teso-form">{campos()}</FormularioAccion>
        </details>
      )}
      <p className="ayuda">Los centros los agregan o cambian administración o gerencia; cada cambio queda en la bitácora.</p>
    </>
  );
}
