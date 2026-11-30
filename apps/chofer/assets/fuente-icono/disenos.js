const C='#5A371B',O='#E2A900',V='#00963F';
const defs=`<defs>
<linearGradient id="fondo" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#00AE4A"/><stop offset="1" stop-color="#00782F"/></linearGradient>
<linearGradient id="caja" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E3EEE6"/></linearGradient>
<linearGradient id="vidrio" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#9FD9B4"/><stop offset="1" stop-color="#0E6B36"/></linearGradient>
<linearGradient id="cielo" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#00B24C"/><stop offset=".7" stop-color="#00953F"/><stop offset="1" stop-color="#007A32"/></linearGradient>
</defs>`;
// camión de carga (tracto + furgón) mirando a la derecha; dy desplaza en vertical
function camion(m, dy=0, logo=true){
  const w=m?'#fff':'url(#caja)', cab=m?'#fff':'#FFFFFF';
  return `<g transform="translate(0 ${dy})">
  ${m?'':`<ellipse cx="54" cy="70.5" rx="36" ry="2.6" fill="#000" opacity=".22"/>`}
  ${m?'':`<path d="M8 47H16M5 53H15M9 59H17" stroke="#fff" stroke-width="2.2" stroke-linecap="round" opacity=".55"/>`}
  <rect x="19" y="36" width="46" height="28" rx="3" fill="${w}"/>
  ${m?'':`<rect x="19" y="59" width="46" height="2.6" fill="${O}"/><path d="M19 39a3 3 0 0 1 3-3h40a3 3 0 0 1 3 3v1.5H19Z" fill="#fff" opacity=".9"/>`}
  ${m||!logo?'':`<circle cx="42" cy="47.5" r="10.6" fill="${O}"/><circle cx="42" cy="47.5" r="9.2" fill="${C}"/><text x="42.3" y="53.6" font-family="M,Montserrat,Arial" font-weight="900" font-size="17" fill="${O}" text-anchor="middle">R</text>`}
  <path d="M67 44H79.5Q83 44 84.8 47.2L89.5 55.5Q90.5 57.2 90.5 59.2V64H67Z" fill="${cab}"/>
  ${m?'':`<path d="M70.5 47H79Q81 47 82 48.8L85.8 55.3H70.5Z" fill="url(#vidrio)"/><path d="M72 48.4L74.5 48.4L71.9 53.3Z" fill="#fff" opacity=".55"/><rect x="67" y="59" width="23.5" height="2.6" fill="${O}"/><rect x="87.6" y="60" width="3.6" height="2.2" rx=".6" fill="#FFD54A"/>`}
  ${m?'':`<rect x="65" y="52" width="2" height="12" fill="#2F5E3F"/>`}
  <rect x="19" y="64" width="72" height="3" rx="1" fill="${m?'#fff':'#3B2412'}"/>
  ${[29,38,79].map(x=>`<circle cx="${x}" cy="67" r="5.4" fill="${m?'#fff':'#24160C'}"/>${m?'':`<circle cx="${x}" cy="67" r="2.3" fill="#C9CFCB"/><circle cx="${x}" cy="67" r=".9" fill="#24160C"/>`}`).join('')}
  </g>`;
}
const carretera=(dy=0)=>`<rect x="0" y="${73+dy}" width="108" height="3.4" fill="${O}"/><path d="M6 ${81+dy}H22M38 ${81+dy}H54M70 ${81+dy}H86M102 ${81+dy}H118" stroke="${O}" stroke-width="2.4" stroke-linecap="round" opacity=".55"/>`;
const montes=`<path d="M0 62L16 38L26 46L46 16L62 40L74 28L94 50L108 40V74H0Z" fill="#0A7A39"/><path d="M40.5 24.5L46 16L51.6 24.6L48.5 23L46 25.5L43.5 23Z" fill="#fff"/><path d="M70.6 33L74 28L77.6 33.2L75.4 32.2L74 33.6L72.4 32.2Z" fill="#fff" opacity=".9"/><path d="M0 70L14 56L30 64L52 48L72 62L92 52L108 60V74H0Z" fill="#006A2B"/>`;
const pin=`<g><ellipse cx="42" cy="31.5" rx="4" ry="1.1" fill="#000" opacity=".2"/><path d="M42 31C42 31 33.5 22.5 33.5 16.8A8.5 8.5 0 0 1 50.5 16.8C50.5 22.5 42 31 42 31Z" fill="${O}"/><circle cx="42" cy="16.8" r="3.4" fill="#fff"/></g>`;
const opciones={
  B1:{t:'Camión de carga',d:'Tracto con furgón y el sello «R» de Reynales, con sombra y faros. Fondo verde en degradé.',
      fondo:(m)=>m?'':`<rect width="108" height="108" fill="url(#fondo)"/><path d="M0 0H108V30Q54 44 0 30Z" fill="#fff" opacity=".05"/>`+carretera(),
      figura:(m)=>camion(m,0)},
  B2:{t:'Camión en los Andes',d:'El mismo camión cruzando montañas con nieve, como en la ruta a El Alto y la frontera.',
      fondo:(m)=>m?'':`<rect width="108" height="108" fill="url(#cielo)"/><circle cx="71" cy="25" r="6.5" fill="${O}"/>`+montes+carretera(),
      figura:(m)=>camion(m,0)},
  B3:{t:'Camión rastreado',d:'El camión con un pin dorado encima: dice «carga con ubicación en vivo».',
      fondo:(m)=>m?'':`<rect width="108" height="108" fill="url(#fondo)"/><circle cx="42" cy="17" r="13" fill="#fff" opacity=".08"/>`+carretera(4),
      figura:(m)=>camion(m,4,false)+(m?`<path d="M42 31C42 31 33.5 22.5 33.5 16.8A8.5 8.5 0 0 1 50.5 16.8C50.5 22.5 42 31 42 31Z" fill="#fff"/>`:pin)},
};
module.exports={opciones,defs};
