import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import BotonImprimir from '@/componentes/BotonImprimir';
import { empresaPublica } from '@/lib/empresa';
import { LogoEmpresa, NombreEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

interface Version {
  version: string;
  texto: string;
  resumen: string[] | null;
  vigente: boolean;
  publicada_en: string | null;
}

const FILAS_CHOFERES = 6;

/**
 * Hoja de conformidad para que la firme cada transportista (el contrato de flete es verbal).
 * Lleva el texto de la política elegida (por defecto, la vigente) y espacio para sus choferes.
 */
export default async function HojaPolitica({ searchParams }: { searchParams: Promise<{ version?: string }> }) {
  const { version } = await searchParams;
  const supabase = await crearClienteServidor();
  const empresa = await empresaPublica();
  const { data, error } = await supabase.rpc('politicas_panel');
  const versiones = (data ?? []) as Version[];
  const pol = versiones.find((v) => v.version === version) ?? versiones.find((v) => v.vigente);

  if (error || !pol) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <p className="mensaje-error">{error ? `No se pudo cargar la política: ${detalleError(error)}` : 'No hay una política vigente.'}</p>
        <Link href="/catalogos/politica">← Volver a la política de rastreo</Link>
      </section>
      </>
    );
  }

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta hoja-politica">
      <div className="acciones-reporte no-imprimir" style={{ display: 'flex', gap: 8, justifyContent: 'space-between', flexWrap: 'wrap', marginBottom: 12 }}>
        <Link className="enlace-secundario" href="/catalogos/politica">← Política de rastreo</Link>
        <BotonImprimir />
      </div>
      {!pol.publicada_en && (
        <p className="mensaje-error no-imprimir">Esta versión es un borrador: no la haga firmar hasta publicarla.</p>
      )}

      <div className="reporte-mes-cabeza" style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
        <LogoEmpresa style={{ height: 48 }} />
        <div>
          <h1 style={{ margin: 0, fontSize: 20 }}>Conformidad con la política de rastreo</h1>
          <p className="ayuda" style={{ margin: '2px 0 0' }}><NombreEmpresa /> · versión {pol.version}</p>
        </div>
      </div>

      <table className="tabla-hoja" style={{ width: '100%', margin: '14px 0', borderCollapse: 'collapse' }}>
        <tbody>
          {['Empresa transportista', 'NIT', 'Representante', 'CI del representante', 'Teléfono'].map((c) => (
            <tr key={c}>
              <th style={{ textAlign: 'left', width: '32%', padding: '6px 4px', borderBottom: '1px solid #999' }}>{c}</th>
              <td style={{ borderBottom: '1px solid #999' }}>&nbsp;</td>
            </tr>
          ))}
        </tbody>
      </table>

      <p>
        La empresa transportista declara que conoce la política de rastreo de <NombreEmpresa /> transcrita abajo, que la explicó a sus
        choferes y que cada chofer la aceptará en la app «Reynales Chofer» antes de cada viaje. Sabe que la app registra datos solo entre
        «Iniciar viaje» y «Entregado», y que el chofer puede pedir ver, corregir o borrar sus datos escribiendo al coordinador de despacho.
      </p>

      <h2 style={{ fontSize: 16 }}>Choferes que manejarán con la app</h2>
      <table style={{ width: '100%', borderCollapse: 'collapse', marginBottom: 14 }}>
        <thead>
          <tr>
            {['Nombre', 'CI', 'Teléfono', 'Firma'].map((c) => (
              <th key={c} style={{ textAlign: 'left', borderBottom: '1px solid #333', padding: '4px' }}>{c}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {Array.from({ length: FILAS_CHOFERES }, (_, i) => (
            <tr key={i}>
              {[0, 1, 2, 3].map((j) => <td key={j} style={{ borderBottom: '1px solid #999', height: 30 }}>&nbsp;</td>)}
            </tr>
          ))}
        </tbody>
      </table>

      <div style={{ display: 'flex', gap: 40, margin: '28px 0 18px', flexWrap: 'wrap' }}>
        {['Firma y sello de la empresa transportista', `Por ${empresa.nombre_corto}`].map((f) => (
          <div key={f} style={{ flex: '1 1 220px' }}>
            <div style={{ borderBottom: '1px solid #333', height: 44 }} />
            <p className="ayuda" style={{ margin: '4px 0 0' }}>{f}</p>
            <p className="ayuda" style={{ margin: 0 }}>Fecha: ____ / ____ / ________</p>
          </div>
        ))}
      </div>

      <h2 style={{ fontSize: 16 }}>Política de rastreo · versión {pol.version}</h2>
      <div style={{ whiteSpace: 'pre-wrap', fontSize: 12, lineHeight: 1.45 }}>{pol.texto}</div>
    </section>
    </>
  );
}
