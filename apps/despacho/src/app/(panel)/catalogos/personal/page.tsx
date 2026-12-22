import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import { Req } from '@/componentes/Obligatorio';
import { guardarCostoHora, guardarEquipoTurno, guardarTrabajador } from './acciones';

export const dynamic = 'force-dynamic';

/** Jefe de turno · J1: catálogo Personal (trabajadores), equipos de turno y costo por hora por categoría. */
const CATEGORIA: Record<string, string> = { jefe_turno: 'Jefe de turno', operario: 'Operario', supervisor: 'Supervisor', otro: 'Otro' };
const AREA: Record<string, string> = { planta: 'Planta', almacen: 'Almacén', oficina: 'Oficina', otro: 'Otro' };
const CONTRATO: Record<string, string> = { planta: 'De planta', eventual: 'Eventual' };
const SECCIONES = [['trabajadores', 'Trabajadores'], ['equipos', 'Equipos de turno'], ['costo', 'Costo por hora']] as const;
type Seccion = (typeof SECCIONES)[number][0];

interface Trabajador {
  id: string; nombre: string; documento: string | null; telefono: string | null; area: string; linea_id: string | null;
  puesto: string | null; categoria: string; contrato: string; fecha_ingreso: string | null; activo: boolean;
  usuario_id: string | null; jefe_turno_id: string | null; tercero_id: string | null; notas: string | null;
}
interface Equipo { id: string; linea_id: string; nombre: string; jefe_id: string; activo: boolean }
interface Costo { id: string; categoria: string; vigente_desde: string; costo_mensual: number; horas_mes: number; costo_hora: number; nota: string | null }

const fecha = (d: string | null) => (d ? d.split('-').reverse().join('/') : '—');
const bs = (n: number) => `Bs ${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

function Estado({ activo }: { activo: boolean }) {
  return <span className={`etiqueta ${activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{activo ? 'Activo' : 'De baja'}</span>;
}

