import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import AvisoPisoCosto from '@/componentes/AvisoPisoCosto';
import {
  COLUMNAS_COSTO, COMPONENTES_COSTO, ESTADOS_COSTO, leerCosto, leerPisoFrenteCosto, nombreMes, usdT, type CostoCierre,
} from '@/lib/costoCierre';
import PestanasPrecios from '../PestanasPrecios';
import FormularioCostoCierre, { type ValoresIniciales } from './FormularioCostoCierre';
import AccionesCosto from './AccionesCosto';

export const dynamic = 'force-dynamic';

const fecha = (s: string | null) => (s ? new Date(s).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' }) : '');

/**
 * Etapa 2B · Precios → Costo de cierre: Administración Financiera carga el costo del mes por planta y producto,
 * Contabilidad (otra persona de administración) lo concilia y Gerencia lo aprueba y, si quiere, fija el piso FCA nuevo.
 * Solo administración y gerencia (puede_ver_costo_planta).
 */
export default async function PaginaCostoCierre({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostoPlanta) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><p>El costo de cierre lo ven administración y gerencia.</p><Link href="/precios">Volver a Precios</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [{ data: costosData, error }, { data: prodData }, { data: ubiData }, { data: pisoData }, { data: yo }, { count: gerentes }, { count: porAprobar }] = await Promise.all([
    supabase.from('costos_cierre').select(COLUMNAS_COSTO).order('mes', { ascending: false }).order('version', { ascending: false }).limit(300),
    supabase.from('productos').select('id, nombre').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('ubicaciones').select('id, nombre, tipo, activo').eq('tipo', 'fabrica').order('nombre'),
    supabase.rpc('piso_frente_costo'),
    supabase.auth.getUser(),
    supabase.from('usuarios').select('id', { count: 'exact', head: true }).eq('activo', true).contains('perfiles', ['gerencia']),
    supabase.from('precios_propuestas').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente'),
  ]);
  const cabecera = (
    <div className="cabecera-pagina">
      <div>
        <h1>Costos y presupuestos</h1>
        <p className="ayuda"><strong>Costo parcial.</strong> Costo de cierre de cada mes por planta y producto, en USD por tonelada. Lo carga Administración Financiera, lo concilia Contabilidad y lo aprueba Gerencia. Un costo aprobado queda fijo: para corregirlo se carga una versión nueva del mismo mes.</p>
      </div>
      {permisos.esAdmin && <div className="botones"><Link className="boton" href="/precios/costo-cierre?nuevo=1#carga-costo">+ Cargar costo</Link></div>}
    </div>
  );
  if (error) {
    return (
      <>
      <AvisoLectura />
      <div className="pagina-pedidos pagina-precios">
        {cabecera}
        <PestanasPrecios activa="costo" porAprobar={porAprobar ?? 0} edita={permisos.autorizaPrecios} veCosto />
        <div className="mensaje-error">No se pudo leer el costo de cierre: {error.message.includes('does not exist') ? 'esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div>
      </div>
      </>
    );
  }
  const costos = ((costosData ?? []) as unknown as Record<string, unknown>[]).map(leerCosto);
  const productos = (prodData ?? []) as { id: string; nombre: string }[];
  const plantas = ((ubiData ?? []) as { id: string; nombre: string; activo: boolean }[]).filter((u) => u.activo);
  const pisoCosto = ((pisoData ?? []) as Record<string, unknown>[]).map(leerPisoFrenteCosto);
  const miId = yo?.user?.id ?? null;
  const esGerencia = permisos.perfiles.includes('gerencia');
  const adminSinGerencia = permisos.esAdmin && !esGerencia && (gerentes ?? 0) === 0;

  const nombreProducto = new Map(productos.map((p) => [p.id, p.nombre]));
  const nombrePlanta = new Map(plantas.map((p) => [p.id, p.nombre]));
  const ids = [...new Set(costos.flatMap((c) => [c.cargado_por, c.conciliado_por, c.aprobado_por, c.devuelto_por]).filter(Boolean))] as string[];
  const faltanProd = [...new Set(costos.map((c) => c.producto_id).filter((id) => !nombreProducto.has(id)))];
  const faltanLugar = [...new Set(costos.map((c) => c.lugar_id).filter((id) => !nombrePlanta.has(id)))];
  const [{ data: usData }, { data: pExtra }, { data: lExtra }] = await Promise.all([
    ids.length ? supabase.from('usuarios').select('id, nombre').in('id', ids) : Promise.resolve({ data: [] }),
    faltanProd.length ? supabase.from('productos').select('id, nombre').in('id', faltanProd) : Promise.resolve({ data: [] }),
    faltanLugar.length ? supabase.from('ubicaciones').select('id, nombre').in('id', faltanLugar) : Promise.resolve({ data: [] }),
  ]);
  for (const p of (pExtra ?? []) as { id: string; nombre: string }[]) nombreProducto.set(p.id, p.nombre);
  for (const p of (lExtra ?? []) as { id: string; nombre: string }[]) nombrePlanta.set(p.id, p.nombre);
  const nombres = new Map(((usData ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre ?? 'Usuario']));
  const quien = (id: string | null, en: string | null) => (id ? `${nombres.get(id) ?? 'Usuario'} · ${fecha(en)}` : '—');

  const seleccionado = sp.ver ? costos.find((c) => c.id === sp.ver) ?? null : null;
  // Piso FCA (o EXW) vigente hoy en la planta del costo elegido (para gerencia al aprobar).
  let piso: { valor: number | null; incoterm: string | null; lista: number | null } | null = null;
  if (seleccionado && seleccionado.estado === 'conciliado') {
    for (const regla of ['FCA', 'EXW']) {
      const { data: v } = await supabase.rpc('precio_vigente', { p_producto: seleccionado.producto_id, p_incoterm: regla, p_lugar: seleccionado.lugar_id, p_fecha: hoy }).maybeSingle();
      const pv = v as { precio_piso: number | null; precio_lista: number | null } | null;
      if (pv && (pv.precio_piso != null || pv.precio_lista != null)) {
        piso = { valor: pv.precio_piso != null ? Number(pv.precio_piso) : null, incoterm: regla, lista: pv.precio_lista != null ? Number(pv.precio_lista) : null };
        break;
      }
    }
  }

  // Formulario: nuevo, o corrección del borrador propio / versión devuelta / versión nueva de un aprobado.
  const base = sp.editar ? costos.find((c) => c.id === sp.editar) ?? null : null;
  const mostrarCarga = permisos.esAdmin && (sp.nuevo === '1' || !!base);
  const mesPorDefecto = hoy.slice(0, 7);
  const inicial: ValoresIniciales = base
    ? {
      producto: base.producto_id, lugar: base.lugar_id, mes: base.mes.slice(0, 7),
      componentes: Object.fromEntries(COMPONENTES_COSTO.map(([k]) => [k, base[k]])), toneladas: base.toneladas_mes, tipo_cambio: base.tipo_cambio,
      nota: base.estado === 'aprobado' ? '' : base.nota ?? '',
    }
    : { producto: productos.length === 1 ? productos[0]!.id : '', lugar: plantas.length === 1 ? plantas[0]!.id : '', mes: mesPorDefecto, componentes: {}, toneladas: null, tipo_cambio: null, nota: '' };

  const pasoDe = (c: CostoCierre): 'conciliar' | 'aprobar' | null => {
    if (c.estado === 'borrador' && permisos.esAdmin && c.cargado_por !== miId) return 'conciliar';
    if (c.estado === 'conciliado' && (esGerencia || adminSinGerencia)) return 'aprobar';
    return null;
  };
  const vigentes = costos.filter((c) => c.estado === 'aprobado');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-precios">
      {cabecera}
      <PestanasPrecios activa="costo" porAprobar={porAprobar ?? 0} edita={permisos.autorizaPrecios} veCosto />

      <div className="cifras-pedidos cifras-precios" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Costos aprobados vigentes</span>
          <strong>{vigentes.length}</strong>
          <span className="cifra-detalle">{vigentes[0] ? `Último: ${nombreMes(vigentes[0].mes)}` : 'Aún no hay costo aprobado'}</span>
        </div>
        <div className={`cifra-pedido${costos.some((c) => c.estado === 'borrador') ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Por conciliar</span>
          <strong>{costos.filter((c) => c.estado === 'borrador').length}</strong>
          <span className="cifra-detalle">Contabilidad, otra persona de administración</span>
        </div>
        <div className={`cifra-pedido${costos.some((c) => c.estado === 'conciliado') ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Por aprobar</span>
          <strong>{costos.filter((c) => c.estado === 'conciliado').length}</strong>
          <span className="cifra-detalle">Gerencia</span>
        </div>
      </div>

      <AvisoPisoCosto filas={pisoCosto} enlace={false} />

      {mostrarCarga && (
        <section className="tarjeta" id="carga-costo">
          <h2>{base ? (base.estado === 'aprobado' ? `Versión nueva de ${nombreMes(base.mes)}` : `Corregir ${nombreMes(base.mes)} · versión ${base.version}`) : 'Cargar costo de cierre'}</h2>
          {base?.estado === 'aprobado' && <p className="ayuda">El costo aprobado queda fijo. Esta versión nueva lo reemplaza cuando Gerencia la apruebe.</p>}
          {base?.estado === 'devuelto' && base.comentario_devolucion && <p className="aviso-suave">Devuelto: {base.comentario_devolucion}</p>}
          <FormularioCostoCierre key={base?.id ?? 'nuevo'} productos={productos} plantas={plantas} inicial={inicial} />
        </section>
      )}

      {seleccionado && (
        <section className="tarjeta" id="detalle-costo">
          <div className="cabecera-comercial">
            <div>
              <h2>{nombreProducto.get(seleccionado.producto_id) ?? 'Producto'} · {nombrePlanta.get(seleccionado.lugar_id) ?? 'Planta'} · {nombreMes(seleccionado.mes)}</h2>
              <p className="ayuda">Versión {seleccionado.version} · {ESTADOS_COSTO[seleccionado.estado]}</p>
            </div>
            <Link href="/precios/costo-cierre">Cerrar</Link>
          </div>
          <div className="tabla-desplazable">
            <table className="tabla-netback">
              <tbody>
                {COMPONENTES_COSTO.map(([k, nombre]) => <tr key={k}><th scope="row">{nombre}</th><td>{usdT(seleccionado[k])}</td></tr>)}
                <tr><th scope="row">Costo de cierre</th><td><strong>{usdT(seleccionado.costo_usd_t)}</strong> por tonelada</td></tr>
                <tr><th scope="row">Toneladas del mes</th><td>{seleccionado.toneladas_mes != null ? `${seleccionado.toneladas_mes.toLocaleString('es-BO')} t` : '—'}</td></tr>
                <tr><th scope="row">Tipo de cambio usado</th><td>{seleccionado.tipo_cambio != null ? `${seleccionado.tipo_cambio.toLocaleString('es-BO')} Bs/USD` : '—'}</td></tr>
                {seleccionado.nota && <tr><th scope="row">Nota</th><td>{seleccionado.nota}</td></tr>}
                <tr><th scope="row">Cargó</th><td>{quien(seleccionado.cargado_por, seleccionado.cargado_en)}</td></tr>
                <tr><th scope="row">Concilió</th><td>{quien(seleccionado.conciliado_por, seleccionado.conciliado_en)}</td></tr>
                <tr><th scope="row">Aprobó</th><td>{quien(seleccionado.aprobado_por, seleccionado.aprobado_en)}{seleccionado.motivo_aprobacion ? ` · ${seleccionado.motivo_aprobacion}` : ''}</td></tr>
                {seleccionado.devuelto_por && <tr><th scope="row">Devuelto</th><td>{quien(seleccionado.devuelto_por, seleccionado.devuelto_en)}{seleccionado.comentario_devolucion ? ` · ${seleccionado.comentario_devolucion}` : ''}</td></tr>}
              </tbody>
            </table>
          </div>
          {(() => {
            const paso = pasoDe(seleccionado);
            if (paso) return <AccionesCosto id={seleccionado.id} paso={paso} costo={seleccionado.costo_usd_t} piso={piso} pideMotivo={paso === 'aprobar' && !esGerencia} />;
            if (seleccionado.estado === 'borrador' && seleccionado.cargado_por === miId) return <p className="ayuda">Lo cargó usted: lo concilia otra persona de administración. <Link href={`/precios/costo-cierre?editar=${seleccionado.id}#carga-costo`}>Corregir</Link></p>;
            if (seleccionado.estado === 'devuelto' && permisos.esAdmin) return <p className="ayuda"><Link href={`/precios/costo-cierre?editar=${seleccionado.id}#carga-costo`}>Corregir y volver a enviar</Link></p>;
            if (seleccionado.estado === 'aprobado' && permisos.esAdmin) return <p className="ayuda"><Link href={`/precios/costo-cierre?editar=${seleccionado.id}#carga-costo`}>Cargar una versión nueva de este mes</Link></p>;
            if (seleccionado.estado === 'conciliado') return <p className="ayuda">Espera la aprobación de gerencia.</p>;
            return null;
          })()}
        </section>
      )}

      <section className="tarjeta tarjeta-tabla-pedidos">
        {costos.length === 0 ? (
          <p className="vacio-pedidos">Aún no hay costos de cierre. El primero lo carga Administración Financiera a fin de mes.</p>
        ) : (
          <div className="tabla-desplazable">
            <table className="tabla-cotizado tabla-costo-cierre">
              <thead><tr><th>Mes</th><th>Planta</th><th>Producto</th><th>Versión</th><th>Costo USD/t</th><th>Estado</th><th>Cargó</th><th>Concilió</th><th>Aprobó</th><th><span className="solo-lector">Acción</span></th></tr></thead>
              <tbody>
                {costos.map((c) => (
                  <tr key={c.id} className={c.estado === 'reemplazado' ? 'fila-apagada' : undefined}>
                    <th scope="row">{nombreMes(c.mes)}</th>
                    <td>{nombrePlanta.get(c.lugar_id) ?? '—'}</td>
                    <td>{nombreProducto.get(c.producto_id) ?? '—'}</td>
                    <td>{c.version}</td>
                    <td>{usdT(c.costo_usd_t)}</td>
                    <td><span className={`etiqueta-costo etiqueta-costo-${c.estado}`}>{ESTADOS_COSTO[c.estado]}</span></td>
                    <td>{quien(c.cargado_por, c.cargado_en)}</td>
                    <td>{c.estado === 'devuelto' && c.devuelto_por && !c.conciliado_por ? `Devolvió ${quien(c.devuelto_por, c.devuelto_en)}` : quien(c.conciliado_por, c.conciliado_en)}</td>
                    <td>{quien(c.aprobado_por, c.aprobado_en)}</td>
                    <td><Link href={`/precios/costo-cierre?ver=${c.id}#detalle-costo`}>{pasoDe(c) === 'conciliar' ? 'Conciliar' : pasoDe(c) === 'aprobar' ? 'Aprobar' : 'Ver'}</Link></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
    </>
  );
}
