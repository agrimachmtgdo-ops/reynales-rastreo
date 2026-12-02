import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { formatoKg, nombrePresentacion } from '@/lib/lotes';
import { formatoHora } from '@/lib/tipos';
import {
  AVISO_VENCIMIENTO_DIAS, claseEstadoLote, MOTIVOS_AJUSTE, nombreEstadoLote, nombreMotivo, saldoTexto, situacionVencimiento,
  TIPOS_MOVIMIENTO, type LoteProducido,
} from '@/lib/lotesProducidos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import CalidadLote from '@/componentes/CalidadLote';
import { cargarCalidad } from '@/lib/calidadServidor';
import { ajustarLote, corregirLote } from '../acciones';

export const dynamic = 'force-dynamic';

type Movimiento = {
  id: string; tipo: string; motivo_tipo: string | null; unidades: number | null; kg: number; motivo: string | null; creado_en: string;
  usuario: { nombre: string } | null;
};

const fecha = (d: string | null) => (d ? `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : '—');

/** Ficha del lote producido: datos, saldo, vencimiento, movimientos, ajustes y corrección. */
export default async function FichaLote({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ nuevo?: string }> }) {
  const [{ id }, { nuevo }] = await Promise.all([params, searchParams]);
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lote }, { data: movs }, { data: config }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lotes_producidos')
      .select('*, producto:productos(nombre, vida_util_dias, control_rojo_fenol, intervalo_rojo_fenol_min, control_fisico), registro:usuarios!lotes_producidos_registrado_por_fkey(nombre)')
      .eq('id', id).maybeSingle(),
    supabase.from('movimientos_lote')
      .select('id, tipo, motivo_tipo, unidades, kg, motivo, creado_en, usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre)')
      .eq('lote_id', id).order('creado_en', { ascending: false }),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_aviso_vencimiento_dias').maybeSingle(),
  ]);
  if (!lote) notFound();
  const l = lote as unknown as LoteProducido & { producto: { nombre: string; vida_util_dias: number | null; control_rojo_fenol: boolean; intervalo_rojo_fenol_min: number | null; control_fisico: boolean } | null; registro: { nombre: string } | null };
  const aviso = Number(config?.valor) > 0 ? Number(config?.valor) : AVISO_VENCIMIENTO_DIAS;
  const v = situacionVencimiento(l.vence, hoyBolivia(), aviso);
  const granel = l.presentacion === 'granel';
  const unidad = granel ? 'kg' : l.presentacion === 'big_bag_1200' ? 'big bags' : 'sacos';
  const movimientos = (movs ?? []) as unknown as Movimiento[];
  const calidad = await cargarCalidad(supabase, l.id, l.producto_id);

  return (
    <section className="tarjeta pagina-ficha-lote">
      <p className="migas"><Link href="/lotes">Lotes</Link> / {l.codigo}</p>
      {nuevo && <div className="mensaje-ok" role="status">Lote {l.codigo} registrado. {l.estado === 'liberado' ? 'Entró liberado como inventario inicial.' : 'Queda «En producción» hasta que calidad lo libere: registre abajo los controles y el certificado.'}</div>}
      <div className="ficha-lote-cabecera">
        <h1>{l.codigo} · {l.producto?.nombre ?? '—'}</h1>
        <span className={`etiqueta-estado ${claseEstadoLote(l.estado)}`}>{nombreEstadoLote(l.estado)}</span>
      </div>

      <dl className="resumen-dia resumen-inventario" aria-label="Saldo del lote">
        <div><dt>Saldo</dt><dd>{saldoTexto(l.presentacion, l.saldo_unidades, Number(l.saldo_kg))}{!granel && <small> · {formatoKg(Number(l.saldo_kg))}</small>}</dd></div>
        <div><dt>Producido</dt><dd>{saldoTexto(l.presentacion, l.unidades_producidas, Number(l.kg_producidos))}</dd></div>
        <div><dt>Vence</dt><dd className={v?.tipo === 'vencido' ? 'cifra-roja' : v?.tipo === 'por_vencer' ? 'cifra-ambar' : undefined}>
          {fecha(l.vence)}{v && <small> · {v.dias < 0 ? `vencido hace ${-v.dias} d` : v.dias === 0 ? 'hoy' : `en ${v.dias} d`}</small>}</dd></div>
      </dl>

      <dl className="ficha-datos">
        <div><dt>Fecha de producción</dt><dd>{fecha(l.fecha_produccion)}</dd></div>
        <div><dt>Presentación</dt><dd>{nombrePresentacion(l.presentacion)}</dd></div>
        <div><dt>Nave</dt><dd>{l.nave ?? '—'}</dd></div>
        <div><dt>Origen</dt><dd>{l.origen === 'inventario_inicial' ? 'Inventario inicial' : 'Producción'}</dd></div>
        <div><dt>Registró</dt><dd>{l.registro?.nombre ?? '—'} · {formatoHora(l.creado_en)}</dd></div>
        {!l.vence && <div><dt>Vida útil</dt><dd>Sin fijar. <Link href="/catalogos?pestana=productos">Fíjela en Catálogos → Productos</Link></dd></div>}
        {l.observaciones && <div><dt>Observaciones</dt><dd>{l.observaciones}</dd></div>}
      </dl>

      <CalidadLote
        loteId={l.id}
        estado={l.estado}
        registradoEn={l.creado_en}
        controlRojoFenol={Boolean(l.producto?.control_rojo_fenol)}
        intervaloMin={Number(l.producto?.intervalo_rojo_fenol_min) || 120}
        controlFisico={Boolean(l.producto?.control_fisico)}
        calidad={calidad}
        puedeRegistrar={permisos.registraLotes}
        hoy={hoyBolivia()}
      />

      {permisos.registraLotes && (
        <div className="acciones-ficha-lote no-imprimir">
          <details className="agregar">
            <summary>Ajustar saldo</summary>
            <FormularioAccion accion={ajustarLote.bind(null, l.id, granel)} boton="Guardar ajuste" cancelar clase="form-ajuste">
              <div className="pastillas" role="radiogroup" aria-label="Sentido del ajuste">
                <label className="pastilla"><input type="radio" name="sentido" value="sale" defaultChecked /><span>Sale del saldo</span></label>
                <label className="pastilla"><input type="radio" name="sentido" value="entra" /><span>Entra al saldo</span></label>
              </div>
              <label>Cantidad ({unidad}) <Req />
                <input name="cantidad" inputMode="decimal" required autoComplete="off" placeholder={granel ? 'Ej. 120,5' : 'Ej. 3'} />
              </label>
              <label>Tipo <Req />
                <select name="motivo_tipo" required defaultValue="">
                  <option value="" disabled>Seleccione…</option>
                  {MOTIVOS_AJUSTE.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </label>
              <label>Motivo <Req />
                <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. 3 sacos rotos al apilar" />
              </label>
            </FormularioAccion>
          </details>
          <details className="agregar">
            <summary>Corregir datos</summary>
            <FormularioAccion accion={corregirLote.bind(null, l.id)} boton="Guardar corrección" cancelar clase="form-ajuste">
              <label>N.º de lote <input name="codigo" maxLength={40} defaultValue={l.codigo} style={{ textTransform: 'uppercase' }} /></label>
              <label>Fecha de producción <input name="fecha_produccion" type="date" defaultValue={l.fecha_produccion} max={hoyBolivia()} /></label>
              <label>Nave <input name="nave" maxLength={40} defaultValue={l.nave ?? ''} /></label>
              <label>Observaciones <textarea name="observaciones" maxLength={500} rows={2} defaultValue={l.observaciones ?? ''} /></label>
              <p className="ayuda">La cantidad no se corrige aquí: use «Ajustar saldo», que deja el motivo registrado.</p>
            </FormularioAccion>
          </details>
        </div>
      )}

      <h2>Movimientos</h2>
      <div className="tabla-desplazable">
        <table className="tabla-tarjetas tabla-pedidos">
          <thead><tr><th>Fecha</th><th>Movimiento</th><th className="num">Cantidad</th><th>Motivo</th><th>Registró</th></tr></thead>
          <tbody>
            {movimientos.map((m) => (
              <tr key={m.id}>
                <td data-etiqueta="Fecha">{formatoHora(m.creado_en)}</td>
                <td data-etiqueta="Movimiento">{TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}{m.motivo_tipo && <div className="detalle">{nombreMotivo(m.motivo_tipo)}</div>}</td>
                <td data-etiqueta="Cantidad" className={`num ${Number(m.kg) < 0 ? 'texto-rojo' : ''}`}>
                  {Number(m.kg) > 0 ? '+' : '−'}{saldoTexto(l.presentacion, m.unidades == null ? null : Math.abs(m.unidades), Math.abs(Number(m.kg)))}
                </td>
                <td data-etiqueta="Motivo">{m.motivo ?? '—'}</td>
                <td data-etiqueta="Registró">{m.usuario?.nombre ?? '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
