import { avisoConteoAbierto } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import PestanasLotes from '../PestanasLotes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoHora } from '@/lib/tipos';
import { formatoKg } from '@/lib/lotes';
import { nombreMotivo, saldoTexto, TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import type { UltimoSaco } from '@/lib/ultimoSaco';
import UltimosBultos from './UltimosBultos';
import SalidasEspeciales, { type SalidaPedida } from './SalidasEspeciales';
import { aprobarAjusteLote, rechazarAjusteLote } from '../acciones';

export const dynamic = 'force-dynamic';

type Estado = 'pendiente' | 'aprobada' | 'rechazada';
type Fila = {
  id: string; clase: 'ajuste' | 'correccion'; corrige_id: string | null; motivo_tipo: string | null; unidades: number | null; kg: number;
  motivo: string; limite_kg: number; estado: Estado; solicitado_en: string; resuelto_en: string | null; nota: string | null;
  lote: { id: string; codigo: string; nave: string | null; presentacion: string; saldo_kg: number; saldo_unidades: number | null; kg_producidos: number; producto: { nombre: string } | null } | null;
  solicitante: { nombre: string } | null; resolvio: { nombre: string } | null;
  original: { tipo: string; motivo_tipo: string | null; kg: number; unidades: number | null; motivo: string | null; creado_en: string; usuario: { nombre: string } | null } | null;
};

const PESTANAS: { id: Estado; nombre: string }[] = [
  { id: 'pendiente', nombre: 'Por aprobar' },
  { id: 'aprobada', nombre: 'Aprobados' },
  { id: 'rechazada', nombre: 'Rechazados' },
];

const signo = (presentacion: string, unidades: number | null, kg: number) =>
  `${kg > 0 ? '+' : '−'}${saldoTexto(presentacion, unidades == null ? null : Math.abs(unidades), Math.abs(kg))}`;

/** L1: ajustes y correcciones de lotes sobre el límite (1.000 kg o 2 %). Aprueban gerencia o el administrador. */
export default async function AjustesPorAprobar({ searchParams }: { searchParams: Promise<{ estado?: string }> }) {
  const enConteo = await avisoConteoAbierto('Ajustes por aprobar');
  if (enConteo) return enConteo;
  const { estado: e } = await searchParams;
  const estado: Estado = e === 'aprobada' || e === 'rechazada' ? e : 'pendiente';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { count: nPend }, ultimos, conBultos, ops, conSaldo] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('ajustes_lote_solicitudes')
      .select(`id, clase, corrige_id, motivo_tipo, unidades, kg, motivo, limite_kg, estado, solicitado_en, resuelto_en, nota,
        lote:lotes_producidos!ajustes_lote_solicitudes_lote_id_fkey(id, codigo, nave, presentacion, saldo_kg, saldo_unidades, kg_producidos, producto:productos(nombre)),
        solicitante:usuarios!ajustes_lote_solicitudes_solicitado_por_fkey(nombre),
        resolvio:usuarios!ajustes_lote_solicitudes_resuelto_por_fkey(nombre),
        original:movimientos_lote!ajustes_lote_solicitudes_corrige_id_fkey(tipo, motivo_tipo, kg, unidades, motivo, creado_en, usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre))`)
      .eq('estado', estado).order(estado === 'pendiente' ? 'solicitado_en' : 'resuelto_en', { ascending: estado === 'pendiente' }).limit(100),
    supabase.from('ajustes_lote_solicitudes').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente'),
    // Una base sin 20280821000200 no la tiene: la sección no aparece.
    supabase.rpc('saco_lista'),
    supabase.from('lotes_producidos').select('id, codigo, presentacion, saldo_unidades, producto:productos(nombre)').gt('saldo_unidades', 0).neq('presentacion', 'granel').order('codigo').limit(1000),
    supabase.rpc('alm_operaciones_ver'),
    supabase.from('lotes_producidos').select('id, codigo, presentacion, producto:productos(nombre)').gt('saldo_kg', 0).is('silo_id', null).order('codigo').limit(1000),
  ]);
  // Quien no entra a Operaciones internas no recibe esta sección.
  const salidas = ops.error ? null : ops.data as { salidas: SalidaPedida[]; autoriza: boolean; yo: string | null } | null;
  const filas = (data ?? []) as unknown as Fila[];

  // Ajustes y correcciones de cada lote en los últimos 30 días (contexto para decidir).
  const lotes = [...new Set(filas.map((f) => f.lote?.id).filter(Boolean))] as string[];
  const desde = new Date(Date.now() - 30 * 86400000).toISOString();
  const { data: recientes } = estado === 'pendiente' && lotes.length
    ? await supabase.from('movimientos_lote').select('lote_id, kg').in('lote_id', lotes).in('tipo', ['ajuste', 'correccion']).gte('creado_en', desde)
    : { data: [] };
  const historial = new Map<string, { n: number; neto: number }>();
  for (const r of (recientes ?? []) as { lote_id: string; kg: number }[]) {
    const h = historial.get(r.lote_id) ?? { n: 0, neto: 0 };
    h.n += 1; h.neto += Number(r.kg);
    historial.set(r.lote_id, h);
  }

  // Lotes con bultos en planta que todavía no declararon el último: solo para quien registra lotes.
  const ultimosSacos = ultimos.error ? [] : ((ultimos.data ?? []) as UltimoSaco[]);
  const declarados = new Set(ultimosSacos.map((u) => u.lote_id));
  const porDeclarar = ultimos.error || !permisos.registraLotes ? []
    : ((conBultos.data ?? []) as unknown as { id: string; codigo: string; presentacion: string; saldo_unidades: number; producto: { nombre: string } | null }[])
      .filter((l) => !declarados.has(l.id)).map((l) => ({ ...l, producto: l.producto?.nombre ?? '—' }));

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta pagina-ajustes-lote">
      <p className="migas"><Link href="/lotes">Lotes</Link> / Ajustes por aprobar</p>
      <h1>Ajustes de lotes por aprobar</h1>
      <PestanasLotes activa="ajustes" />
      <p className="detalle">Ajustes y correcciones que superan 1.000 kg o el 2 % del lote, lo que sea menor. No mueven el saldo hasta que gerencia o el administrador los aprueban.</p>
      <nav className="pestanas pestanas-lotes" aria-label="Estado">
        {PESTANAS.map((p) => (
          <Link key={p.id} href={p.id === 'pendiente' ? '/lotes/ajustes' : `/lotes/ajustes?estado=${p.id}`} className={p.id === estado ? 'activa' : undefined}
            aria-current={p.id === estado ? 'page' : undefined}>
            {p.nombre}{p.id === 'pendiente' && nPend ? ` (${nPend})` : ''}
          </Link>
        ))}
      </nav>
      {error && <p className="mensaje-error" role="alert">No se pudieron leer las solicitudes: {detalleError(error)}</p>}
      {!error && filas.length === 0 && (
        <p className="vacio-kx">{estado === 'pendiente' ? 'No hay ajustes esperando aprobación.' : 'Todavía no hay solicitudes en esta lista.'}</p>
      )}
      <div className="lista-solicitudes-ajuste">
        {filas.map((f) => {
          const l = f.lote;
          const pres = l?.presentacion ?? 'granel';
          const h = l ? historial.get(l.id) : undefined;
          const pct = l && Number(l.kg_producidos) > 0 ? (Math.abs(Number(f.kg)) / Number(l.kg_producidos)) * 100 : 0;
          const despues = l ? Number(l.saldo_kg) + Number(f.kg) : 0;
          return (
            <article key={f.id} className={`solicitud-ajuste ${f.estado}`}>
              <div className="solicitud-cabeza">
                <div>
                  <p className="solicitud-tipo">
                    {f.clase === 'ajuste' ? `Ajuste · ${nombreMotivo(f.motivo_tipo)}` : 'Corrección'}
                    {f.original && ` · anula el ${(TIPOS_MOVIMIENTO[f.original.tipo] ?? f.original.tipo).toLowerCase()} del ${formatoHora(f.original.creado_en)}`}
                  </p>
                  <h2>{l ? <Link href={`/lotes/${l.id}`}>{l.codigo}</Link> : '—'} · {l?.producto?.nombre ?? '—'}{l?.nave && ` · Nave ${l.nave}`}</h2>
                  <p className="detalle">Pidió {f.solicitante?.nombre ?? '—'} · {formatoHora(f.solicitado_en)} · «{f.motivo}»</p>
                  {f.original && (
                    <p className="detalle">Original: {TIPOS_MOVIMIENTO[f.original.tipo] ?? f.original.tipo}{f.original.motivo_tipo && ` · ${nombreMotivo(f.original.motivo_tipo)}`} · {signo(pres, f.original.unidades, Number(f.original.kg))}{f.original.motivo && ` · «${f.original.motivo}»`} · {f.original.usuario?.nombre ?? '—'}</p>
                  )}
                  {f.estado !== 'pendiente' && (
                    <p className="detalle">{f.estado === 'aprobada' ? 'Aprobó' : 'Rechazó'} {f.resolvio?.nombre ?? '—'} · {f.resuelto_en ? formatoHora(f.resuelto_en) : ''}{f.nota && ` · «${f.nota}»`}</p>
                  )}
                </div>
                <strong className={`solicitud-kg ${Number(f.kg) < 0 ? 'texto-rojo' : 'texto-verde'}`}>{signo(pres, f.unidades, Number(f.kg))}</strong>
              </div>
              {f.estado === 'pendiente' && l && (
                <div className="kx-cifras solicitud-cifras">
                  <div className="kx-cifra"><span>Saldo hoy</span><strong>{formatoKg(Number(l.saldo_kg))}</strong><small>{saldoTexto(pres, l.saldo_unidades, Number(l.saldo_kg))}</small></div>
                  <div className="kx-cifra"><span>Si aprueba</span><strong className={despues < 0 ? 'texto-rojo' : undefined}>{formatoKg(despues)}</strong>{despues < 0 && <small className="texto-rojo">No alcanza el saldo</small>}</div>
                  <div className="kx-cifra"><span>Del lote</span><strong>{pct.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %</strong><small>límite {formatoKg(Number(f.limite_kg))}</small></div>
                  <div className={`kx-cifra ajuste${h && h.n > 0 ? ' con-ajustes' : ''}`}><span>Ajustes del lote, 30 días</span><strong>{h?.n ?? 0}</strong><small>neto {h ? `${h.neto >= 0 ? '+' : '−'}${formatoKg(Math.abs(h.neto))}` : '0 kg'}</small></div>
                </div>
              )}
              {f.estado === 'pendiente' && (
                <div className="solicitud-acciones no-imprimir">
                  {l && <Link href={`/lotes/movimientos/general?lote=${encodeURIComponent(l.codigo)}&desde=${f.solicitado_en.slice(0, 8)}01`}>Ver movimientos del lote</Link>}
                  {permisos.apruebaAjustesLote ? (
                    <div className="solicitud-botones">
                      <details className="agregar agregar-boton">
                        <summary>Rechazar…</summary>
                        <FormularioAccion accion={rechazarAjusteLote.bind(null, f.id)} boton="Rechazar" cancelar clase="form-ajuste">
                          <label>¿Por qué se rechaza? <Req />
                            <textarea name="nota" required minLength={5} maxLength={300} rows={2} placeholder="Se avisa a quien lo pidió" />
                          </label>
                        </FormularioAccion>
                      </details>
                      <FormularioAccion accion={aprobarAjusteLote.bind(null, f.id)} boton="Aprobar" clase="form-aprobar-ajuste"><span hidden /></FormularioAccion>
                    </div>
                  ) : <span className="detalle">Lo aprueba gerencia o el administrador.</span>}
                </div>
              )}
            </article>
          );
        })}
      </div>
    </section>
    {salidas && <div className="tarjeta"><SalidasEspeciales salidas={salidas.salidas} yo={salidas.yo} autoriza={salidas.autoriza} pide={permisos.registraLotes}
      lotes={((conSaldo.data ?? []) as unknown as { id: string; codigo: string; presentacion: string; producto: { nombre: string } | null }[]).map((l) => ({ id: l.id, codigo: l.codigo, producto: l.producto?.nombre ?? '—', granel: l.presentacion === 'granel' }))} /></div>}
    <UltimosBultos lista={ultimosSacos} lotes={porDeclarar} concilia={permisos.apruebaAjustesLote} pide={permisos.registraLotes} />
    </>
  );
}
