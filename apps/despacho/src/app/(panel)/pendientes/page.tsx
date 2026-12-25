import AvisoLectura from '@/componentes/AvisoLectura';
import { diaFechaBo } from '@/lib/fechas';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { AREAS, CAMPOS_ALARMA, NIVELES, agruparAlarmas, horaLaPaz, ordenar, type Alarma, type ResumenDiario } from '@/lib/alarmas';
import { mensajeLectura } from '@/lib/errores';
import { todasLasFilas } from '@/lib/paginar';
import { MENU_ANTERIOR } from '@/lib/menu';
import Trabajo from './Trabajo';
import FilaAlarma from './FilaAlarma';
import FueraOficina from './FueraOficina';
import ActivarAvisos from './ActivarAvisos';
import { calcularTiempos, duracion, porcentaje, type AvisosResumen, type FilaTiempo } from '@/lib/alarmasTiempos';

export const dynamic = 'force-dynamic';

type Vista = 'abiertas' | 'atencion' | 'pospuestas' | 'resumen' | 'resueltas';
const VISTAS: { id: Vista; texto: string }[] = [
  { id: 'abiertas', texto: 'Abiertas' },
  { id: 'atencion', texto: 'En atención' },
  { id: 'pospuestas', texto: 'Pospuestas' },
  { id: 'resumen', texto: 'Resumen del día' },
  { id: 'resueltas', texto: 'Resueltas hoy' },
];

/** Inicio del día de hoy en La Paz (UTC−4, sin horario de verano). */
function inicioHoyLaPaz(): string {
  const ahora = new Date(Date.now() - 4 * 3_600_000);
  return new Date(Date.UTC(ahora.getUTCFullYear(), ahora.getUTCMonth(), ahora.getUTCDate(), 4)).toISOString();
}

/** Fecha de hoy en La Paz (AAAA-MM-DD). */
const hoyLaPaz = () => new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);

