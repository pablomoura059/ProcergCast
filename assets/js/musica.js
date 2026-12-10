// Música de fundo das partidas. Segue o mesmo botão 🔊/🔇 dos jogos (chave 'cd-mute').
(()=>{
  const LISTA=['/assets/musica/1.mp3','/assets/musica/2.mp3'];
  const a=new Audio();a.preload='auto';a.volume=.35;
  let i=0,t=0;
  try{const s=JSON.parse(sessionStorage.getItem('pc-musica')||'{}');if(s.i>=0&&s.i<LISTA.length){i=s.i;t=s.t||0}}catch(e){}
  const mudo=()=>{try{return localStorage.getItem('cd-mute')==='1'}catch(e){return false}};
  let carregada=false;
  function carrega(){a.src=LISTA[i];carregada=true;if(t){a.addEventListener('loadedmetadata',()=>{try{a.currentTime=t}catch(e){}t=0},{once:true})}}
  function toca(){if(mudo()||document.hidden)return;if(!carregada)carrega();a.play().catch(()=>{})}
  a.addEventListener('ended',()=>{i=(i+1)%LISTA.length;t=0;carrega();toca()});
  // navegador só deixa tocar som depois de um toque na tela
  const gesto=()=>setTimeout(()=>{if(mudo())a.pause();else toca()},0);
  document.addEventListener('pointerdown',gesto,true);
  document.addEventListener('click',e=>{if(e.target.closest('.snd'))gesto()},true);
  document.addEventListener('visibilitychange',()=>{if(document.hidden)a.pause();else if(!a.paused||carregada)toca()});
  const salva=()=>{try{sessionStorage.setItem('pc-musica',JSON.stringify({i,t:a.currentTime||t}))}catch(e){}};
  addEventListener('pagehide',salva);setInterval(salva,3000);
  toca();
})();
