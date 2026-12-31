import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import HojaCoa from '@/componentes/HojaCoa';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCoa } from '@/lib/coaServidor';
import BotonEmitirCoa from './BotonEmitirCoa';

export const dynamic = 'force-dynamic';

/** Fase 3 de la ficha técnica · certificado de análisis (COA) imprimible del lote. */
export default async function PaginaCoa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const datos = await cargarCoa(supabase, id);
  if (!datos) notFound();
  // Módulo de Calidad: queda escrito quién lo abrió. Sin el módulo en la base, no cambia nada.
  const [, { data: version }, { data: emision }] = await Promise.all([
    supabase.rpc('coa_registrar_consulta', { p_lote: id, p_accion: 'consulta' }),
    supabase.from('coa_versiones').select('version').eq('lote_id', id).is('sustituida_en', null).maybeSingle(),
    supabase.rpc('ana_coa_estado', { p_lote: id }),
  ]);
  // Con Análisis instalado el certificado se emite aparte del dictamen: sin emisión vigente, la hoja es un borrador sin número.
  const sinEmitir = emision === 'sin_emitir' || emision === 'anulado';
  if (sinEmitir) datos.numero = null;
  return (
    <>
    <AvisoLectura />
    <section className="pagina-documento">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/lotes/${id}`}>‹ Volver al lote {datos.lote.codigo}</Link>
        <div className="acciones-empaque"><Link className="boton secundario" href={`/calidad/historial?lote=${id}`}>{version ? `Versión ${version.version} · historial` : 'Historial de Calidad'}</Link><BotonEmitirCoa lote={id} vigente={!!datos.numero} /></div>
      </div>
      {sinEmitir && <p className="mensaje-aviso no-imprimir">{emision === 'anulado' ? 'El certificado de este lote fue anulado.' : 'El lote está liberado y su certificado todavía no se emitió.'} Esta hoja es un borrador. <Link href={`/calidad/laboratorio?vista=certificados&lote=${id}`}>Abrir Laboratorio y certificados ›</Link></p>}
      {datos.cambiosPosteriores && (
        <p className="mensaje-aviso no-imprimir">
          Este certificado es el que se emitió{datos.congeladoEn ? ` el ${fechaHoraBo(datos.congeladoEn)}` : ''}.
          Los análisis del lote cambiaron después: si el cambio corresponde, vuelva a liberar el lote para emitir uno nuevo.
        </p>
      )}
      <HojaCoa datos={datos} />
    </section>
    </>
  );
}
