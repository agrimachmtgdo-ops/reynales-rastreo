'use client';
import { createContext, useContext } from 'react';
import { LOGO_SITIO, type EmpresaPublica } from '@/lib/empresaDatos';

/**
 * Fase 0 B · Datos de la empresa para los componentes del navegador. Solo los pone el layout raíz (app/layout.tsx),
 * con lo mismo que da empresa_publica(): nombre corto, razón social y logo (y respaldo: true si la base no respondió).
 * La fila completa (NIT, dirección, teléfono, correo…) no pasa al navegador: las páginas del servidor que la
 * necesitan la leen con empresaCompleta() (lib/empresa.ts).
 */
type DatosEmpresa = EmpresaPublica & { respaldo?: boolean };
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

/** El nombre corto de la empresa como componente: se puede poner dentro del JSX de una página del servidor sin leer los datos. */
export function NombreEmpresa() {
  return <>{useEmpresa().nombre_corto}</>;
}

/** La razón social de la empresa (documentos: contratos, fichas, certificados). */
export function RazonSocialEmpresa() {
  return <>{useEmpresa().razon_social}</>;
}
