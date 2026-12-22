import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarAdopcion, cargarMetasAdopcion } from '@/lib/adopcionServidor';
import {
  DEFINICION_ADOPCION, MINIMO_ADOPCION, MARGEN_ATENCION, casos, deLaSemana, domingoDe, estadoDe, indicadores, lunesDe, porTransportista,
  semanaAnterior, semanaSiguiente, semanasHasta, tendencia, type EstadoAdopcion,
} from '@/lib/adopcion';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import EstadoServicio from '@/componentes/EstadoServicio';
import Definicion from '@/componentes/Definicion';

export const dynamic = 'force-dynamic';

const SEMANAS = 8;
const pct = (p: number | null) => (p === null ? '—' : `${Math.round(p * 100)} %`);
const fechaCorta = (f: string) => fechaBo(f);
const diaCorto = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'short', day: 'numeric', timeZone: 'UTC' });
const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v));

function Proporcion({ x, meta }: { x: { cumplen: number; total: number }; meta: number }) {
  if (!x.total) return <>—</>;
  const estado: EstadoAdopcion = estadoDe(x.cumplen, x.total, meta);
  return (
    <span className={`proporcion-adopcion estado-${estado}`} title={`${x.cumplen} de ${x.total}`}>
      {pct(x.cumplen / x.total)} <span className="ayuda-campo">({x.cumplen}/{x.total})</span>
    </span>
  );
}

