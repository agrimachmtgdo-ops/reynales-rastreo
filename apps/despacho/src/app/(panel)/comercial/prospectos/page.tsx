import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import {
  COLUMNAS_PROSPECTO, DIAS_AVISO, ETAPAS, FILTROS_PROSPECTOS, MOTIVOS, claseEtapa, claseTemperatura, diasDesde, esAbierto,
  nombreEtapa, nombreOrigen, nombreTemperatura, telefonoLegible, type FiltroProspectos, type Prospecto,
} from '@/lib/prospectos';
import { cuandoTarea } from '@/lib/tareas';
import { tomarProspecto } from './acciones';
import BotonCotizar from './BotonCotizar';

export const dynamic = 'force-dynamic';

const ETIQUETA_FILTRO: Record<FiltroProspectos, string> = { mios: 'Míos', sinasignar: 'Sin asignar', todos: 'Todos', quietos: 'Sin movimiento' };

/** Prospectos (W3a, diseño «W3 - prospectos lista»): embudo, filtros y lista con «Cotizar» y «Tomar». */
export default async function PaginaProspectos({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: claims }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getClaims()]);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Prospectos</h1><p>Los prospectos solo los ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const yo = claims?.claims.sub ?? '';
  const [{ data, error }, { data: prods }, { data: equipoData }, { data: contactos }, { data: tareasData }] = await Promise.all([
    completas((d, h) => supabase.from('prospectos').select(COLUMNAS_PROSPECTO).order('movimiento_en', { ascending: false }).order('id').range(d, h)),
    supabase.from('productos').select('id, nombre'),
    supabase.rpc('wa_equipo'),
    completas((d, h) => supabase.from('prospectos_contactos').select('prospecto_id, telefono, nombre').eq('principal', true).order('prospecto_id').range(d, h)),
    // Próximo paso (W3c): la primera tarea pendiente de cada prospecto. Sin la migración W3c viene vacío.
    completas((d, h) => supabase.from('tareas_comerciales').select('prospecto_id, titulo, vence_en').eq('estado', 'pendiente')
      .not('prospecto_id', 'is', null).order('vence_en').order('id').range(d, h)),
  ]);
  if (error) {
    const falta = error.message.includes('does not exist') || error.message.includes('Could not find');
    return <><AvisoLectura /><section className="tarjeta"><h1>Prospectos</h1><div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div></section></>;
  }
  const todos = (data ?? []) as Prospecto[];
  const producto = new Map(((prods ?? []) as { id: string; nombre: string }[]).map((p) => [p.id, p.nombre]));
  const equipo = new Map(((equipoData ?? []) as { id: string; nombre: string }[]).map((m) => [m.id, m.nombre]));
  const principal = new Map(((contactos ?? []) as { prospecto_id: string; telefono: string | null; nombre: string }[]).map((c) => [c.prospecto_id, c]));
  const proximo = new Map<string, { titulo: string; vence_en: string }>();
  for (const t of (tareasData ?? []) as { prospecto_id: string; titulo: string; vence_en: string }[]) {
    if (!proximo.has(t.prospecto_id)) proximo.set(t.prospecto_id, t);
  }
  const ahora = Date.now();
  const quieto = (p: Prospecto) => esAbierto(p.estado) && diasDesde(p.movimiento_en, ahora) >= DIAS_AVISO;
  const mesActual = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' }).slice(0, 7);
  const delMes = (p: Prospecto) => new Date(p.estado_desde).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' }).slice(0, 7) === mesActual;

  const pordefecto: FiltroProspectos = permisos.esComercial ? 'mios' : 'todos';
  const ver: FiltroProspectos = FILTROS_PROSPECTOS.includes(sp.ver as FiltroProspectos) ? (sp.ver as FiltroProspectos) : pordefecto;
  const q = (sp.q ?? '').trim().toLowerCase();
  const qDig = q.replace(/\D/g, '');
  const enCurso = todos.filter((p) => p.estado !== 'ganado' && p.estado !== 'perdido');
  const cuenta: Record<FiltroProspectos, number> = {
    mios: enCurso.filter((p) => p.comercial_id === yo).length,
    sinasignar: enCurso.filter((p) => !p.comercial_id).length,
    todos: todos.length,
    quietos: todos.filter(quieto).length,
  };
  const lista = (ver === 'todos' ? todos : ver === 'quietos' ? todos.filter(quieto) : ver === 'mios' ? enCurso.filter((p) => p.comercial_id === yo) : enCurso.filter((p) => !p.comercial_id))
    .filter((p) => {
      if (!q) return true;
      const k = principal.get(p.id);
      return (p.empresa ?? '').toLowerCase().includes(q) || (k?.nombre ?? '').toLowerCase().includes(q)
        || (qDig.length >= 4 && ((p.nit ?? '').replace(/\D/g, '').includes(qDig) || (k?.telefono ?? '').includes(qDig)));
    })
    .sort((a, b) => Number(quieto(b)) - Number(quieto(a)) || b.movimiento_en.localeCompare(a.movimiento_en));

  // Tarjetas del embudo.
  const por = (e: string) => todos.filter((p) => p.estado === e);
  const semana = (p: Prospecto) => diasDesde(p.creado_en, ahora) < 7;
  const camionesCalificados = por('calificado').reduce((s, p) => s + Number(p.camiones_mes ?? 0), 0);
  const ganadosMes = por('ganado').filter(delMes);
  const perdidosMes = por('perdido').filter(delMes);
  const motivosMes = MOTIVOS.map((m) => ({ ...m, n: perdidosMes.filter((p) => p.motivo_perdido === m.id).length })).filter((m) => m.n > 0);
  const tarjetas = [
    { id: 'nuevo', n: por('nuevo').length, pie: `${por('nuevo').filter(semana).length} de esta semana` },
    { id: 'contactado', n: por('contactado').length, pie: `${por('contactado').filter(quieto).length} sin movimiento ${DIAS_AVISO} días` },
    { id: 'calificado', n: por('calificado').length, pie: `${camionesCalificados.toLocaleString('es-BO')} camiones/mes en total` },
    { id: 'cotizado', n: por('cotizado').length, pie: 'Ya son clientes' },
  ];
  const enlace = (f: FiltroProspectos) => `/comercial/prospectos?ver=${f}${q ? `&q=${encodeURIComponent(q)}` : ''}`;

  return (
    <>
    <AvisoLectura />
    <div className="pros-pagina">
      <div className="pros-cabecera">
        <div>
          <p className="wa-migas">Comercial › Prospectos</p>
          <h1>Prospectos</h1>
          <p className="wa-subtitulo">Empresas interesadas que todavía no compran. Al pulsar «Cotizar» pasan a cliente con sus datos ya llenos.</p>
        </div>
        <div className="pros-cabecera-acciones">
          <form className="pros-buscar" action="/comercial/prospectos">
            <input type="hidden" name="ver" value={ver} />
            <input type="search" name="q" defaultValue={sp.q ?? ''} placeholder="Buscar empresa, teléfono o NIT" aria-label="Buscar prospecto" />
          </form>
          <Link className="boton" href="/comercial/prospectos/nuevo">+ Nuevo prospecto</Link>
        </div>
      </div>

      <div className="pros-embudo">
        {tarjetas.map((t) => (
          <div key={t.id} className={`pros-etapa${t.id === 'nuevo' ? ' destacada' : ''}`}>
            <span>{nombreEtapa(t.id)}</span><strong>{t.n}</strong><small>{t.pie}</small>
          </div>
        ))}
        <div className="pros-etapa ganado"><span>Ganado (mes)</span><strong>{ganadosMes.length}</strong><small>Primer pedido registrado</small></div>
        <div className="pros-etapa perdido">
          <span>Perdido (mes)</span><strong>{perdidosMes.length}</strong>
          <small>{motivosMes.length ? motivosMes.map((m) => `${m.n} ${m.nombre.toLowerCase()}`).join(' · ') : 'Ninguno este mes'}</small>
        </div>
      </div>

      <nav className="wa-filtros pros-filtros" aria-label="Filtrar prospectos">
        {FILTROS_PROSPECTOS.map((f) => (
          <Link key={f} href={enlace(f)} className={`${ver === f ? 'activo' : ''}${f === 'quietos' ? ' rojo' : ''}`} aria-current={ver === f ? 'page' : undefined}>
            {ETIQUETA_FILTRO[f]} · {cuenta[f]}
          </Link>
        ))}
      </nav>

      {lista.length === 0 ? (
        <section className="tarjeta pros-vacio">
          <p>{todos.length === 0
            ? 'Todavía no hay prospectos. Créelos con «Nuevo prospecto» o desde una conversación de WhatsApp («Prospecto rápido»).'
            : 'No hay prospectos con este filtro.'}</p>
        </section>
      ) : (
        <div className="pros-tabla" role="table" aria-label="Prospectos">
          <div className="pros-fila pros-titulos" role="row">
            <span role="columnheader">Empresa</span><span role="columnheader">Producto · volumen</span><span role="columnheader">Estado</span>
            <span role="columnheader">Temperatura</span><span role="columnheader">Responsable</span><span role="columnheader">Próximo paso</span>
          </div>
          {lista.map((p) => {
            const k = principal.get(p.id);
            const dias = diasDesde(p.movimiento_en, ahora);
            const lugar = [p.pais, p.ciudad, p.origen === 'whatsapp' ? 'desde WhatsApp' : nombreOrigen(p.origen).toLowerCase()].filter(Boolean).join(' · ');
            return (
              <div key={p.id} className={`pros-fila${quieto(p) ? ' quieto' : ''}`} role="row">
                <div role="cell" className="pros-empresa">
                  <Link href={`/comercial/prospectos/${p.id}`}>{p.empresa ?? (telefonoLegible(k?.telefono) || k?.nombre || 'Prospecto sin empresa')}</Link>
                  <small>{lugar}{p.empresa ? '' : ' · sin empresa todavía'}</small>
                </div>
                <div role="cell">
                  {p.producto_id ? <span>{producto.get(p.producto_id) ?? 'Producto'}</span> : <span className="gris">Sin definir</span>}
                  {(p.camiones_mes != null || p.incoterm) && <small>{[p.camiones_mes != null ? `${String(p.camiones_mes).replace('.', ',')} camiones/mes` : null, p.incoterm].filter(Boolean).join(' · ')}</small>}
                </div>
                <div role="cell"><span className={`pros-pildora ${claseEtapa(p.estado)}`}>{nombreEtapa(p.estado)}</span></div>
                <div role="cell"><span className={`pros-pildora ${claseTemperatura(p.temperatura)}`}>{nombreTemperatura(p.temperatura)}</span></div>
                <div role="cell">{p.comercial_id ? (equipo.get(p.comercial_id) ?? 'Otro usuario').split(' ')[0] : <span className="gris">Sin asignar</span>}</div>
                <div role="cell" className="pros-paso">
                  {proximo.has(p.id) && p.estado !== 'perdido' && p.estado !== 'ganado' ? (() => {
                    const t = proximo.get(p.id)!;
                    const vencida = new Date(t.vence_en).getTime() < ahora;
                    return <span className={vencida ? 'rojo' : ''}><strong>{vencida ? '⚠ ' : ''}{cuandoTarea(t.vence_en)}</strong> · {t.titulo}</span>;
                  })() : quieto(p)
                    ? <strong className="rojo">⚠ {dias} días sin movimiento</strong>
                    : <span className="gris">{p.estado === 'perdido' ? `Perdido · ${dias === 0 ? 'hoy' : `hace ${dias} d`}` : p.estado === 'ganado' ? 'Ya compra' : dias === 0 ? 'Movido hoy' : `Último movimiento hace ${dias} d`}</span>}
                  {!p.comercial_id && esAbierto(p.estado)
                    ? <form action={tomarProspecto}><input type="hidden" name="id" value={p.id} /><button className="boton secundario boton-chico">Tomar</button></form>
                    : p.empresa && (p.estado === 'calificado' || p.estado === 'contactado') ? <BotonCotizar id={p.id} chico /> : null}
                </div>
              </div>
            );
          })}
        </div>
      )}
      <p className="wa-ayuda">Orden: primero los que llevan {DIAS_AVISO} días o más sin movimiento, después el resto por último movimiento. Perdidos y ganados se ven con «Todos». A los 60 días sin movimiento pasan solos a «Perdido: sin respuesta». «Próximo paso» es la primera tarea pendiente del prospecto (Comercial → Mis tareas).</p>
      <p className="wa-ayuda">Etapas: {ETAPAS.map((e) => e.nombre).join(' → ')}.</p>
    </div>
    </>
  );
}
