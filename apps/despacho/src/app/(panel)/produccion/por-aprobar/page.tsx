import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { hoyBolivia } from '@/lib/reportes';
import { mensajeError } from '@/lib/errores';
import { textoControles, textoFaltantes, unirFaltantes, type Faltantes } from '@/lib/revisionTurno';
import type { TurnoPorDeclarar } from '@/lib/hisExtPendientes';
import type { ExcepcionPendiente } from '@/lib/hisExt';
import ResolverExcepcion from '@/app/planta/ResolverExcepcion';
import { armarBandeja, diaCorto, haceDias, type CierreBandeja, type LineaBandeja, type LoteBandeja, type TurnoBandeja } from '@/lib/porAprobar';

export const dynamic = 'force-dynamic';

const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const plural = (n: number, uno: string, varios: string) => `${n.toLocaleString('es-BO')} ${n === 1 ? uno : varios}`;

/**
 * Auditoría de producción · fase 3: bandeja «Por aprobar». Lo que espera a Producción, en un solo lugar y del más
 * antiguo al más nuevo. Aquí no se aprueba: cada fila abre la pantalla donde ya se revisa y aprueba.
 */
export default async function PaginaPorAprobar() {
  const hoy = hoyBolivia();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, lineasR, turnosR, cierresR, lotesR, productosR, { data: declararR }, { data: excepcionesR }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre, registro_consumo, cierre_dia_desde').eq('activo', true).order('orden'),
    supabase.from('turnos_planta').select('id, linea_id, fecha, estado, correccion_hasta, registro_tardio, turno:turnos_plantilla(nombre)')
      .eq('estado', 'cerrado').order('fecha').limit(500),
    supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado').eq('estado', 'registrado').order('fecha').limit(500),
    supabase.from('lotes_producidos').select('id, codigo, producto_id, estado, fecha_produccion, saldo_kg, producto:productos(nombre)')
      .eq('estado', 'en_analisis').eq('clase', 'terminado').order('fecha_produccion').limit(500),
    supabase.from('productos').select('id, producto_base_id, dias_liberacion'),
    supabase.rpc('his_ext_por_declarar'),
    supabase.rpc('his_ext_excepciones_pendientes'),
  ]);
  // Un turno sin declarar no se puede aprobar: va aparte, con su cantidad y su responsable.
  const declarar = new Map((Array.isArray(declararR) ? declararR as TurnoPorDeclarar[] : []).map((x) => [x.turno_id, x]));

  // Sin la migración no hay solicitudes y la sección no se muestra.
  const excepciones = Array.isArray(excepcionesR) ? excepcionesR as ExcepcionPendiente[] : [];

  const migas = <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>Bandeja de aprobación</span></p>;
  if (!permisos.veBalance && !permisos.apruebaTurnos) {
    return <><AvisoLectura /><section className="rp-pagina"><div className="rp-cabecera">{migas}<h1>Bandeja de aprobación</h1></div><p className="vacio-catalogo">Esta bandeja es para Producción, gerencia y el administrador.</p></section></>;
  }
  const error = [lineasR, turnosR, cierresR, lotesR, productosR].find((r) => r.error)?.error;
  if (error) {
    return <><AvisoLectura /><section className="rp-pagina"><div className="rp-cabecera">{migas}<h1>Bandeja de aprobación</h1></div><div className="mensaje-error">{mensajeError(error, 'No se pudo leer la bandeja.')}</div></section></>;
  }

  // Los turnos de las líneas «por día» se aprueban con su cierre: hace falta saber qué días ya tienen cierre.
  const turnosData = (turnosR.data ?? []) as unknown as (Omit<TurnoBandeja, 'nombre'> & { turno: { nombre: string } | null })[];
  const lineas = (lineasR.data ?? []) as LineaBandeja[];
  const lineasDia = lineas.filter((l) => l.registro_consumo === 'dia').map((l) => l.id);
  const fechasDia = [...new Set(turnosData.filter((t) => lineasDia.includes(t.linea_id)).map((t) => t.fecha))];
  const { data: cierresDias } = lineasDia.length && fechasDia.length
    ? await supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado').in('linea_id', lineasDia).in('fecha', fechasDia).neq('estado', 'anulado')
    : { data: [] };
  const cierres = [...((cierresR.data ?? []) as CierreBandeja[]), ...((cierresDias ?? []) as CierreBandeja[])]
    .filter((c, i, a) => a.findIndex((d) => d.id === c.id) === i);

  type ProductoDias = { id: string; producto_base_id: string | null; dias_liberacion: number | null };
  const productos = new Map(((productosR.data ?? []) as ProductoDias[]).map((p) => [p.id, p]));
  const diasLiberacion = (id: string) => {
    const p = productos.get(id);
    return Number(p?.dias_liberacion) || Number(productos.get(p?.producto_base_id ?? '')?.dias_liberacion) || 0;
  };
  const lotes = ((lotesR.data ?? []) as unknown as (Omit<LoteBandeja, 'producto'> & { producto: { nombre: string } | null })[])
    .map((l) => ({ ...l, producto: l.producto?.nombre ?? null }));

  const b = armarBandeja({ lineas, turnos: turnosData.map((t) => ({ ...t, nombre: t.turno?.nombre ?? null })), cierres, lotes, diasLiberacion }, hoy);
  // Auditoría de turnos · Fases A y B: los turnos a los que les faltan horas, aditivos o los controles del cierre no se
  // pueden aprobar; se marcan aquí.
  const faltan = new Map(await Promise.all(b.turnos.slice(0, 60).map(async (t) => {
    const [{ data }, { data: ctrl }] = await Promise.all([
      supabase.rpc('faltantes_cierre_turno', { p_turno: t.id }),
      supabase.rpc('controles_pendientes_turno', { p_turno: t.id }),
    ]);
    return [t.id, unirFaltantes(textoFaltantes(data as Faltantes | null), textoControles(ctrl))] as const;
  })));
  const listos = b.turnos.filter((t) => !declarar.has(t.id)), faltantes = b.turnos.filter((t) => declarar.has(t.id));
  const antiguo = (fechas: string[]) => (fechas.length ? `desde el ${diaCorto(fechas[0]!)}` : 'al día');
  const kgLotes = b.lotes.reduce((s, l) => s + l.kg, 0);

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        {migas}
        <h1>Bandeja de aprobación</h1>
        <p className="rp-bajada">{b.total ? 'Del más antiguo al más nuevo. Cada fila abre la pantalla donde se revisa y aprueba.' : hayLecturasFallidas() ? 'No se pudo comprobar qué espera aprobación.' : 'No hay nada pendiente.'}</p>
      </div>

      <div className="rp-cifras">
        <div><small>Turnos por aprobar</small><strong className={listos.length ? 'ambar' : 'verde'}>{listos.length}</strong><span>{antiguo(listos.map((t) => t.fecha))}</span></div>
        <div><small>Cerrados que faltan declarar</small><strong className={faltantes.length ? 'rojo' : 'verde'}>{faltantes.length}</strong><span>{antiguo(faltantes.map((t) => t.fecha))}</span></div>
        <div><small>Cierres del día</small><strong className={b.cierres.length ? 'ambar' : 'verde'}>{b.cierres.length}</strong><span>{antiguo(b.cierres.map((c) => c.fecha))}</span></div>
        <div><small>Lotes en análisis atrasados</small><strong className={b.lotes.length ? 'rojo' : 'verde'}>{b.lotes.length}</strong><span>{b.lotes.length ? `${kg(kgLotes)} · ${antiguo(b.lotes.map((l) => l.fecha))}` : 'al día'}</span></div>
      </div>

      {excepciones.length > 0 && (<>
        <h2 className="rp-seccion-titulo">Excepciones de HIS-EXT por autorizar</h2>
        <ul className="rx-lista">{excepciones.map((e) => (
          <li key={e.excepcion.id} className="tarjeta"><h3><Link href={`/produccion/turnos/${e.turno_id}#his-ext`}>{e.turno ?? 'Turno'} del {diaCorto(e.fecha)}</Link> <small>{e.linea}{e.estado_turno === 'abierto' ? ' · en curso, espera para entregar' : ''}</small></h3>
            <ResolverExcepcion turnoId={e.turno_id} x={e.excepcion} puede={e.puede} /></li>))}</ul>
      </>)}

      <h2 className="rp-seccion-titulo">Turnos por aprobar</h2>
      <div className="tabla-desplazable">
        <table className="tabla-importar tabla-tarjetas">
          <thead><tr><th>Turno</th><th>Línea</th><th>Fecha</th><th>Espera</th><th></th></tr></thead>
          <tbody>
            {listos.length === 0 && <tr><td colSpan={5} className="vacio-catalogo">{hayLecturasFallidas() ? 'No se pudo comprobar.' : faltantes.length ? 'Ningún turno está listo para aprobar.' : 'No hay turnos cerrados sin aprobar.'}</td></tr>}
            {listos.map((t) => (
              <tr key={t.id}>
                <td>{t.nombre}{t.tardio ? <small> · registrado tarde</small> : null}
                  {faltan.get(t.id) ? <small className="rojo"> · Faltan datos: {faltan.get(t.id)}</small> : null}</td>
                <td data-etiqueta="Línea">{t.linea}</td>
                <td data-etiqueta="Fecha">{diaCorto(t.fecha)}</td>
                <td data-etiqueta="Espera">{haceDias(t.dias)}</td>
                <td>{permisos.apruebaTurnos ? <Link className="boton secundario boton-chico" href={`/produccion/turnos/${t.id}`}>Revisar ›</Link> : <Link href={`/produccion/turnos/${t.id}`}>Ver</Link>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {faltantes.length > 0 && (<>
        <h2 className="rp-seccion-titulo">Turnos cerrados que faltan declarar</h2>
        <p className="rp-ayuda">No se pueden aprobar hasta que se declare el HIS-EXT o se confirme que no se usó.</p>
        <div className="tabla-desplazable">
          <table className="tabla-importar tabla-tarjetas">
            <thead><tr><th>Turno</th><th>Línea</th><th>Fecha</th><th>Falta declarar</th><th>Quién declara</th><th></th></tr></thead>
            <tbody>{faltantes.map((t) => { const x = declarar.get(t.id)!; return (
              <tr key={t.id}>
                <td>{t.nombre}</td><td data-etiqueta="Línea">{t.linea}</td><td data-etiqueta="Fecha">{diaCorto(t.fecha)}</td><td data-etiqueta="Falta declarar">{Number(x.pendiente_kg) > 0 ? `Hasta ${kg(Number(x.pendiente_kg))}` : 'Si se usó o no'}</td>
                <td data-etiqueta="Quién declara">{x.excepcion?.autoriza && x.excepcion.estado !== 'rechazada' ? <>{x.excepcion.responsable}<small> · {x.excepcion.vencida ? 'venció el' : 'hasta el'} {fechaHoraBo(x.excepcion.plazo)}</small></> : x.responsable ?? 'Jefe de turno'}</td>
                <td><Link className="boton secundario boton-chico" href={`/produccion/turnos/${t.id}#his-ext`}>Revisar ›</Link></td>
              </tr>); })}</tbody>
          </table>
        </div>
      </>)}

      <h2 className="rp-seccion-titulo">Cierres del día</h2>
      <p className="rp-ayuda">En las líneas que cierran por día, al aprobar el cierre quedan aprobados sus turnos.</p>
      <div className="tabla-desplazable">
        <table className="tabla-importar tabla-tarjetas">
          <thead><tr><th>Día</th><th>Línea</th><th>Estado</th><th>Espera</th><th></th></tr></thead>
          <tbody>
            {b.cierres.length === 0 && <tr><td colSpan={5} className="vacio-catalogo">{hayLecturasFallidas() ? 'No se pudo comprobar.' : 'No hay cierres del día pendientes.'}</td></tr>}
            {b.cierres.map((c) => (
              <tr key={`${c.lineaId}${c.fecha}`}>
                <td>{diaCorto(c.fecha)}</td>
                <td data-etiqueta="Línea">{c.linea}</td>
                <td data-etiqueta="Estado">
                  <span className={`etiqueta-estado ${c.falta ? 'alerta' : 'pendiente'}`}>{c.falta ? 'Falta registrar el cierre' : 'Por aprobar'}</span>
                  {c.turnos ? <small> · {plural(c.turnos, 'turno', 'turnos')}</small> : null}
                </td>
                <td data-etiqueta="Espera">{haceDias(c.dias)}</td>
                <td><Link className="boton secundario boton-chico" href={`/produccion/turnos/cierre?linea=${c.lineaId}&fecha=${c.fecha}`}>{c.falta ? 'Registrar ›' : 'Revisar ›'}</Link></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <h2 className="rp-seccion-titulo">Lotes en análisis atrasados</h2>
      <p className="rp-ayuda">Pasaron su plazo de liberación (Catálogos › Productos; sin dato, al día siguiente de producidos).</p>
      <div className="tabla-desplazable">
        <table className="tabla-importar tabla-tarjetas">
          <thead><tr><th>Lote</th><th>Producto</th><th>Producido</th><th>Atraso</th><th className="numero">Saldo</th><th></th></tr></thead>
          <tbody>
            {b.lotes.length === 0 && <tr><td colSpan={6} className="vacio-catalogo">Ningún lote está atrasado en análisis.</td></tr>}
            {b.lotes.map((l) => (
              <tr key={l.id}>
                <td>{l.codigo}</td>
                <td data-etiqueta="Producto">{l.producto}</td>
                <td data-etiqueta="Producido">{diaCorto(l.fecha)}</td>
                <td data-etiqueta="Atraso"><span className="etiqueta-estado alerta">{plural(l.atraso, 'día', 'días')}</span></td>
                <td data-etiqueta="Saldo" className="numero">{kg(l.kg)}</td>
                <td><Link className="boton secundario boton-chico" href={`/lotes?q=${encodeURIComponent(l.codigo)}`}>Ver lote ›</Link></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
    </>
  );
}