/** Versión 2.0 · 0.4: ¿el equipo y los transportistas usan el sistema en cada viaje? */
export default async function PaginaAdopcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  // Decisión 3: administración, gerencia y logística; el comercial no.
  if (!permisos.veCostos) notFound();

  const estaSemana = lunesDe(hoyBolivia());
  const pedida = esFecha(sp.semana) ? lunesDe(sp.semana) : estaSemana;
  const lunes = pedida > estaSemana ? estaSemana : pedida;
  const semanas = semanasHasta(lunes, SEMANAS);
  const [{ datos, error }, { metas }] = await Promise.all([cargarAdopcion(semanas[0]!, domingoDe(lunes)), cargarMetasAdopcion()]);

  const semana = deLaSemana(datos, lunes);
  const res = indicadores(semana, metas);
  const serie = tendencia(datos, metas, semanas);
  const filas = porTransportista(semana.camiones, metas);
  const lista = casos(semana, metas);
  const enCurso = lunes === estaSemana;
  const titulo = `Semana del ${formatoFecha(lunes)} al ${formatoFecha(domingoDe(lunes))}`;
  const sinDatos = semana.camiones.length === 0 && semana.envios.length === 0;

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="adopcion" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Adopción del piloto"
        descripcion={<>{titulo}{enCurso ? ' (en curso)' : ''}. ¿El equipo y los transportistas usaron el sistema en cada viaje? Se revisa cada lunes con la lista de casos.</>}
        acciones={<>
          {!error && !sinDatos && <a className="boton secundario" href={`/reportes/adopcion/exportar?semana=${lunes}`}>Excel</a>}
          <BotonImprimir principal texto="Imprimir" />
        </>} />

      <section className="tarjeta">
        <nav className="semanas-adopcion no-imprimir" aria-label="Cambiar de semana">
          <Link className="boton secundario" href={`/reportes/adopcion?semana=${semanaAnterior(lunes)}`}>← Semana anterior</Link>
          <strong>{titulo}</strong>
          {enCurso ? <span className="ayuda">Semana en curso</span>
            : <Link className="boton secundario" href={`/reportes/adopcion?semana=${semanaSiguiente(lunes)}`}>Semana siguiente →</Link>}
        </nav>
        {error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {error}</p>}
        <div className="cifras cifras-adopcion">
          {res.map((r) => {
            const def = DEFINICION_ADOPCION[r.id];
            return (
              <div key={r.id} className={`cifra cifra-adopcion estado-${r.estado}`}>
                <span className="cifra-titulo">{def.nombre} <Definicion texto={def.cumple} /></span>
                <span className="cifra-valor">{pct(r.pct)}</span>
                <span className="cifra-detalle">{r.total ? `${r.cumplen} de ${r.total} ${def.unidad}` : `Sin ${def.unidad} esta semana`} · meta {r.meta} %</span>
                <EstadoServicio estado={r.estado} />
              </div>
            );
          })}
        </div>
        <p className="ayuda">
          Verde: cumple la meta. Ámbar: a menos de {MARGEN_ATENCION} puntos. Rojo: más abajo. Con menos de {MINIMO_ADOPCION} casos en la semana
          se marca «pocos datos». GPS útil = viaje con señal en al menos {metas.senal_viaje_pct} % del recorrido.
        </p>
      </section>

      <section className="tarjeta" aria-labelledby="titulo-tendencia">
        <h2 id="titulo-tendencia" style={{ marginTop: 0 }}>Tendencia de {SEMANAS} semanas</h2>
        <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-tendencia-adopcion">
          <thead><tr>
            <th>Indicador</th>
            {serie.map((s) => <th key={s.lunes} className="numero"><Link href={`/reportes/adopcion?semana=${s.lunes}`}>{fechaCorta(s.lunes)}</Link></th>)}
            <th className="numero">Meta</th>
          </tr></thead>
          <tbody>{res.map((r) => (
            <tr key={r.id}>
              <td><strong>{DEFINICION_ADOPCION[r.id].nombre}</strong></td>
              {serie.map((s) => {
                const x = s.indicadores.find((i) => i.id === r.id)!;
                return (
                  <td key={s.lunes} data-etiqueta={`Semana del ${fechaCorta(s.lunes)}`} className={`numero celda-adopcion estado-${x.estado}${s.lunes === lunes ? ' semana-elegida' : ''}`}
                    title={x.total ? `${x.cumplen} de ${x.total}` : 'Sin casos'}>
                    {pct(x.pct)}
                  </td>
                );
              })}
              <td data-etiqueta="Meta" className="numero">{r.meta} %</td>
            </tr>
          ))}</tbody>
        </table></div>
      </section>

      <section className="tarjeta" aria-labelledby="titulo-transportistas">
        <h2 id="titulo-transportistas" style={{ marginTop: 0 }}>Por transportista</h2>
        {filas.length === 0 ? <p>No salieron camiones esta semana.</p> : (
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr>
              <th>Transportista</th><th className="numero">Viajes</th>
              <th className="numero">GPS útil</th><th className="numero">Prueba de entrega</th><th className="numero">Ticket de balanza</th>
            </tr></thead>
            <tbody>{filas.map((f) => (
              <tr key={f.transportista_id}>
                <td data-etiqueta="Transportista">{f.transportista}</td>
                <td data-etiqueta="Viajes" className="numero">{f.viajes}</td>
                <td data-etiqueta="GPS útil" className="numero"><Proporcion x={f.gps} meta={metas.gps_pct} /></td>
                <td data-etiqueta="Prueba de entrega" className="numero"><Proporcion x={f.prueba} meta={metas.prueba_pct} /></td>
                <td data-etiqueta="Ticket de balanza" className="numero"><Proporcion x={f.ticket} meta={metas.ticket_pct} /></td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
        <p className="ayuda">El GPS y la prueba de entrega dependen del chofer; el ticket de balanza, de almacén. La prueba de entrega se cuenta cuando el camión ya entregó.</p>
      </section>

      <section className="tarjeta" aria-labelledby="titulo-casos">
        <h2 id="titulo-casos" style={{ marginTop: 0 }}>Casos a revisar ({lista.length})</h2>
        {lista.length === 0 ? <p>{sinDatos ? 'Sin viajes esta semana.' : 'Todos los viajes de la semana cumplieron. ✓'}</p> : (
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Indicador</th><th>Fecha</th><th>Misión</th><th>Transportista</th><th>Camión y chofer</th><th>Qué pasó</th></tr></thead>
            <tbody>{lista.map((c, i) => (
              <tr key={i}>
                <td data-etiqueta="Indicador">{DEFINICION_ADOPCION[c.indicador].nombre}</td>
                <td data-etiqueta="Fecha">{diaCorto(c.fecha)}</td>
                <td data-etiqueta="Misión">{c.mision_id ? <Link href={`/misiones/${c.mision_id}`}>{c.mision}</Link> : <Link href="/programa">Ir al programa</Link>}</td>
                <td data-etiqueta="Transportista">{c.transportista ?? '—'}</td>
                <td data-etiqueta="Camión y chofer">
                  {c.placa ?? '—'}{c.chofer && <> · {c.chofer}</>}
                  {c.telefono && <span className="ayuda-campo" style={{ display: 'block' }}><a href={`tel:${c.telefono}`}>{c.telefono}</a></span>}
                </td>
                <td data-etiqueta="Qué pasó">{c.motivo}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
