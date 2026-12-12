import type { Metadata } from 'next';
import { createClient } from '@supabase/supabase-js';
import { LogoEmpresa, NombreEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';

export const dynamic = 'force-dynamic';

export async function generateMetadata(): Promise<Metadata> {
  return {
    title: tituloPagina(await empresaPublica(), 'Verificación de contrato'),
    robots: { index: false, follow: false },
    referrer: 'no-referrer',
  };
}

interface Verificacion {
  numero: string;
  generado_en: string;
  huella: string;
  estado: 'generado' | 'firmado_reynales' | 'firmado' | 'anulado';
  vendedor: string;
  comprador: string;
  firma_reynales: { nombre: string; cargo: string; en: string } | null;
  anulado_en: string | null;
}

const hora = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
});

/**
 * W5a · Página pública del QR del contrato: confirma que el contrato existe, sus partes, su huella y quién firmó.
 * No muestra precios ni condiciones. Quien tiene una copia compara la huella impresa con la de aquí.
 */
export default async function VerificarContrato({ params }: { params: Promise<{ codigo: string }> }) {
  const { codigo } = await params;
  const valido = /^[0-9A-Za-z]{10}$/.test(codigo);
  let v: Verificacion | null = null;
  if (valido) {
    const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data } = await supabase.rpc('verificar_contrato', { p_codigo: codigo });
    v = (data as Verificacion | null) ?? null;
  }

  return (
    <main className="instalar">
      <div className="tarjeta instalar-tarjeta verificar-contrato">
        <LogoEmpresa width={610} height={194} className="instalar-logo" />
        {!v ? (
          <>
            <h1>Contrato no encontrado</h1>
            <p className="alerta">El código {valido ? codigo.toUpperCase() : ''} no corresponde a ningún contrato de <NombreEmpresa />. Revise que el QR o el enlace estén completos.</p>
          </>
        ) : (
          <>
            <h1>Contrato N.º {v.numero}</h1>
            {v.estado === 'anulado'
              ? <p className="alerta">Este contrato fue ANULADO el {hora(v.anulado_en!)}. No tiene validez.</p>
              : <p className="verificado-contrato">✓ Contrato registrado por <NombreEmpresa /></p>}
            <dl className="datos-verificacion">
              <dt>Emitido</dt><dd>{hora(v.generado_en)}</dd>
              <dt>Vendedor</dt><dd>{v.vendedor}</dd>
              <dt>Comprador</dt><dd>{v.comprador}</dd>
              <dt>Firma del vendedor</dt>
              <dd>{v.firma_reynales ? `${v.firma_reynales.nombre}, ${v.firma_reynales.cargo} · ${hora(v.firma_reynales.en)}` : 'Pendiente'}</dd>
              <dt>Firma del comprador</dt><dd>{v.estado === 'firmado' ? 'Firmado' : 'Pendiente'}</dd>
              <dt>Huella SHA-256</dt><dd className="huella-completa">{(v.huella.toUpperCase().match(/.{4}/g) ?? []).join(' ')}</dd>
            </dl>
            <p className="ayuda">Compare la huella con la que figura en la hoja de constancia de su copia: si coinciden, el contenido del contrato no fue alterado. Esta página no muestra precios ni condiciones.</p>
          </>
        )}
      </div>
    </main>
  );
}
