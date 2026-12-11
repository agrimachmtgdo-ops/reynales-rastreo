/**
 * Países del panel: nombre en español, documento tributario y código de teléfono.
 * Es la única lista: el formulario del cliente, los listados, la proforma, el contrato y Cobranzas la usan.
 * El cliente puede ser de cualquier país (migración 20270802000100). Los lugares de destino de los camiones
 * siguen siendo de Bolivia, Perú o Chile (ver PAISES_DESTINO).
 * Sin dependencias: se usa en la pantalla, en el servidor y en las pruebas.
 */

export type Pais = { codigo: string; nombre: string; telefono: string };

// Código ISO 3166-1, nombre y código de teléfono internacional (sin «+»).
const DATOS: [string, string, string][] = [
  ['AF', 'Afganistán', '93'],
  ['AL', 'Albania', '355'],
  ['DE', 'Alemania', '49'],
  ['AD', 'Andorra', '376'],
  ['AO', 'Angola', '244'],
  ['AG', 'Antigua y Barbuda', '1'],
  ['SA', 'Arabia Saudí', '966'],
  ['DZ', 'Argelia', '213'],
  ['AR', 'Argentina', '54'],
  ['AM', 'Armenia', '374'],
  ['AW', 'Aruba', '297'],
  ['AU', 'Australia', '61'],
  ['AT', 'Austria', '43'],
  ['AZ', 'Azerbaiyán', '994'],
  ['BS', 'Bahamas', '1'],
  ['BD', 'Bangladés', '880'],
  ['BB', 'Barbados', '1'],
  ['BH', 'Baréin', '973'],
  ['BZ', 'Belice', '501'],
  ['BJ', 'Benín', '229'],
  ['BY', 'Bielorrusia', '375'],
  ['BO', 'Bolivia', '591'],
  ['BA', 'Bosnia y Herzegovina', '387'],
  ['BW', 'Botsuana', '267'],
  ['BR', 'Brasil', '55'],
  ['BN', 'Brunéi', '673'],
  ['BG', 'Bulgaria', '359'],
  ['BF', 'Burkina Faso', '226'],
  ['BI', 'Burundi', '257'],
  ['BT', 'Bután', '975'],
  ['BE', 'Bélgica', '32'],
  ['CV', 'Cabo Verde', '238'],
  ['KH', 'Camboya', '855'],
  ['CM', 'Camerún', '237'],
  ['CA', 'Canadá', '1'],
  ['QA', 'Catar', '974'],
  ['TD', 'Chad', '235'],
  ['CZ', 'Chequia', '420'],
  ['CL', 'Chile', '56'],
  ['CN', 'China', '86'],
  ['CY', 'Chipre', '357'],
  ['VA', 'Ciudad del Vaticano', '39'],
  ['CO', 'Colombia', '57'],
  ['KM', 'Comoras', '269'],
  ['CG', 'Congo', '242'],
  ['KP', 'Corea del Norte', '850'],
  ['KR', 'Corea del Sur', '82'],
  ['CR', 'Costa Rica', '506'],
  ['CI', 'Costa de Marfil', '225'],
  ['HR', 'Croacia', '385'],
  ['CU', 'Cuba', '53'],
  ['CW', 'Curazao', '599'],
  ['DK', 'Dinamarca', '45'],
  ['DM', 'Dominica', '1'],
  ['EC', 'Ecuador', '593'],
  ['EG', 'Egipto', '20'],
  ['SV', 'El Salvador', '503'],
  ['AE', 'Emiratos Árabes Unidos', '971'],
  ['ER', 'Eritrea', '291'],
  ['SK', 'Eslovaquia', '421'],
  ['SI', 'Eslovenia', '386'],
  ['ES', 'España', '34'],
  ['US', 'Estados Unidos', '1'],
  ['EE', 'Estonia', '372'],
  ['SZ', 'Esuatini', '268'],
  ['ET', 'Etiopía', '251'],
  ['PH', 'Filipinas', '63'],
  ['FI', 'Finlandia', '358'],
  ['FJ', 'Fiyi', '679'],
  ['FR', 'Francia', '33'],
  ['GA', 'Gabón', '241'],
  ['GM', 'Gambia', '220'],
  ['GE', 'Georgia', '995'],
  ['GH', 'Ghana', '233'],
  ['GD', 'Granada', '1'],
  ['GR', 'Grecia', '30'],
  ['GT', 'Guatemala', '502'],
  ['GN', 'Guinea', '224'],
  ['GQ', 'Guinea Ecuatorial', '240'],
  ['GW', 'Guinea-Bisáu', '245'],
  ['GY', 'Guyana', '592'],
  ['HT', 'Haití', '509'],
  ['HN', 'Honduras', '504'],
  ['HK', 'Hong Kong', '852'],
  ['HU', 'Hungría', '36'],
  ['IN', 'India', '91'],
  ['ID', 'Indonesia', '62'],
  ['IQ', 'Irak', '964'],
  ['IE', 'Irlanda', '353'],
  ['IR', 'Irán', '98'],
  ['IS', 'Islandia', '354'],
  ['MH', 'Islas Marshall', '692'],
  ['SB', 'Islas Salomón', '677'],
  ['IL', 'Israel', '972'],
  ['IT', 'Italia', '39'],
  ['JM', 'Jamaica', '1'],
  ['JP', 'Japón', '81'],
  ['JO', 'Jordania', '962'],
  ['KZ', 'Kazajistán', '7'],
  ['KE', 'Kenia', '254'],
  ['KG', 'Kirguistán', '996'],
  ['KI', 'Kiribati', '686'],
  ['XK', 'Kosovo', '383'],
  ['KW', 'Kuwait', '965'],
  ['LA', 'Laos', '856'],
  ['LS', 'Lesoto', '266'],
  ['LV', 'Letonia', '371'],
  ['LR', 'Liberia', '231'],
  ['LY', 'Libia', '218'],
  ['LI', 'Liechtenstein', '423'],
  ['LT', 'Lituania', '370'],
  ['LU', 'Luxemburgo', '352'],
  ['LB', 'Líbano', '961'],
  ['MK', 'Macedonia del Norte', '389'],
  ['MG', 'Madagascar', '261'],
  ['MY', 'Malasia', '60'],
  ['MW', 'Malaui', '265'],
  ['MV', 'Maldivas', '960'],
  ['ML', 'Mali', '223'],
  ['MT', 'Malta', '356'],
  ['MA', 'Marruecos', '212'],
  ['MU', 'Mauricio', '230'],
  ['MR', 'Mauritania', '222'],
  ['FM', 'Micronesia', '691'],
  ['MD', 'Moldavia', '373'],
  ['MN', 'Mongolia', '976'],
  ['ME', 'Montenegro', '382'],
  ['MZ', 'Mozambique', '258'],
  ['MM', 'Myanmar', '95'],
  ['MX', 'México', '52'],
  ['MC', 'Mónaco', '377'],
  ['NA', 'Namibia', '264'],
  ['NR', 'Nauru', '674'],
  ['NP', 'Nepal', '977'],
  ['NI', 'Nicaragua', '505'],
  ['NG', 'Nigeria', '234'],
  ['NO', 'Noruega', '47'],
  ['NZ', 'Nueva Zelanda', '64'],
  ['NE', 'Níger', '227'],
  ['OM', 'Omán', '968'],
  ['PK', 'Pakistán', '92'],
  ['PW', 'Palaos', '680'],
  ['PS', 'Palestina', '970'],
  ['PA', 'Panamá', '507'],
  ['PG', 'Papúa Nueva Guinea', '675'],
  ['PY', 'Paraguay', '595'],
  ['NL', 'Países Bajos', '31'],
  ['PE', 'Perú', '51'],
  ['PL', 'Polonia', '48'],
  ['PT', 'Portugal', '351'],
  ['PR', 'Puerto Rico', '1'],
  ['GB', 'Reino Unido', '44'],
  ['CF', 'República Centroafricana', '236'],
  ['CD', 'República Democrática del Congo', '243'],
  ['DO', 'República Dominicana', '1'],
  ['RW', 'Ruanda', '250'],
  ['RO', 'Rumanía', '40'],
  ['RU', 'Rusia', '7'],
  ['WS', 'Samoa', '685'],
  ['KN', 'San Cristóbal y Nieves', '1'],
  ['SM', 'San Marino', '378'],
  ['VC', 'San Vicente y las Granadinas', '1'],
  ['LC', 'Santa Lucía', '1'],
  ['ST', 'Santo Tomé y Príncipe', '239'],
  ['SN', 'Senegal', '221'],
  ['RS', 'Serbia', '381'],
  ['SC', 'Seychelles', '248'],
  ['SL', 'Sierra Leona', '232'],
  ['SG', 'Singapur', '65'],
  ['SY', 'Siria', '963'],
  ['SO', 'Somalia', '252'],
  ['LK', 'Sri Lanka', '94'],
  ['ZA', 'Sudáfrica', '27'],
  ['SD', 'Sudán', '249'],
  ['SS', 'Sudán del Sur', '211'],
  ['SE', 'Suecia', '46'],
  ['CH', 'Suiza', '41'],
  ['SR', 'Surinam', '597'],
  ['TH', 'Tailandia', '66'],
  ['TW', 'Taiwán', '886'],
  ['TZ', 'Tanzania', '255'],
  ['TJ', 'Tayikistán', '992'],
  ['TL', 'Timor Oriental', '670'],
  ['TG', 'Togo', '228'],
  ['TO', 'Tonga', '676'],
  ['TT', 'Trinidad y Tobago', '1'],
  ['TM', 'Turkmenistán', '993'],
  ['TR', 'Turquía', '90'],
  ['TV', 'Tuvalu', '688'],
  ['TN', 'Túnez', '216'],
  ['UA', 'Ucrania', '380'],
  ['UG', 'Uganda', '256'],
  ['UY', 'Uruguay', '598'],
  ['UZ', 'Uzbekistán', '998'],
  ['VU', 'Vanuatu', '678'],
  ['VE', 'Venezuela', '58'],
  ['VN', 'Vietnam', '84'],
  ['YE', 'Yemen', '967'],
  ['DJ', 'Yibuti', '253'],
  ['ZM', 'Zambia', '260'],
  ['ZW', 'Zimbabue', '263']
];