export default async function PaginaPendientes({ searchParams }: { searchParams: Promise<{ v?: string; area?: string; f?: string; m?: string; p?: string; q?: string }> }) {
  const { v, area, f, m, p, q } = await searchParams;
  const vista: Vista = VISTAS.some((x) => x.id === v) ? (v as Vista) : 'abiertas';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  // F1: sin «v» ni «area» se abre el inicio con los pendientes de todos los módulos; el centro de alarmas conserva sus enlaces.
  if (!MENU_ANTERIOR && ((!v && !area) || !permisos.vePendientes)) {
    if (permisos.soloPlanta) redirect('/planta');
    if (permisos.soloPorteria) redirect('/porteria');
    if (permisos.soloComex) redirect('/expedientes');
    return <Trabajo supabase={supabase} permisos={permisos} filtros={{ f, m, p, q }} />;
  }
  if (!permisos.vePendientes) redirect('/');

  // Refresca las fuentes al abrir (además de la revisión automática de cada minuto).
  const refresco = await supabase.rpc('alarmas_refrescar');
  const hoyFecha = hoyLaPaz();
  const inicioMes = `${hoyFecha.slice(0, 7)}-01`;
  const [{ filas: todas, error, codigo }, resueltasHoy, { data: resumenHoy }, { data: campana }, { data: fueraCfg }, { data: horaCfg },
    { data: vapid }, { data: tiemposMes }, { data: avisosMes }] = await Promise.all([
    // Todas, sin tope: las tarjetas y la lista cuentan lo mismo (el orden fijo evita repetir filas entre páginas).
    todasLasFilas<Alarma>((d, h) => supabase.from('alarmas').select(CAMPOS_ALARMA).neq('estado', 'resuelta').order('desde').order('id').range(d, h)),
    todasLasFilas<Alarma>((d, h) => supabase.from('alarmas').select(CAMPOS_ALARMA).eq('estado', 'resuelta').gte('resuelta_en', inicioHoyLaPaz())
      .order('resuelta_en', { ascending: false }).order('id').range(d, h)),
    supabase.from('alarma_resumenes').select('generado_en, datos').eq('fecha', hoyLaPaz()).maybeSingle(),
    supabase.rpc('alarmas_campana'),
    supabase.from('configuracion').select('valor').eq('clave', 'alarmas_fuera_oficina').maybeSingle(),
    supabase.from('configuracion').select('valor').eq('clave', 'alarmas_resumen_hora').maybeSingle(),
    // E3 (si la migración aún no está, estas tres vuelven vacías y la página sigue igual).
    supabase.rpc('alarmas_vapid_publica'),
    supabase.rpc('alarmas_tiempos_detalle', { p_desde: inicioMes, p_hasta: hoyFecha }),
    supabase.rpc('alarmas_avisos_resumen', { p_desde: inicioMes, p_hasta: hoyFecha }),
  ]);

  if (error) {
    return (
      <>
      <AvisoLectura />
      <div className="alr-pagina">
        <h1>Pendientes</h1>
        <p className="aviso-alerta" role="alert">{mensajeLectura('el centro de alarmas', { code: codigo, message: error })} Mientras tanto no se sabe cuántas alarmas esperan su intervención.</p>
        <Link className="boton secundario" href="/pendientes">Volver a leer</Link>
      </div>
      </>
    );
  }

  const porArea = (lista: Alarma[]) => (area ? lista.filter((a) => a.area === area) : lista);
  // Tarjetas, pestañas y lista salen de los mismos grupos y del mismo filtro de área.
  const { abiertas, enAtencion, pospuestas, deResumen, porNivel, atencionPorNivel } = agruparAlarmas(porArea(todas));
  const hoy = porArea(resueltasHoy.filas);
  const esperan = agruparAlarmas(todas).abiertas.length;
  const sinLeer = [
    refresco.error && 'la revisión de último momento (la lista puede tener más de un minuto)',
    resueltasHoy.error && 'las alarmas resueltas hoy',
  ].filter(Boolean) as string[];
  const resumen = (resumenHoy as { generado_en: string; datos: ResumenDiario } | null) ?? null;
  const fuera = (fueraCfg as { valor: { activo?: boolean; hasta?: string | null } } | null)?.valor ?? {};
  const fueraActivo = Boolean((campana as { fuera_oficina?: boolean } | null)?.fuera_oficina);
  const horaResumen = String((horaCfg as { valor: unknown } | null)?.valor ?? '07:30');
  const lista = vista === 'abiertas' ? abiertas : vista === 'atencion' ? enAtencion : vista === 'pospuestas' ? pospuestas : vista === 'resumen' ? deResumen : hoy;
  const areas = [...new Set(todas.concat(resueltasHoy.filas).map((a) => a.area))];
  const conVista = (x: Vista) => `/pendientes?v=${x}${area ? `&area=${area}` : ''}`;
  const fecha = diaFechaBo(new Date().toISOString());
  const avisos = (avisosMes as AvisosResumen | null) ?? null;
  const mes = tiemposMes ? calcularTiempos(tiemposMes as FilaTiempo[]) : null;
  const metaMes = avisos?.meta ?? 90;
  const nombreMes = new Date().toLocaleDateString('es-BO', { month: 'long', timeZone: 'America/La_Paz' });
  const quien = (a: Alarma) => (a.tomada_por ? a.tomada_nombre ?? 'alguien' : null);

  return (
    <>
    <AvisoLectura />
    <div className="alr-pagina">
      <div className="alr-cabecera">
        <div>
          <h1>{MENU_ANTERIOR ? 'Pendientes' : 'Centro de alarmas'}</h1>
          <p className="alr-subtitulo">
            {fecha.charAt(0).toUpperCase() + fecha.slice(1)} · {esperan === 0 ? 'nada espera su intervención' : `${esperan} ${esperan === 1 ? 'espera' : 'esperan'} su intervención`} · actualizado {horaLaPaz(new Date().toISOString())}
          </p>
        </div>
        <FueraOficina activo={fueraActivo} hasta={fueraActivo ? fuera.hasta ?? null : null} />
      </div>
      {fueraActivo && (
        <p className="alr-fuera-aviso" role="status">
          Fuera de oficina{fuera.hasta ? ` hasta el ${fuera.hasta.split('-').reverse().join('/')}` : ''}: el administrador recibe los avisos de «Por decidir» y «Escaladas». Las urgentes suenan a ambos.
        </p>
      )}

      {sinLeer.length > 0 && <p className="aviso-alerta" role="alert">No se pudo leer {sinLeer.join(' ni ')}. Actualice la página en un momento.</p>}

      <div className="alr-cifras">
        {NIVELES.map((n) => (
          <div key={n.id} className={`alr-cifra ${n.id}${porNivel[n.id]! > 0 && n.id === 'urgente' ? ' activa' : ''}`}>
            <span className="alr-numero">{porNivel[n.id]}</span>
            <span className="alr-nombre">{n.titulo}</span>
            <span className="alr-ayuda">{atencionPorNivel[n.id]! > 0 ? `+${atencionPorNivel[n.id]} en atención` : n.ayuda}</span>
          </div>
        ))}
        <div className="alr-cifra resueltas">
          <span className="alr-numero">{resueltasHoy.error ? '—' : hoy.length}</span>
          <span className="alr-nombre">Resueltas hoy</span>
          <span className="alr-ayuda">Se cierran solas al resolverse en su pantalla</span>
        </div>
      </div>

      {avisos && <ActivarAvisos vapid={typeof vapid === 'string' && vapid ? vapid : null} silencio={avisos.silencio} />}

      {mes && (
        <Link href="/reportes/alarmas" className={`alr-mes${mes.pct != null && Math.round(mes.pct * 100) < metaMes ? ' bajo' : ''}`}>
          <span className="alr-mes-rotulo">Tiempo de respuesta · {nombreMes}</span>
          <span><strong>{porcentaje(mes.pct)}</strong> resueltas a tiempo <small>(meta {metaMes} %)</small></span>
          <span>Tiempo típico <strong>{duracion(mes.mediana)}</strong></span>
          <span>Escalaron <strong>{mes.escaladas}</strong></span>
          <span className="alr-mes-ver">Ver reporte</span>
        </Link>
      )}

      <div className="alr-filtros">
        <nav className="alr-segmento" aria-label="Estado">
          {VISTAS.map((x) => {
            const n = x.id === 'abiertas' ? abiertas.length : x.id === 'atencion' ? enAtencion.length : x.id === 'pospuestas' ? pospuestas.length
              : x.id === 'resumen' ? deResumen.length : hoy.length;
            return (
              <Link key={x.id} href={conVista(x.id)} className={vista === x.id ? 'activo' : undefined} aria-current={vista === x.id ? 'page' : undefined}>
                {x.texto} {n}
              </Link>
            );
          })}
        </nav>
        {areas.length > 1 && (
          <nav className="alr-areas" aria-label="Área">
            <Link href={`/pendientes?v=${vista}`} className={!area ? 'activo' : undefined}>Todas las áreas</Link>
            {areas.map((x) => (
              <Link key={x} href={`/pendientes?v=${vista}&area=${x}`} className={area === x ? 'activo' : undefined}>{AREAS[x] ?? x}</Link>
            ))}
          </nav>
        )}
      </div>

      {lista.length === 0 && vista !== 'resumen' ? (
        <div className="alr-vacio">
          <strong>{vista === 'abiertas' ? 'Nada espera su intervención.' : 'No hay alarmas en esta vista.'}</strong>
          <span>Las alarmas aparecen solas cuando algo necesita a gerencia y se cierran cuando se resuelve en su pantalla.</span>
        </div>
      ) : vista === 'resumen' ? (
        <VistaResumen lista={lista} resumen={resumen} hora={horaResumen} quien={quien} />
      ) : vista === 'resueltas' ? (
        <section className="alr-grupo">
          <div className="alr-lista">
            {lista.map((a) => <FilaAlarma key={a.id} alarma={a} tomadaPor={quien(a)} soloLectura />)}
          </div>
        </section>
      ) : (
        NIVELES.map((n) => {
          const delNivel = ordenar(lista.filter((a) => a.nivel === n.id));
          if (delNivel.length === 0) return null;
          return (
            <section key={n.id} className={`alr-grupo ${n.id}`} aria-labelledby={`alr-${n.id}`}>
              <h2 id={`alr-${n.id}`} className="alr-titulo-grupo">
                {n.id === 'decidir' ? 'Por decidir · solo gerencia o administración' : n.id === 'escalada' ? 'Escaladas · su equipo no las atendió a tiempo' : 'Urgente'}
              </h2>
              <div className="alr-lista">
                {delNivel.map((a) => <FilaAlarma key={a.id} alarma={a} tomadaPor={quien(a)} />)}
              </div>
            </section>
          );
        })
      )}

      <p className="alr-nota">
        «Resumen del día» reúne lo que su equipo atiende (camiones, pedidos, producción, tipo de cambio…): no suena. Si su área no lo resuelve en el plazo
        fijado en Catálogos → Alarmas (horario laboral), sube a «Escaladas» y suena. «Abiertas» son las que nadie tomó todavía; las que alguien
        está atendiendo pasan a «En atención». Para recibir avisos con el panel cerrado, active los avisos en este mismo equipo.
      </p>
    </div>
    </>
  );
}

