/**
 * Presentación del menú lateral de escritorio de la planta de Yacuiba (fondo verde, 23-dic-2026).
 * Solo apariencia: las entradas, las rutas y los permisos siguen saliendo de lib/menu.ts. La paleta también se comparte con los puestos táctiles de Yacuiba.
 */

/** ¿Esta planta usa el menú verde? Se decide por la ciudad registrada en Datos de la empresa. */
export const conLateralVerde = (planta?: string | null) => /^yacuiba\b/i.test(planta?.trim() ?? '');

/** Ícono de cada módulo (trazos de 24×24). Lo que no figura aquí usa el ícono de siempre. */
export const TRAZO_MODULO: Record<string, string> = {
  'Inicio': 'M3 11l9-8 9 8M5.5 9.5V20h13V9.5M10 20v-6h4v6',
  'Comercial y Ventas': 'M5 8h14l1 13H4zM8.5 8V6.5a3.5 3.5 0 0 1 7 0V8M8.5 12a3.5 3.5 0 0 0 7 0',
  'Compras y Acopio': 'M2.5 4h2.7l2.6 11h10.4l2.3-8H6M9 18.2a1.4 1.4 0 1 0 0 2.8 1.4 1.4 0 0 0 0-2.8M17 18.2a1.4 1.4 0 1 0 0 2.8 1.4 1.4 0 0 0 0-2.8',
  'Planta y Producción': 'M3 20V10l5 3v-3l5 3V6h3l1 4h4v10zM7 17h2M12 17h2M17 17h1',
};

/** Ícono propio de las pantallas que compartían dibujo con otra del mismo módulo. */
export const TRAZO_PANTALLA: Record<string, string> = {
  // Panel gerencial: solo existe con su interruptor prendido (lib/menu.ts).
  ...(process.env.NEXT_PUBLIC_PANEL_GERENCIAL === '1' ? { '/inicio': 'M4 4h7v9H4zM13 4h7v5h-7zM13 11h7v9h-7zM4 15h7v5H4z' } : {}),
  // Comercial y Ventas
  '/erp/ventas-locales': 'M4 10v10h16V10M3 10l2-6h14l2 6a3 3 0 0 1-6 0 3 3 0 0 1-6 0 3 3 0 0 1-6 0M9.5 20v-5h5v5',
  // Planificación
  '/existencias/compromisos': 'M4 5h16v16H4zM8 3v4M16 3v4M4 10h16M8.5 15.5l2.3 2.3 4.7-4.6',
  // Compras y Acopio
  '/erp/soya': 'M12 21v-9M12 12c0-4.5-3-7-8-7 0 4.5 3 7 8 7zM12 15c0-4 2.8-6 8-6 0 4-2.8 6-8 6z',
  '/erp/compras/recorrido': 'M6 3.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5M18 15.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5M8.5 6H15a3 3 0 0 1 0 6H9a3 3 0 0 0 0 6h6.5',
  '/erp/compras/documentos': 'M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h6',
  // Planta y Producción
  '/planta': 'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18M10 8.5v7l5.5-3.5z',
  '/produccion/confiabilidad': 'M12 3l7 3v5c0 4.6-2.9 8.3-7 10-4.1-1.7-7-5.4-7-10V6zM8.8 12l2.3 2.3 4.2-4.6',
  '/produccion/mezcla': 'M9 3h6M10 3v6l-5.5 9.5A1.7 1.7 0 0 0 6 21h12a1.7 1.7 0 0 0 1.5-2.5L14 9V3M7.5 15h9',
  // Calidad y Almacenes
  '/produccion/recepciones': 'M4 20h16l-2-10H6zM8 10a4 4 0 0 1 8 0M12 10l1.8-2.6M9 16h6',
  '/acopio/calidad': 'M10.5 4a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13M15.3 15.3L21 21M7.8 10.6l2 2 3.5-3.7',
  '/acopio/microlotes': 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z',
  '/lotes/movimientos': 'M4 8h15M15 4l4 4-4 4M20 16H5M9 12l-4 4 4 4',
  '/existencias': 'M3 13h8v8H3zM13 13h8v8h-8zM8 3h8v8H8zM7 13v3M17 13v3M12 3v3',
  '/almacen': 'M3 4h3v13h15M9 6h9v8H9zM12 6v3h3V6M8.5 17.5a2 2 0 1 0 0 4 2 2 0 0 0 0-4M18 17.5a2 2 0 1 0 0 4 2 2 0 0 0 0-4',
  // Logística, Despacho y Rastreo
  '/misiones': 'M5 21V4M5 4h13l-3 4 3 4H5',
  '/': 'M12 21.5c4.5-4.7 7-8.2 7-11.5a7 7 0 1 0-14 0c0 3.3 2.5 6.8 7 11.5zM12 7.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5',
  '/erp/despacho': 'M12 3l8 3v6c0 4.5-3.2 7.7-8 9-4.8-1.3-8-4.5-8-9V6zM8.5 12l2.5 2.5 4.5-4.8',
  '/erp/despacho/exportaciones': 'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18M3 12h18M12 3c2.5 2.7 3.8 5.7 3.8 9s-1.3 6.3-3.8 9c-2.5-2.7-3.8-5.7-3.8-9S9.5 5.7 12 3',
  '/porteria': 'M5 21V3h11v18M3 21h18M16 6h3v15M12.5 12v1.5',
  '/erp/estiba': 'M6 3h12v18l-2-1.5-2 1.5-2-1.5-2 1.5-2-1.5L6 21zM9 14h6v-4H9zM12 10v4M9 7h6',
  // Informes y Administración
  '/reportes': 'M11 4a8.5 8.5 0 1 0 9 9h-9zM15 3v6h6a6.5 6.5 0 0 0-6-6',
  '/catalogos/personal': 'M4 5h16v15H4zM9.5 3h5v4h-5zM12 9.8a2 2 0 1 0 0 4 2 2 0 0 0 0-4M8.5 17.5c.5-1.6 1.8-2.3 3.5-2.3s3 .7 3.5 2.3',
  '/usuarios': 'M7.5 7.5a4.5 4.5 0 1 0 0 9 4.5 4.5 0 0 0 0-9M12 12h9v4M17 12v3',
};
