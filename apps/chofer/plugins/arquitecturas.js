// Compila la APK solo para los procesadores de celulares reales (ARM de 32 y 64 bits).
// Deja fuera x86 y x86_64, que solo usan los emuladores: la APK pesa bastante menos,
// se descarga más rápido con los datos del chofer y hay menos riesgo de descargas cortadas.
const { withGradleProperties } = require('expo/config-plugins');

const CLAVE = 'reactNativeArchitectures';
const VALOR = 'armeabi-v7a,arm64-v8a';

module.exports = function arquitecturas(config) {
  return withGradleProperties(config, (cfg) => {
    cfg.modResults = cfg.modResults.filter((p) => !(p.type === 'property' && p.key === CLAVE));
    cfg.modResults.push({ type: 'property', key: CLAVE, value: VALOR });
    return cfg;
  });
};
