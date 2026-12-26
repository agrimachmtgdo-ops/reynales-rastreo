import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { conFiltros } from '@/lib/carteras';
import { diaFechaBo, fechaHoraBo } from '@/lib/fechas';
import type { Permisos } from '@/lib/perfiles';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { HORIZONTE_PENDIENTES, MODULOS_TRABAJO, PRIORIDADES, SIN_LIMITE, asuntos, contar, contarPlazos, diaLaPaz, filtrarTrabajo, type FiltroTrabajo } from '@/lib/trabajo';
import { leerTrabajo } from '@/lib/trabajoServidor';
import './trabajo.css';

/** Inicio del ERP (F1): los pendientes de todos los módulos que ve el usuario, en una tabla. Cada fila abre dónde se resuelve. */
/** Dentro del panel gerencial (`base`) es la misma bandeja, con sus enlaces en /inicio, más filtros y sin escribir nada al abrir. */
export default async function Trabajo({ supabase, permisos, filtros, base, fijos, sinDetalle, horizonte }: {
  /** Días que miran los vencimientos y cuáles se pueden elegir. Sin él, el de siempre. */
  horizonte?: { dias: number; opciones: number[] };
  /** Conteo a ciegas: el detalle de un aviso puede decir un saldo del sistema. */
  sinDetalle?: boolean;
  supabase: Awaited<ReturnType<typeof crearClienteServidor>>; permisos: Permisos; filtros: FiltroTrabajo; base?: string; fijos?: Record<string, string>;
}) {
  const hoy = diaLaPaz(Date.now()), enPanel = !!base, ruta = base ?? '/pendientes';
  const dias = horizonte?.dias ?? HORIZONTE_PENDIENTES, amplio = dias !== HORIZONTE_PENDIENTES, maximo = enPanel ? 1000 : 200;
  if (amplio) fijos = { ...fijos, dias: String(dias) };
  const { lista, sinLeer } = await leerTrabajo(supabase, permisos, hoy, { panel: enPanel, dias });
  const n = contar(lista, hoy);
  const filas = filtrarTrabajo(lista, filtros, hoy);
  const fecha = diaFechaBo(new Date().toISOString());
  const ir = (x: FiltroTrabajo) => conFiltros(ruta, { ...fijos, ...filtros, ...x });
  const cifra = (f: string, valor: number, texto: string, tono = '') => (
    <Link href={ir({ f: filtros.f === f ? undefined : f })} aria-current={filtros.f === f ? 'true' : undefined} className={valor > 0 ? tono : undefined}>
      <strong>{valor}</strong> {texto}
    </Link>
  );
  const modulos = MODULOS_TRABAJO.filter((m) => lista.some((p) => p.modulo === m));
  const conFiltro = Object.values(filtros).some(Boolean);
  const z = contarPlazos(lista, hoy), distintos = asuntos(lista);
  const responsables = [...new Set(lista.map((p) => p.responsable))].sort((a, b) => a.localeCompare(b, 'es'));
  return (
    <>
      {!enPanel && <AvisoLectura />}
      <div className="tra-pagina">
        <header className="tra-cabecera">
          <div>
            {enPanel ? <h2>Bandeja de la planta</h2> : <h1>{permisos.vePendientes ? 'Pendientes de la planta' : 'Mi trabajo de hoy'}</h1>}
            <p>{enPanel ? `Leída el ${fechaHoraBo(new Date().toISOString())}` : fecha.charAt(0).toUpperCase() + fecha.slice(1)}</p>
          </div>
          <form action={ruta} role="search">
            {Object.entries({ ...fijos, f: filtros.f, m: filtros.m, p: filtros.p, r: filtros.r, g: filtros.g, t: filtros.t }).map(([k, v]) => (v ? <input key={k} type="hidden" name={k} value={v} /> : null))}
            <input type="search" name="q" defaultValue={filtros.q ?? ''} placeholder="Buscar documento, tercero o camión" aria-label="Buscar documento, tercero o camión" />
            <button className="boton secundario">Buscar</button>
          </form>
        </header>
        {sinLeer.length > 0 && <p className="aviso-alerta" role="alert">No se pudo leer {sinLeer.join(' ni ')}. La lista está incompleta: actualice la página en un momento.</p>}
        <nav className={enPanel ? 'tra-cifras tra-cinco' : 'tra-cifras'} aria-label="Resumen">
          {cifra('vencidos', n.vencidos, 'Fuera de plazo', 'rojo')}
          {cifra('hoy', n.hoy, 'Vencen hoy')}
          {cifra('semana', n.semana, 'Próximos 7 días')}
          {enPanel ? <>{cifra('despues', z.despues, 'Más adelante')}{cifra('sinplazo', z.sinPlazo, 'Sin plazo fijado')}</> : cifra('sin', n.sinResponsable, 'Sin responsable designado', 'ambar')}
        </nav>
        {enPanel && <p className="tra-pie"><strong>{dias === SIN_LIMITE ? 'Todos los pendientes abiertos, sin límite de fecha.' : amplio ? `Horizonte ampliado: vencimientos de los próximos ${dias} días.` : `Mira los vencimientos de los próximos ${dias} días, igual que Pendientes.`}</strong></p>}
        {enPanel && <details className="pg-ayuda"><summary>Cómo leer estos grupos</summary><p className="tra-pie">Los cinco grupos suman {lista.length} y no se repiten. {distintos < lista.length ? `Son ${distintos} asuntos distintos: hay documentos con más de un aviso. ` : ''}«Fuera de plazo» son avisos que su área no atendió a tiempo, aunque no tengan un día límite. «Sin plazo fijado» son avisos a los que nadie puso fecha.</p></details>}
        <div className="tra-filtros">
          {enPanel && (
            <form className="tra-combinar" action={ruta}>
              {Object.entries({ ...fijos, dias: undefined, f: filtros.f, q: filtros.q, t: filtros.t }).map(([k, v]) => (v ? <input key={k} type="hidden" name={k} value={v} /> : null))}
              <label>Asignación<select name="g" defaultValue={filtros.g ?? ''}><option value="">Todas ({lista.length})</option><option value="gerencia">Por decidir en Gerencia ({lista.filter((p) => p.paraGerencia).length})</option><option value="mio">Tomados por mí ({lista.filter((p) => p.mio).length})</option><option value="sin">Sin responsable designado ({n.sinResponsable})</option></select></label>
              <label>Módulo<select name="m" defaultValue={filtros.m ?? ''}><option value="">Todos</option>{modulos.map((m) => <option key={m}>{m}</option>)}</select></label>
              <label>Responsable<select name="r" defaultValue={filtros.r ?? ''}><option value="">Todos</option>{responsables.map((r) => <option key={r}>{r}</option>)}</select></label>
              <label>Prioridad<select name="p" defaultValue={filtros.p ?? ''}><option value="">Todas</option>{Object.entries(PRIORIDADES).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              {horizonte && <label>Vencimientos hasta<select name="dias" defaultValue={dias}>{horizonte.opciones.map((x) => <option key={x} value={x}>{x === SIN_LIMITE ? 'Todos, sin límite' : `${x} días${x === HORIZONTE_PENDIENTES ? ', igual que Pendientes' : ', ampliado'}`}</option>)}</select></label>}
              <button className="boton secundario">Aplicar</button>
              {(conFiltro || amplio) && <Link className="boton secundario" href={conFiltros(ruta, { ...fijos, dias: undefined })}>Quitar filtros</Link>}
            </form>
          )}
          {!enPanel && <nav className="segmento-estado" aria-label="De quién">
            <Link href={ir({ f: undefined })} aria-current={!filtros.f || filtros.f === 'todo' ? 'page' : undefined}>{permisos.vePendientes ? 'Toda la planta' : 'Todo'} {lista.length}</Link>
            <Link href={ir({ f: 'mio' })} aria-current={filtros.f === 'mio' ? 'page' : undefined}>Asignados a mí {lista.filter((p) => p.mio).length}</Link>
          </nav>}
          {!enPanel && modulos.length > 1 && (
            <nav className="tra-modulos" aria-label="Módulo">
              <Link href={ir({ m: undefined })} aria-current={!filtros.m ? 'page' : undefined}>Todos los módulos</Link>
              {modulos.map((m) => <Link key={m} href={ir({ m })} aria-current={filtros.m === m ? 'page' : undefined}>{m} {lista.filter((p) => p.modulo === m).length}</Link>)}
            </nav>
          )}
        </div>
        <section className="tra-tarjeta">
          {filas.length === 0 ? (
            <p className="tra-vacio">{conFiltro ? 'Ningún pendiente coincide con el filtro.' : sinLeer.length ? 'No se pudo comprobar si hay pendientes.' : 'No tiene pendientes. Aparecen solos cuando algo lo necesita y se cierran al resolverse en su pantalla.'}</p>
          ) : (
            <div className="tra-envoltura">
              <table className="tra-tabla">
                <thead><tr><th>Prioridad</th><th>Pendiente</th><th>Módulo</th><th>Responsable</th><th>Plazo</th><th>Acción</th></tr></thead>
                <tbody>
                  {filas.slice(0, maximo).map((p) => (
                    <tr key={p.clave}>
                      <td data-t="Prioridad"><span className={`tra-prioridad ${p.prioridad}`}>{PRIORIDADES[p.prioridad]}</span></td>
                      <td data-t="Pendiente"><strong>{p.titulo}</strong>{p.detalle && !sinDetalle ? <span className="tra-detalle">{p.detalle}</span> : null}</td>
                      <td data-t="Módulo">{p.modulo}</td>
                      <td data-t="Responsable" className={p.porDesignar ? 'tra-ambar' : undefined}>{p.responsable}</td>
                      <td data-t="Plazo" className={p.vencido ? 'tra-rojo' : undefined}>{p.plazo ? <>{p.plazo === hoy ? 'Hoy' : fechaCorta(p.plazo)}{p.vencido ? ', vencido' : ''}</> : p.vencido ? 'Fuera de plazo' : 'Sin plazo'}</td>
                      <td data-t="Acción"><Link href={p.enlace}>{p.accion}</Link></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
        <p className="tra-pie">
          {filas.length > maximo ? `Se muestran ${maximo} de ${filas.length}. ` : `${filas.length} ${filas.length === 1 ? 'pendiente' : 'pendientes'}. `}
          {permisos.vePendientes && <Link href="/pendientes?v=abiertas">Abrir el centro de alarmas</Link>}
        </p>
      </div>
    </>
  );
}
