// Configuración de Expo: toma app.json tal cual y solo agrega un control.
//
// Al publicar una actualización a distancia (eas update) o al compilar en modo producción, la app lleva adentro la
// dirección y la clave de la base (EXPO_PUBLIC_SUPABASE_URL y EXPO_PUBLIC_SUPABASE_ANON_KEY). «eas update» NO usa el
// bloque env de eas.json (solo «eas build» lo usa): si se publica sin esas variables, los choferes quedarían sin
// conexión. Por eso, en modo producción, si faltan o están mal, aquí se detiene todo y no se publica nada.
// En desarrollo (expo start) solo se avisa desde src/supabase.ts.
const { problemasVariables } = require('./scripts/variables-base.cjs');

module.exports = ({ config }) => {
  if (process.env.NODE_ENV === 'production') {
    const problemas = problemasVariables(process.env);
    if (problemas.length) {
      throw new Error(
        ['App del chofer: no se publica ni se compila sin la base correcta.', ...problemas.map((p) => `  ✘ ${p}`),
          'Póngalas en apps/chofer/.env.production.local, en las variables de entorno de EAS (expo.dev → Environment ' +
          'variables) o use «pnpm actualizar:piloto» / «pnpm actualizar:produccion».'].join('\n'),
      );
    }
  }
  return config;
};
