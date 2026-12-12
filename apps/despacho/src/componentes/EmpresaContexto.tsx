'use client';
import { createContext, useContext } from 'react';
import { LOGO_SITIO, type Empresa, type EmpresaPublica } from '@/lib/empresaDatos';

/**
 * Fase 0 B · Datos de la empresa para los componentes del navegador. El layout raíz pone los datos públicos
 * (nombre corto, razón social, logo); el panel, con sesión, la fila completa.
 */
type DatosEmpresa = EmpresaPublica & Partial<Omit<Empresa, keyof EmpresaPublica>>;
const Contexto = createContext<DatosEmpresa | null>(null);

export function EmpresaProveedor({ empresa, children }: { empresa: DatosEmpresa; children: React.ReactNode }) {
  return <Contexto.Provider value={empresa}>{children}</Contexto.Provider>;
}

export function useEmpresa(): DatosEmpresa {
  const e = useContext(Contexto);
  if (!e) throw new Error('Falta EmpresaProveedor en el layout.');
  return e;
}

/** Logo de la empresa; sin logo, su nombre corto en letras. */
export function LogoEmpresa({ className, width, height, style }: { className?: string; width?: number; height?: number; style?: React.CSSProperties }) {
  const e = useEmpresa();
  if (!e.logo_url) return <span className={`logo-texto ${className ?? ''}`.trim()} style={style}>{e.nombre_corto}</span>;
  // El ancho y alto fijos son los del logo del sitio; un logo subido puede tener otra proporción.
  const medidas = e.logo_url === LOGO_SITIO ? { width, height } : {};
  // eslint-disable-next-line @next/next/no-img-element
  return <img src={e.logo_url} alt={e.nombre_corto} className={className} style={style} {...medidas} />;
}

/** El nombre corto de la empresa, para textos dentro de componentes de servidor (sin pasar datos). */
export function NombreEmpresa() {
  return <>{useEmpresa().nombre_corto}</>;
}

/** La razón social de la empresa (documentos: contratos, fichas, certificados). */
export function RazonSocialEmpresa() {
  return <>{useEmpresa().razon_social}</>;
}