/** Vista «Resumen del día»: la foto de la hora fijada y lo que su equipo tiene abierto ahora, por área. */
function VistaResumen({ lista, resumen, hora, quien }: {
  lista: Alarma[]; resumen: { generado_en: string; datos: ResumenDiario } | null; hora: string; quien: (a: Alarma) => string | null;
}) {
  const porArea = new Map<string, Alarma[]>();
  for (const a of ordenar(lista)) porArea.set(a.area, [...(porArea.get(a.area) ?? []), a]);
  const ayer = resumen?.datos.ayer;
  return (
    <>
      <section className="alr-resumen" aria-labelledby="alr-resumen-titulo">
        <div>
          <h2 id="alr-resumen-titulo">{resumen ? `Resumen de las ${horaLaPaz(resumen.generado_en)}` : `El resumen de hoy sale a las ${hora}`}</h2>
          <p className="alr-ayuda">
            {resumen
              ? 'Foto de lo pendiente a esa hora. Debajo, lo que sigue abierto ahora.'
              : 'Mientras tanto, debajo está lo que su equipo tiene abierto ahora.'}
          </p>
        </div>
        {ayer && (
          <dl className="alr-resumen-cifras">
            <div><dt>Ayer nacieron</dt><dd>{ayer.creadas}</dd></div>
            <div><dt>Se resolvieron</dt><dd>{ayer.resueltas}</dd></div>
            <div><dt>Escalaron</dt><dd>{ayer.escaladas}</dd></div>
            <div><dt>Urgentes</dt><dd>{ayer.urgentes}</dd></div>
          </dl>
        )}
        {resumen && resumen.datos.tipos.length > 0 && (
          <ul className="alr-resumen-tipos">
            {resumen.datos.tipos.map((t) => (
              <li key={t.tipo}>
                <strong>{t.cantidad}</strong> {t.nombre}
                <span className="alr-ayuda"> · {AREAS[t.area] ?? t.area}{t.escaladas > 0 ? ` · ${t.escaladas} escalada${t.escaladas === 1 ? '' : 's'}` : ''}</span>
              </li>
            ))}
          </ul>
        )}
      </section>
      {lista.length === 0 ? (
        <div className="alr-vacio">
          <strong>Su equipo no tiene nada abierto.</strong>
          <span>Aquí aparece lo que cada área atiende; si no lo resuelve a tiempo, sube a «Escaladas».</span>
        </div>
      ) : (
        [...porArea.entries()].map(([area, delArea]) => (
          <section key={area} className="alr-grupo resumen" aria-labelledby={`alr-r-${area}`}>
            <h2 id={`alr-r-${area}`} className="alr-titulo-grupo">{AREAS[area] ?? area} · {delArea.length}</h2>
            <div className="alr-lista">
              {delArea.map((a) => <FilaAlarma key={a.id} alarma={a} tomadaPor={quien(a)} />)}
            </div>
          </section>
        ))
      )}
    </>
  );
}
