import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { conFiltros } from '@/lib/carteras';
import { diaFechaBo } from '@/lib/fechas';
import type { Permisos } from '@/lib/perfiles';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { MODULOS_TRABAJO, PRIORIDADES, contar, diaLaPaz, filtrarTrabajo, type FiltroTrabajo } from '@/lib/trabajo';
import { leerTrabajo } from '@/lib/trabajoServidor';
import './trabajo.css';

/** Inicio del ERP (F1): los pendientes de todos los módulos que ve el usuario, en una tabla. Cada fila abre dónde se resuelve. */
export default async function Trabajo({ supabase, permisos, filtros }: {
  supabase: Awaited<ReturnType<typeof crearClienteServidor>>; permisos: Permisos; filtros: FiltroTrabajo;
}) {
  const hoy = diaLaPaz(Date.now());
  const { lista, sinLeer } = await leerTrabajo(supabase, permisos, hoy);
  const n = contar(lista, hoy);
  const filas = filtrarTrabajo(lista, filtros, hoy);
  const fecha = diaFechaBo(new Date().toISOString());
  const ir = (x: FiltroTrabajo) => conFiltros('/pendientes', { ...filtros, ...x });
  const cifra = (f: string, valor: number, texto: string, tono = '') => (
    <Link href={ir({ f: filtros.f === f ? undefined : f })} aria-current={filtros.f === f ? 'true' : undefined} className={valor > 0 ? tono : undefined}>
      <strong>{valor}</strong> {texto}
    </Link>
  );
  const modulos = MODULOS_TRABAJO.filter((m) => lista.some((p) => p.modulo === m));
  const conFiltro = Object.values(filtros).some(Boolean);
  return (
    <>
      <AvisoLectura />
      <div className="tra-pagina">
        <header className="tra-cabecera">
          <div>
            <h1>{permisos.vePendientes ? 'Pendientes de la planta' : 'Mi trabajo de hoy'}</h1>
            <p>{fecha.charAt(0).toUpperCase() + fecha.slice(1)}</p>
          </div>
          <form action="/pendientes" role="search">
            {Object.entries({ f: filtros.f, m: filtros.m, p: filtros.p }).map(([k, v]) => (v ? <input key={k} type="hidden" name={k} value={v} /> : null))}
            <input type="search" name="q" defaultValue={filtros.q ?? ''} placeholder="Buscar documento, tercero o camión" aria-label="Buscar documento, tercero o camión" />
            <button className="boton secundario">Buscar</button>
          </form>
        </header>
        {sinLeer.length > 0 && <p className="aviso-alerta" role="alert">No se pudo leer {sinLeer.join(' ni ')}. La lista está incompleta: actualice la página en un momento.</p>}
        <nav className="tra-cifras" aria-label="Resumen">
          {cifra('vencidos', n.vencidos, 'Fuera de plazo', 'rojo')}
          {cifra('hoy', n.hoy, 'Vencen hoy')}
          {cifra('semana', n.semana, 'Próximos 7 días')}
          {cifra('sin', n.sinResponsable, 'Sin responsable designado', 'ambar')}
        </nav>
        <div className="tra-filtros">
          <nav className="segmento-estado" aria-label="De quién">
            <Link href={ir({ f: undefined })} aria-current={!filtros.f || filtros.f === 'todo' ? 'page' : undefined}>{permisos.vePendientes ? 'Toda la planta' : 'Todo'} {lista.length}</Link>
            <Link href={ir({ f: 'mio' })} aria-current={filtros.f === 'mio' ? 'page' : undefined}>Asignados a mí {lista.filter((p) => p.mio).length}</Link>
          </nav>
          {modulos.length > 1 && (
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
                  {filas.slice(0, 200).map((p) => (
                    <tr key={p.clave}>
                      <td data-t="Prioridad"><span className={`tra-prioridad ${p.prioridad}`}>{PRIORIDADES[p.prioridad]}</span></td>
                      <td data-t="Pendiente"><strong>{p.titulo}</strong>{p.detalle ? <span className="tra-detalle">{p.detalle}</span> : null}</td>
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
          {filas.length > 200 ? `Se muestran 200 de ${filas.length}. ` : `${filas.length} ${filas.length === 1 ? 'pendiente' : 'pendientes'}. `}
          {permisos.vePendientes && <Link href="/pendientes?v=abiertas">Abrir el centro de alarmas</Link>}
        </p>
      </div>
    </>
  );
}