/** Todos los países, en orden alfabético. */
export const PAISES: Pais[] = DATOS
  .map(([codigo, nombre, telefono]) => ({ codigo, nombre, telefono }))
  .sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));

const POR_CODIGO = new Map(PAISES.map((p) => [p.codigo, p]));

/** Los que más se usan; salen primero en la lista del formulario. */
export const PAISES_FRECUENTES = ['BO', 'PE', 'CL', 'CO', 'AR', 'BR', 'PY', 'EC'];

/** Países donde puede haber lugares de carga, frontera o destino de los camiones. */
export const PAISES_DESTINO = ['BO', 'PE', 'CL'];

/** «CO» → «Colombia». Si el código no está en la lista, devuelve el mismo código; vacío → «». */
export function nombrePais(codigo: string | null | undefined): string {
  if (!codigo) return '';
  const c = codigo.trim().toUpperCase();
  return POR_CODIGO.get(c)?.nombre ?? c;
}

/** «CO» → «+57». Vacío si no se conoce. */
export function prefijoTelefonoPais(codigo: string | null | undefined): string {
  const p = codigo ? POR_CODIGO.get(codigo.trim().toUpperCase()) : undefined;
  return p ? `+${p.telefono}` : '';
}

// Nombre del documento tributario de una empresa en cada país.
const DOCUMENTO: Record<string, string> = {
  BO: 'NIT', PE: 'RUC', CL: 'RUT', CO: 'NIT', AR: 'CUIT', BR: 'CNPJ', PY: 'RUC', EC: 'RUC', UY: 'RUT',
  VE: 'RIF', MX: 'RFC', PA: 'RUC', CR: 'Cédula jurídica', GT: 'NIT', SV: 'NIT', HN: 'RTN', NI: 'RUC',
  DO: 'RNC', CU: 'NIT', ES: 'NIF', US: 'EIN', CN: 'USCC',
};