export default async function PaginaPersonal({ searchParams }: { searchParams: Promise<{ seccion?: string; editar?: string; guardado?: string; linea?: string }> }) {
  const sp = await searchParams;
  const seccion: Seccion = SECCIONES.some(([k]) => k === sp.seccion) ? (sp.seccion as Seccion) : 'trabajadores';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const edita = permisos.editaPlanta;
  const veCosto = permisos.veCostoPlanta;

  const [trab, equ, integ, lin, jef, usu, cos] = await Promise.all([
    supabase.from('trabajadores').select('id, nombre, documento, telefono, area, linea_id, puesto, categoria, contrato, fecha_ingreso, activo, usuario_id, jefe_turno_id, tercero_id, notas')
      .order('activo', { ascending: false }).order('nombre'),
    supabase.from('equipos_turno').select('id, linea_id, nombre, jefe_id, activo').order('activo', { ascending: false }).order('nombre'),
    supabase.from('equipos_turno_integrantes').select('equipo_id, trabajador_id'),
    supabase.from('lineas_planta').select('id, nombre, activo').order('orden'),
    supabase.from('jefes_turno').select('id, nombre, activo').order('nombre'),
    supabase.from('usuarios').select('id, nombre, perfiles, activo').order('nombre'),
    veCosto ? supabase.from('costos_hora_categoria').select('id, categoria, vigente_desde, costo_mensual, horas_mes, costo_hora, nota').order('vigente_desde', { ascending: false })
      : Promise.resolve({ data: [], error: null }),
  ]);
  const sinMigracion = !!trab.error;
  const trabajadores = (trab.data ?? []) as Trabajador[];
  const equipos = (equ.data ?? []) as Equipo[];
  const integrantes = (integ.data ?? []) as { equipo_id: string; trabajador_id: string }[];
  const lineas = (lin.data ?? []) as { id: string; nombre: string; activo: boolean }[];
  const jefesPin = (jef.data ?? []) as { id: string; nombre: string; activo: boolean }[];
  const usuarios = (usu.data ?? []) as { id: string; nombre: string | null; perfiles: string[] | null; activo: boolean }[];
  const costos = ((cos.data ?? []) as Costo[]).map((c) => ({ ...c, costo_mensual: Number(c.costo_mensual), horas_mes: Number(c.horas_mes), costo_hora: Number(c.costo_hora) }));

  const nombreLinea = new Map(lineas.map((l) => [l.id, l.nombre]));
  const porId = new Map(trabajadores.map((t) => [t.id, t]));
  const equipoDe = new Map(integrantes.map((i) => [i.trabajador_id, i.equipo_id]));
  const jefeDeEquipo = new Map(equipos.filter((e) => e.activo).map((e) => [e.jefe_id, e.id]));
  const nombreEquipo = new Map(equipos.map((e) => [e.id, e.nombre]));
  const url = (s: Seccion, extra = '') => `/catalogos/personal${s === 'trabajadores' ? (extra ? `?${extra}` : '') : `?seccion=${s}${extra ? `&${extra}` : ''}`}`;
  const filtroLinea = lineas.some((l) => l.id === sp.linea) ? sp.linea! : null;

  // ---- Cifras de arriba ----
  const activos = trabajadores.filter((t) => t.activo);
  const jefesActivos = activos.filter((t) => t.categoria === 'jefe_turno');
  const sinEquipo = activos.filter((t) => t.area === 'planta' && t.categoria !== 'supervisor' && !equipoDe.has(t.id) && !jefeDeEquipo.has(t.id));
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const vigente = (cat: string) => costos.find((c) => c.categoria === cat && c.vigente_desde <= hoy);
  const cifras = [
    { titulo: 'Personal activo', valor: String(activos.length), detalle: `${jefesActivos.length} ${jefesActivos.length === 1 ? 'jefe de turno' : 'jefes de turno'}`, destacada: true },
    { titulo: 'Equipos de turno', valor: String(equipos.filter((e) => e.activo).length), detalle: lineas.filter((l) => l.activo).map((l) => `${l.nombre}: ${equipos.filter((e) => e.activo && e.linea_id === l.id).length}`).join(' · ') || 'sin líneas' },
    { titulo: 'De planta sin equipo', valor: String(sinEquipo.length), detalle: sinEquipo.length ? 'asígnelos en Equipos de turno' : 'todos tienen equipo' },
    ...(veCosto ? [{ titulo: 'Costo por hora vigente', valor: vigente('operario') ? bs(vigente('operario')!.costo_hora) : '—', detalle: vigente('jefe_turno') ? `operario · jefe ${bs(vigente('jefe_turno')!.costo_hora)}` : 'operario · falta el del jefe' }] : []),
  ];

  const editandoT = edita && seccion === 'trabajadores' ? trabajadores.find((t) => t.id === sp.editar) : undefined;
  const editandoE = edita && seccion === 'equipos' ? equipos.find((e) => e.id === sp.editar) : undefined;

  /** Campos del trabajador (los mismos para agregar y editar). */
  const camposTrabajador = (t?: Trabajador) => (<>
    <label>Nombre completo <Req /><input name="nombre" required maxLength={120} placeholder="Ej. Marco Flores Quispe" defaultValue={t?.nombre} autoComplete="off" /></label>
    <label>Carnet de identidad<input name="documento" maxLength={20} placeholder="Ej. 5.290.001 LP" defaultValue={t?.documento ?? ''} autoComplete="off" /></label>
    <label>Teléfono<input name="telefono" maxLength={20} inputMode="tel" placeholder="Ej. 70012345" defaultValue={t?.telefono ?? ''} /></label>
    <label>Área
      <select name="area" defaultValue={t?.area ?? 'planta'}>{Object.entries(AREA).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select>
    </label>
    <label>Línea habitual
      <select name="linea_id" defaultValue={t?.linea_id ?? ''}>
        <option value="">— Sin línea —</option>
        {lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
      </select>
      <small className="ayuda-campo">Obligatoria para un jefe de turno.</small>
    </label>
    <label>Puesto<input name="puesto" maxLength={60} placeholder="Ej. Operador de envasado" defaultValue={t?.puesto ?? ''} /></label>
    <label>Categoría (para el costo) <Req />
      <select name="categoria" required defaultValue={t?.categoria ?? 'operario'}>{Object.entries(CATEGORIA).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select>
      <small className="ayuda-campo">El jefe de turno también es operador: cuenta en las horas-hombre con su propio costo.</small>
    </label>
    <label>Contrato
      <select name="contrato" defaultValue={t?.contrato ?? 'planta'}>{Object.entries(CONTRATO).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select>
    </label>
    <label>Fecha de ingreso<input name="fecha_ingreso" type="date" max={hoy} defaultValue={t?.fecha_ingreso ?? ''} /></label>
    <label>Usuario del panel
      <select name="usuario_id" defaultValue={t?.usuario_id ?? ''}>
        <option value="">— Sin usuario (los operadores no lo necesitan) —</option>
        {usuarios.filter((u) => u.activo || u.id === t?.usuario_id).map((u) => (
          <option key={u.id} value={u.id}>{u.nombre ?? 'Sin nombre'}{u.perfiles?.includes('planta') ? ' · jefe de turno (planta)' : ''}</option>
        ))}
      </select>
      <small className="ayuda-campo">Para el jefe de turno: su cuenta con el perfil «Jefe de turno (planta)» (se crea en Usuarios).</small>
    </label>
    <label>PIN de jefe de turno
      <select name="jefe_turno_id" defaultValue={t?.jefe_turno_id ?? ''}>
        <option value="">— Sin PIN —</option>
        {jefesPin.filter((j) => j.activo || j.id === t?.jefe_turno_id).map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}
      </select>
      <small className="ayuda-campo">El PIN con el que firma abrir y cerrar el turno (se crea en Catálogos → Jefes de turno).</small>
    </label>
    <label className="campo-ancho">Notas<input name="notas" maxLength={300} defaultValue={t?.notas ?? ''} /></label>
    {t && <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={t.activo} /> Activo (si se da de baja, sale de su equipo de turno)</label>}
  </>);

  /** Campos del equipo de turno. */
  const camposEquipo = (e?: Equipo) => {
    const linea = e?.linea_id ?? filtroLinea ?? lineas.find((l) => l.activo)?.id ?? '';
    const suyos = new Set(integrantes.filter((i) => i.equipo_id === e?.id).map((i) => i.trabajador_id));
    // Operadores que se pueden marcar: activos, no jefes de otro equipo activo y sin otro equipo.
    const elegibles = activos.filter((t) => t.categoria !== 'jefe_turno' && (suyos.has(t.id) || !equipoDe.has(t.id)));
    const ordenados = [...elegibles].sort((a, b) => Number(b.linea_id === linea) - Number(a.linea_id === linea) || a.nombre.localeCompare(b.nombre));
    return (<>
      <label>Nombre del equipo <Req /><input name="nombre" required maxLength={40} placeholder="Ej. Equipo A" defaultValue={e?.nombre} autoComplete="off" />
        <small className="ayuda-campo">El equipo rota de horario (mañana, tarde, noche); el nombre permite comparar equipos.</small></label>
      <label>Línea <Req />
        <select name="linea_id" required defaultValue={linea}>{lineas.filter((l) => l.activo || l.id === linea).map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select>
      </label>
      <label className="campo-ancho">Jefe de turno <Req />
        <select name="jefe_id" required defaultValue={e?.jefe_id ?? ''}>
          <option value="">— Elija el jefe —</option>
          {jefesActivos.filter((t) => t.id === e?.jefe_id || !jefeDeEquipo.has(t.id)).map((t) => (
            <option key={t.id} value={t.id}>{t.nombre} · {nombreLinea.get(t.linea_id ?? '') ?? 'sin línea'}</option>
          ))}
        </select>
        <small className="ayuda-campo">Debe ser de la misma línea. Un jefe tiene un solo equipo activo.</small>
      </label>
      <fieldset className="campo-ancho">
        <legend>Operadores del equipo</legend>
        {ordenados.length === 0 ? <p className="ayuda">No hay operadores libres: agréguelos en Trabajadores o quítelos de otro equipo.</p> : ordenados.map((t) => (
          <label key={t.id} className="casilla">
            <input type="checkbox" name="integrantes" value={t.id} defaultChecked={suyos.has(t.id)} /> {t.nombre}
            <small className="ayuda-campo"> {CATEGORIA[t.categoria]}{t.linea_id ? ` · ${nombreLinea.get(t.linea_id) ?? ''}` : ''}</small>
          </label>
        ))}
        <small className="ayuda-campo">Soya para leche: jefe + 3 operadores. Harina integral: jefe + 1, o solo el jefe.</small>
      </fieldset>
      {e && <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={e.activo} /> Activo (si se da de baja, sus operadores quedan libres)</label>}
    </>);
  };

  const enlace = (s: Seccion, id: string, nombre: string) => edita && (
    <Link href={url(s, `editar=${id}#personal-form`)} className="boton secundario boton-chico" aria-label={`Editar ${nombre}`}>Editar</Link>
  );

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa="personal"
        titulo="Personal"
        descripcion="El personal de la empresa, los equipos de turno de cada línea y el costo por hora de cada categoría. Base para las horas-hombre por tonelada."
      />

      {sinMigracion ? (
        <div className="mensaje-error">{mensajeLectura('esta información', trab.error)}</div>
      ) : !edita && !veCosto ? (
        <div className="mensaje-error">El personal lo ven administración, gerencia y producción.</div>
      ) : (
        <>
          {sp.guardado && !editandoT && !editandoE && <div role="status" className="mensaje-ok">Cambios guardados.</div>}

          <div className="franja-cifras">
            {cifras.map((c) => (
              <div key={c.titulo} className={c.destacada ? 'destacada' : undefined}>
                <span>{c.titulo}</span>
                <strong>{c.valor}</strong>
                <small>{c.detalle}</small>
              </div>
            ))}
          </div>

          <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
            <div className="cabeza-tarjeta-catalogo">
              <div>
                <h2>{SECCIONES.find(([k]) => k === seccion)![1]}</h2>
                <p className="ayuda">
                  {seccion === 'trabajadores' ? 'Sin sueldos: el costo va por categoría. Los operadores no necesitan usuario; el jefe de turno sí, con su PIN.'
                    : seccion === 'equipos' ? 'Cada jefe trabaja siempre con los mismos operadores. Al abrir el turno, el equipo aparece ya cargado.'
                      : 'Costo mensual de la categoría (sueldo, aportes, aguinaldo, indemnización y beneficios) ÷ horas del mes. Un costo nuevo no cambia los meses anteriores.'}
                </p>
              </div>
              <nav className="segmento-estado" aria-label="Secciones de Personal">
                {SECCIONES.filter(([k]) => k !== 'costo' || veCosto).map(([k, nombre]) => (
                  <Link key={k} href={url(k)} className={seccion === k ? 'activo' : undefined} aria-current={seccion === k ? 'true' : undefined}>{nombre}</Link>
                ))}
              </nav>
            </div>

            {seccion === 'trabajadores' && (<>
              {editandoT ? (
                <div className="edicion panel-edicion" id="personal-form">
                  <h2>Editar trabajador · {editandoT.nombre}</h2>
                  <FormularioCatalogo key={editandoT.id} accion={guardarTrabajador.bind(null, editandoT.id)} boton="Guardar cambios" cancelar={url('trabajadores')}>
                    {camposTrabajador(editandoT)}
                  </FormularioCatalogo>
                </div>
              ) : edita && (
                <details className="agregar panel-nuevo" id="personal-form" open={trabajadores.length === 0}>
                  <summary>
                    <span className="si-cerrado">+ Agregar trabajador</span>
                    <span className="si-abierto"><strong>Nuevo trabajador</strong><span>Los datos se pueden corregir después.</span></span>
                  </summary>
                  <FormularioCatalogo accion={guardarTrabajador.bind(null, null)} boton="Agregar">{camposTrabajador()}</FormularioCatalogo>
                </details>
              )}
              {trabajadores.length === 0 ? (
                <p className="vacio-catalogo">Todavía no hay personal. Empiece por los jefes de turno y sus operadores de Soya para leche.</p>
              ) : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas">
                  <thead><tr><th>Trabajador</th><th>Línea</th><th>Categoría</th><th>Equipo</th><th>Acceso</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                  <tbody>{trabajadores.map((t) => {
                    const eq = jefeDeEquipo.get(t.id) ?? equipoDe.get(t.id);
                    return (
                      <tr key={t.id} className={[t.activo ? '' : 'inactivo', t.id === editandoT?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                        <td><strong>{t.nombre}</strong>
                          <div className="ayuda-campo">{[t.documento && `CI ${t.documento}`, t.puesto, t.telefono].filter(Boolean).join(' · ') || AREA[t.area]}</div></td>
                        <td data-etiqueta="Línea">{t.linea_id ? nombreLinea.get(t.linea_id) ?? '—' : '—'}</td>
                        <td data-etiqueta="Categoría">{CATEGORIA[t.categoria] ?? t.categoria}<div className="ayuda-campo">{CONTRATO[t.contrato]}{t.fecha_ingreso ? ` · desde ${fecha(t.fecha_ingreso)}` : ''}</div></td>
                        <td data-etiqueta="Equipo">{eq ? `${nombreEquipo.get(eq)}${jefeDeEquipo.has(t.id) ? ' (jefe)' : ''}` : t.activo && t.area === 'planta' && t.categoria !== 'supervisor' ? <span className="rojo-texto">Sin equipo</span> : '—'}</td>
                        <td data-etiqueta="Acceso">{t.categoria === 'jefe_turno'
                          ? [t.usuario_id ? 'Usuario' : null, t.jefe_turno_id ? 'PIN' : null].filter(Boolean).join(' + ') || <span className="rojo-texto">Falta usuario y PIN</span>
                          : t.usuario_id ? 'Usuario' : '—'}
                          {t.tercero_id && <div className="ayuda-campo">Con ficha de pago</div>}</td>
                        <td data-etiqueta="Estado"><Estado activo={t.activo} /></td>
                        {edita && <td className="acciones-tarifa">{enlace('trabajadores', t.id, t.nombre)}</td>}
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </>)}

            {seccion === 'equipos' && (<>
              {editandoE ? (
                <div className="edicion panel-edicion" id="personal-form">
                  <h2>Editar equipo · {editandoE.nombre}</h2>
                  <FormularioCatalogo key={editandoE.id} accion={guardarEquipoTurno.bind(null, editandoE.id)} boton="Guardar cambios" cancelar={url('equipos')}>
                    {camposEquipo(editandoE)}
                  </FormularioCatalogo>
                </div>
              ) : edita && (
                <details className="agregar panel-nuevo" id="personal-form" open={equipos.length === 0 && jefesActivos.length > 0}>
                  <summary>
                    <span className="si-cerrado">+ Agregar equipo de turno</span>
                    <span className="si-abierto"><strong>Nuevo equipo de turno</strong><span>Primero cargue al jefe y a los operadores en Trabajadores.</span></span>
                  </summary>
                  <FormularioCatalogo accion={guardarEquipoTurno.bind(null, null)} boton="Agregar">{camposEquipo()}</FormularioCatalogo>
                </details>
              )}
              {equipos.length === 0 ? (
                <p className="vacio-catalogo">Todavía no hay equipos. Ejemplo: Soya Equipo A, B y C, cada uno con su jefe y 3 operadores.</p>
              ) : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas">
                  <thead><tr><th>Equipo</th><th>Línea</th><th>Jefe de turno</th><th>Operadores</th><th>Personas</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                  <tbody>{equipos.map((e) => {
                    const ops = integrantes.filter((i) => i.equipo_id === e.id).map((i) => porId.get(i.trabajador_id)?.nombre ?? '—').sort();
                    return (
                      <tr key={e.id} className={[e.activo ? '' : 'inactivo', e.id === editandoE?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                        <td><strong>{e.nombre}</strong></td>
                        <td data-etiqueta="Línea">{nombreLinea.get(e.linea_id) ?? '—'}</td>
                        <td data-etiqueta="Jefe de turno">{porId.get(e.jefe_id)?.nombre ?? '—'}</td>
                        <td data-etiqueta="Operadores">{ops.length ? ops.join(', ') : 'Solo el jefe'}</td>
                        <td data-etiqueta="Personas">{e.activo ? `${ops.length + 1} · ${(ops.length + 1) * 8} HH en 8 h` : '—'}</td>
                        <td data-etiqueta="Estado"><Estado activo={e.activo} /></td>
                        {edita && <td className="acciones-tarifa">{enlace('equipos', e.id, e.nombre)}</td>}
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </>)}

            {seccion === 'costo' && veCosto && (<>
              <details className="agregar panel-nuevo" id="personal-form" open={costos.length === 0}>
                <summary>
                  <span className="si-cerrado">+ Cargar costo de una categoría</span>
                  <span className="si-abierto"><strong>Costo de una categoría</strong><span>Misma categoría y fecha: corrige. Otra fecha: guarda el historial.</span></span>
                </summary>
                <FormularioCatalogo accion={guardarCostoHora} boton="Guardar costo">
                  <label>Categoría <Req />
                    <select name="categoria" required defaultValue="operario">{Object.entries(CATEGORIA).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select>
                  </label>
                  <label>Vale desde <Req /><input name="vigente_desde" type="date" required defaultValue={`${hoy.slice(0, 7)}-01`} /></label>
                  <label>Costo mensual (Bs) <Req /><input name="costo_mensual" inputMode="decimal" required placeholder="Ej. 4.800" />
                    <small className="ayuda-campo">Por persona: sueldo + aportes patronales + aguinaldo, indemnización y beneficios (proporción mensual).</small></label>
                  <label>Horas trabajadas al mes <Req /><input name="horas_mes" inputMode="decimal" required defaultValue="240" />
                    <small className="ayuda-campo">Ej. 30 días × 8 h = 240. Costo por hora = costo mensual ÷ horas.</small></label>
                  <label className="campo-ancho">Nota<input name="nota" maxLength={200} placeholder="Ej. Incremento salarial 2027" /></label>
                </FormularioCatalogo>
              </details>
              {costos.length === 0 ? (
                <p className="vacio-catalogo">Todavía no hay costos. Cargue al menos el de Operario y el de Jefe de turno.</p>
              ) : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas">
                  <thead><tr><th>Categoría</th><th>Vale desde</th><th>Costo mensual</th><th>Horas al mes</th><th>Costo por hora</th><th>Estado</th></tr></thead>
                  <tbody>{costos.map((c) => {
                    const actual = vigente(c.categoria)?.id === c.id;
                    return (
                      <tr key={c.id} className={actual ? undefined : 'inactivo'}>
                        <td><strong>{CATEGORIA[c.categoria] ?? c.categoria}</strong>{c.nota && <div className="ayuda-campo">{c.nota}</div>}</td>
                        <td data-etiqueta="Vale desde">{fecha(c.vigente_desde)}</td>
                        <td data-etiqueta="Costo mensual">{bs(c.costo_mensual)}</td>
                        <td data-etiqueta="Horas al mes">{c.horas_mes.toLocaleString('es-BO')}</td>
                        <td data-etiqueta="Costo por hora"><strong>{bs(c.costo_hora)}</strong></td>
                        <td data-etiqueta="Estado"><span className={`etiqueta ${actual ? 'vigencia-vigente' : c.vigente_desde > hoy ? 'vigencia-futura' : 'vigencia-vencida'}`}>
                          {actual ? 'Vigente' : c.vigente_desde > hoy ? 'Programado' : 'Anterior'}</span></td>
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </>)}
          </section>
        </>
      )}
    </div>
    </>
  );
}
