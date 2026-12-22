import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { leerEstado } from '@/lib/tipoCambio';
import { LIMITES_INICIALES, type Limites } from '@/lib/tesoreria';
import { UMBRAL_BANCARIZACION, leerRetenciones, type Prioridad, type TipoDocumentoCxp, type TipoRetencion } from '@/lib/cxp';
import PestanasTesoreria from '../../Pestanas';
import RegistrarDocumento, { type CentroCxp, type ConceptoCxp, type DocumentoInicial, type TerceroCxp } from './RegistrarDocumento';

export const dynamic = 'force-dynamic';

/** ERP · E5a · Registrar (o corregir, con ?corregir=id) un documento por pagar. */
export default async function PaginaNuevoDocumento({ searchParams }: { searchParams: Promise<{ corregir?: string }> }) {
  const { corregir } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [ter, con, cen, tcData, lim, ret, ban] = await Promise.all([
    supabase.rpc('terceros_lista'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, pide_centro, clave_sistema').eq('activo', true).eq('tipo', 'egreso').order('codigo'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.rpc('estado_tipo_cambio'),
    supabase.rpc('tesoreria_limites'),
    supabase.from('configuracion').select('valor').eq('clave', 'cxp_retenciones').maybeSingle(),
    supabase.from('configuracion').select('valor').eq('clave', 'cxp_bancarizacion').maybeSingle(),
  ]);
  if (!ret.data) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Registrar documento por pagar</h1><div className="mensaje-error">{mensajeLectura('esta información', ret.error)}</div></section></>;
  }
  const l = (lim.data ?? {}) as Partial<Limites>;
  const limites: Limites = {
    una_aprobacion: Number(l.una_aprobacion ?? LIMITES_INICIALES.una_aprobacion),
    dos_aprobaciones: Number(l.dos_aprobaciones ?? LIMITES_INICIALES.dos_aprobaciones),
    propietario: Number(l.propietario ?? LIMITES_INICIALES.propietario),
  };
  const terceros = ((ter.data ?? []) as (TerceroCxp & { activo?: boolean })[])
    .map((t) => ({ id: t.id, nombre: t.nombre, roles: t.roles ?? [], condicion_tributaria: t.condicion_tributaria ?? null }))
    .sort((a, b) => a.nombre.localeCompare(b.nombre));

  let inicial: DocumentoInicial | null = null;
  if (corregir && /^[0-9a-f-]{36}$/i.test(corregir)) {
    const [doc, cuo] = await Promise.all([
      supabase.from('cxp_documentos').select('id, numero, estado, observacion, tercero_id, tipo, numero_proveedor, fecha, moneda, monto, concepto_id, centro_id, descripcion, acuerdo, retencion_tipo, respaldo_ruta').eq('id', corregir).maybeSingle(),
      supabase.from('cxp_cuotas').select('monto, vence_contractual, prioridad, destino, numero').eq('documento_id', corregir).order('numero'),
    ]);
    const d = doc.data as (Record<string, unknown> & { estado: string }) | null;
    if (d && (d.estado === 'observado' || d.estado === 'por_aprobar')) {
      inicial = {
        id: String(d.id), numero: String(d.numero), observacion: (d.observacion as string | null) ?? null, tercero_id: String(d.tercero_id),
        tipo: d.tipo as TipoDocumentoCxp, numero_proveedor: (d.numero_proveedor as string | null) ?? null, fecha: String(d.fecha),
        moneda: d.moneda as 'BOB' | 'USD', monto: Number(d.monto), concepto_id: String(d.concepto_id), centro_id: (d.centro_id as string | null) ?? null,
        descripcion: (d.descripcion as string | null) ?? null, acuerdo: (d.acuerdo as string | null) ?? null,
        retencion_tipo: d.retencion_tipo as TipoRetencion, tiene_respaldo: Boolean(d.respaldo_ruta),
        cuotas: ((cuo.data ?? []) as { monto: number; vence_contractual: string; prioridad: Prioridad; destino: 'proveedor' | 'retencion' }[])
          .map((c) => ({ monto: Number(c.monto), vence: c.vence_contractual, prioridad: c.prioridad, destino: c.destino })),
      };
    }
  }

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Por pagar</p>
          <h1>{inicial ? `Corregir ${inicial.numero}` : 'Registrar documento por pagar'}</h1>
          <p className="ayuda">Una factura, recibo, liquidación o contrato que hay que pagar. Será deuda cuando esté aprobado; el pago se hace después, desde la propuesta de pagos.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href="/tesoreria/pagar">Volver a Por pagar</Link></div>
      </div>
      <PestanasTesoreria activa="pagar" conteos={{}} />
      <RegistrarDocumento terceros={terceros} conceptos={(con.data ?? []) as ConceptoCxp[]} centros={(cen.data ?? []) as CentroCxp[]}
        hoy={hoyLaPaz()} tcHoy={leerEstado(tcData.data)?.valor_hoy ?? null} limites={limites} retenciones={leerRetenciones(ret.data.valor)}
        umbralBanco={Number(ban.data?.valor ?? UMBRAL_BANCARIZACION)} inicial={inicial} />
    </div>
    </>
  );
}