/** «CO» → «NIT», «AR» → «CUIT»; si no se conoce, «N.º tributario». */
export function documentoTributario(codigo: string | null | undefined): string {
  return (codigo && DOCUMENTO[codigo.trim().toUpperCase()]) || 'N.º tributario';
}

// Ejemplo del documento para el formulario.
const EJEMPLO_DOCUMENTO: Record<string, string> = {
  BO: 'NIT', PE: 'RUC de 11 dígitos', CL: 'RUT, ej. 76.123.456-7', CO: 'NIT, ej. 900055494-6',
  AR: 'CUIT, ej. 30-71234567-8', BR: 'CNPJ, ej. 12.345.678/0001-90', PY: 'RUC, ej. 80012345-6', EC: 'RUC de 13 dígitos',
};

export function ejemploDocumento(codigo: string | null | undefined): string {
  return (codigo && EJEMPLO_DOCUMENTO[codigo.trim().toUpperCase()]) || documentoTributario(codigo);
}

/** «NIT 900055494-6» según el país; vacío si no hay número. */
export function documentoConNumero(codigo: string | null | undefined, numero: string | null | undefined): string {
  return numero ? `${documentoTributario(codigo)} ${numero}` : '';
}

/** Códigos de teléfono conocidos, del más largo al más corto (para separar «57300…» en «57» y el resto). */
export const CODIGOS_TELEFONO: string[] = [...new Set(PAISES.map((p) => p.telefono))].sort((a, b) => b.length - a.length);
