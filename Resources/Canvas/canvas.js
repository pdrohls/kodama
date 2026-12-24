"use strict";
const $ = id => document.getElementById(id);
const palco = $("palco"), ctx = palco.getContext("2d");
const parado = matchMedia("(prefers-reduced-motion: reduce)");
const CORES = { Vermelho: "#e5352b", Laranja: "#ff8a2b", Amarelo: "#ffd42e", Verde: "#2fa35a", Azul: "#2f6fed", Roxo: "#7d4be0", Rosa: "#ff8fc0", Marrom: "#7a4d2b", Bege: "#e2cfae", Preto: "#111", Cinza: "#8e8e93", Branco: "#fff" };
const CELULA = { x: 132, y: 122, lado: 100 };

const itens = new Map();      // id → { dados, x, y, s, a: posição atual; tx, ty, ts, ta: destino }
let lista = [], temas = [], revisao = 0, pendentes = 0, ilhas = [];
let modo = localStorage.modo || "tema", tag = null, conjunto = null, soFavoritas = false, busca = null, foco = null, parecidas = [];
const escolhidas = new Set();
const cam = { x: 0, y: 0, z: 0.5, tx: 0, ty: 0, tz: 0.5 };
let camAntes = null, larg = 0, alt = 0, dpr = 1, sujo = true, primeira = true;
const mouse = { x: -9999, y: -9999, forca: 0, dentro: false };

// ---------- Conversa com o Kodama ----------

async function api(caminho, opcoes = {}) {
  let resposta;
  try {
    resposta = await fetch("/api/" + caminho, { ...opcoes, headers: { "X-Kodama": "1", ...opcoes.headers } });
  } catch { throw new Error("O Kodama está fechado. Abra o app e tente de novo."); }
  const corpo = await resposta.json().catch(() => ({}));
  if (!resposta.ok) throw new Error(corpo.erro || "Algo deu errado.");
  return corpo;
}
const enviar = (caminho, metodo, corpo) => api(caminho, { method: metodo, body: corpo === undefined ? undefined : JSON.stringify(corpo) });
const tentar = async acao => { try { return await acao(); } catch (erro) { avisar(erro.message); } };

async function atualizar() {
  const r = await api("imagens?revisao=" + revisao);
  pendentes = r.pendentes;
  if (!r.imagens) return;
  revisao = r.revisao;
  temas = r.temas;
  lista = r.imagens;
  const vivos = new Set(lista.map(i => i.id));
  for (const id of itens.keys()) if (!vivos.has(id)) { itens.delete(id); escolhidas.delete(id); }
  for (const dados of lista) {
    const item = itens.get(dados.id);
    if (item) item.dados = dados; else itens.set(dados.id, { dados, novo: true, x: 0, y: 0, s: 0, a: 0, tx: 0, ty: 0, ts: 1, ta: 1 });
  }
  if (foco && !vivos.has(foco)) return sairDoFoco();
  if (busca) busca.ids = (await api("busca?q=" + encodeURIComponent(busca.texto))).ids;
  arrumar(primeira);
  if (primeira && lista.length) {
    primeira = false;
    abrirPeloEndereco();
  }
  if (foco && !$("ficha").contains(document.activeElement)) mostrarFicha();
}

async function vigiar() {
  if (!document.hidden) { try { await atualizar(); if (avisoFixo) fecharAviso(); } catch (erro) { avisar(erro.message, null, true); } }
  setTimeout(vigiar, pendentes ? 1500 : 3000);
}

// ---------- Organização ----------

const principal = t => t.split("/")[0];
const contar = (mapa, chave) => mapa.set(chave, (mapa.get(chave) || 0) + 1);

function visiveis() {
  let r = lista;
  if (busca) r = busca.ids.map(id => itens.get(id)?.dados).filter(Boolean);
  if (soFavoritas) r = r.filter(i => i.favorite);
  if (conjunto) r = r.filter(i => i.group === conjunto);
  if (tag) r = r.filter(i => i.tags.some(t => t === tag || t.startsWith(tag + "/")));
  return r;
}

function agrupar(imagens) {
  const grupos = new Map();
  const por = (i, nome, chave = nome) => { if (!grupos.has(chave)) grupos.set(chave, { nome, chave, imagens: [] }); grupos.get(chave).imagens.push(i); };
  if (busca) { for (const i of imagens) por(i, busca.texto); return [...grupos.values()]; }
  if (conjunto) { for (const i of imagens) por(i, "Conjunto"); return [...grupos.values()]; }
  const tamanho = new Map();
  for (const i of imagens) if (i.group) contar(tamanho, i.group);
  for (const i of imagens) {
    if (modo === "cor") por(i, i.colors[0] || "Sem cor");
    else if (modo === "conjunto") tamanho.get(i.group) > 1 ? por(i, i.title || "Conjunto", "g" + i.group) : por(i, "Avulsas");
    else if (modo === "tudo") por(i, tag ? tag.replace("/", " › ") : "Tudo");
    else if (tag) {
      const t = i.tags.find(t => t === tag || t.startsWith(tag + "/"));
      por(i, tag.includes("/") ? tag.split("/")[1] : t.split("/")[1] || "Geral", t);
    } else i.tags.length ? por(i, principal(i.tags[0])) : por(i, i.analyzed ? "Sem tema" : "Novas");
  }
  const ordemCor = Object.keys(CORES);
  return [...grupos.values()].sort((a, b) => modo === "cor" ? ordemCor.indexOf(a.nome) - ordemCor.indexOf(b.nome) : b.imagens.length - a.imagens.length);
}

/// Posições em colmeia, da mais central para fora, formando uma ilha oval.
function colmeia(n, passo, fora = () => false) {
  const alcance = Math.ceil(Math.sqrt(n)) + 5, pontos = [];
  for (let l = -alcance; l <= alcance; l++) for (let c = -alcance; c <= alcance; c++) {
    const x = (c + (l & 1) / 2) * passo.x, y = l * passo.y;
    if (!fora(x, y)) pontos.push({ x, y, d: Math.hypot(x / 1.45, y) });
  }
  return pontos.sort((a, b) => a.d - b.d || a.y - b.y || a.x - b.x).slice(0, n);
}

function medida(dados, lado) {
  const razao = Math.min(Math.max(dados.width / dados.height, 0.4), 2.5);
  const w = Math.min(lado * Math.sqrt(razao), lado * 1.2), h = Math.min(w / razao, lado * 1.15);
  return { w: h * razao, h };
}

function arrumar(enquadrarDepois) {
  for (const item of itens.values()) item.ta = 0;
  if (foco) arrumarFoco(); else arrumarIlhas();
  for (const item of itens.values()) if (item.novo) { item.novo = false; item.x = item.tx; item.y = item.ty; item.s = item.ts * 0.6; }
  desenharTemas();
  $("vazio").hidden = !!ilhas.length || !!foco;
  if (!ilhas.length && !foco) {
    const [titulo, texto] = !lista.length ? ["Seu canvas está vazio", "Arraste imagens para cá, cole com ⌘V ou cole o link de uma imagem ou de um post."]
      : busca ? ["Nada parecido", "Tente outra palavra, como uma cor, um objeto ou um tema."]
      : soFavoritas ? ["Nenhuma favorita aqui", "Abra uma imagem e clique em Favoritar."] : ["Nenhuma imagem aqui", "Volte para ver tudo."];
    $("vazio").firstElementChild.textContent = titulo;
    $("vazio").lastElementChild.textContent = texto;
  }
  if (enquadrarDepois) enquadrar(primeira);
  sujo = true;
}

function arrumarIlhas() {
  const prontas = [];
  for (const grupo of agrupar(visiveis())) {
    if (modo !== "tudo" && !busca) {
      // Um conjunto fica junto dentro da ilha, a partir da imagem mais nova dele.
      const lugar = new Map();
      grupo.imagens.forEach((i, n) => { if (i.group && !lugar.has(i.group)) lugar.set(i.group, n); });
      grupo.imagens = grupo.imagens.map((i, n) => [i, i.group ? lugar.get(i.group) : n, n]).sort((a, b) => a[1] - b[1] || a[2] - b[2]).map(p => p[0]);
    }
    const pontos = colmeia(grupo.imagens.length, CELULA);
    const rx = Math.max(...pontos.map(p => Math.abs(p.x))) + CELULA.x / 2, ry = Math.max(...pontos.map(p => Math.abs(p.y))) + CELULA.y / 2;
    // Procura o primeiro lugar livre em uma espiral que começa no centro.
    let x = 0, y = 0;
    for (let passo = 0; passo < 4000; passo++) {
      const angulo = passo * 0.35, raio = passo * 9;
      x = Math.cos(angulo) * raio * 1.6; y = Math.sin(angulo) * raio;
      if (!prontas.some(i => Math.abs(i.x - x) < i.rx + rx + 110 && Math.abs(i.y - y) < i.ry + ry + 120)) break;
    }
    prontas.push({ ...grupo, x, y, rx, ry });
    grupo.imagens.forEach((dados, n) => {
      const item = itens.get(dados.id);
      item.tx = x + pontos[n].x; item.ty = y + pontos[n].y; item.ts = 1; item.ta = 1;
    });
  }
  ilhas = prontas;
}

function arrumarFoco() {
  ilhas = [];
  const centro = itens.get(foco);
  Object.assign(centro, { tx: 0, ty: 0, ts: 3.6, ta: 1 });
  const m = medida(centro.dados, CELULA.lado * 3.6), folga = 95;
  const pontos = colmeia(parecidas.length, { x: 182, y: 168 }, (x, y) => Math.abs(x) < m.w / 2 + folga && Math.abs(y) < m.h / 2 + folga);
  parecidas.forEach((id, n) => { const i = itens.get(id); if (i) Object.assign(i, { tx: pontos[n].x, ty: pontos[n].y, ts: 1.4, ta: 1 }); });
}

// ---------- Câmera ----------

function irPara(x, y, z, ja) {
  Object.assign(cam, { tx: x, ty: y, tz: Math.min(Math.max(z, 0.04), 6) });
  if (ja || parado.matches) Object.assign(cam, { x: cam.tx, y: cam.ty, z: cam.tz });
  sujo = true;
}

function enquadrar(ja) {
  if (foco) return irPara(larg > 900 ? 168 / 0.9 : 0, 0, Math.min(alt / 900, larg / 1250, 1), ja);
  if (!ilhas.length) return;
  const x0 = Math.min(...ilhas.map(i => i.x - i.rx)), x1 = Math.max(...ilhas.map(i => i.x + i.rx));
  const y0 = Math.min(...ilhas.map(i => i.y - i.ry - 50)), y1 = Math.max(...ilhas.map(i => i.y + i.ry));
  irPara((x0 + x1) / 2, (y0 + y1) / 2, Math.min((larg - 96) / (x1 - x0), (alt - 190) / (y1 - y0), 1.6), ja);
}

function aproximar(fator, sx = larg / 2, sy = alt / 2, ja) {
  const z = Math.min(Math.max(cam.tz * fator, 0.04), 6);
  const mx = (sx - larg / 2) / cam.tz + cam.tx, my = (sy - alt / 2) / cam.tz + cam.ty;
  irPara(mx - (sx - larg / 2) / z, my - (sy - alt / 2) / z, z, ja);
}

// ---------- Imagens ----------

/// Um logo preto sem fundo sumiria no canvas escuro, e um branco, no claro. Ganha um fundo que contrasta.
const fundos = new Map();
function fundoPara(img) {
  const c = document.createElement("canvas"); c.width = c.height = 32;
  const p = c.getContext("2d", { willReadFrequently: true }); p.drawImage(img, 0, 0, 32, 32);
  const px = p.getImageData(0, 0, 32, 32).data;
  let vazios = 0, luz = 0, cheios = 0;
  for (let i = 0; i < px.length; i += 4) {
    if (px[i + 3] < 40) vazios++;
    else if (px[i + 3] > 200) { cheios++; luz += px[i] * 0.3 + px[i + 1] * 0.59 + px[i + 2] * 0.11; }
  }
  // Só cantos arredondados não contam como imagem sem fundo.
  if (vazios < 100) return null;
  return cheios && luz / cheios > 150 ? "#1d1d1f" : "#f5f5f7";
}

const pequenas = new Map(), grandes = new Map();
let fila = [], carregando = 0;

function pequena(id) {
  const pronta = pequenas.get(id);
  if (pronta === undefined) { pequenas.set(id, null); fila.push(id); proxima(); }
  return pronta;
}
function proxima() {
  while (carregando < 6 && fila.length) {
    const id = fila.pop(), img = new Image();
    carregando++;
    const fim = () => { carregando--; sujo = true; proxima(); };
    img.onload = () => {
      // Já guarda com o canto arredondado, para desenhar centenas sem pesar.
      const c = document.createElement("canvas");
      c.width = img.naturalWidth; c.height = img.naturalHeight;
      const p = c.getContext("2d");
      p.beginPath(); p.roundRect(0, 0, c.width, c.height, Math.max(c.width, c.height) * 0.07); p.clip(); p.drawImage(img, 0, 0);
      const base = fundoPara(img);
      if (base) { fundos.set(id, base); p.globalCompositeOperation = "destination-over"; p.fillStyle = base; p.fillRect(0, 0, c.width, c.height); }
      pequenas.set(id, c); fim();
    };
    img.onerror = fim;
    img.src = "/mini/" + id;
  }
}
function grande(id) {
  let img = grandes.get(id);
  if (img) { grandes.delete(id); grandes.set(id, img); }
  else {
    img = new Image(); img.onload = () => { sujo = true; }; img.src = "/mini/" + id + "?t=720";
    grandes.set(id, img);
    if (grandes.size > 80) grandes.delete(grandes.keys().next().value);
  }
  return img.complete && img.naturalWidth ? img : null;
}

// ---------- Desenho ----------

let antes = performance.now(), estilo = {};
function lerEstilo() { const c = getComputedStyle(document.documentElement); estilo = { texto: c.getPropertyValue("--texto"), fraco: c.getPropertyValue("--fraco"), link: c.getPropertyValue("--link"), toque: c.getPropertyValue("--toque") }; sujo = true; }

function quadro(agora) {
  requestAnimationFrame(quadro);
  const dt = Math.min((agora - antes) / 1000, 0.05); antes = agora;
  const k = parado.matches ? 1 : 1 - Math.exp(-dt * 9);
  let mexe = false;
  const ir = (o, de, para, minimo) => { const d = o[para] - o[de]; if (Math.abs(d) > minimo) { o[de] += d * k; mexe = true; } else o[de] = o[para]; };
  if (velocidade.x || velocidade.y) {
    cam.tx = cam.x -= velocidade.x * dt / cam.z; cam.ty = cam.y -= velocidade.y * dt / cam.z;
    const freio = Math.exp(-dt * 5); velocidade.x *= freio; velocidade.y *= freio;
    if (Math.hypot(velocidade.x, velocidade.y) < 8) velocidade.x = velocidade.y = 0;
    mexe = true;
  }
  ir(cam, "x", "tx", 0.05 / cam.z); ir(cam, "y", "ty", 0.05 / cam.z); ir(cam, "z", "tz", cam.z * 0.0005);
  for (const i of itens.values()) { ir(i, "x", "tx", 0.1); ir(i, "y", "ty", 0.1); ir(i, "s", "ts", 0.002); ir(i, "a", "ta", 0.01); }
  const lupa = mouse.dentro && !arrasto && !foco && !parado.matches ? 1 : 0;
  if (Math.abs(lupa - mouse.forca) > 0.005) { mouse.forca += (lupa - mouse.forca) * k; mexe = true; } else mouse.forca = lupa;
  if (mexe || sujo) { sujo = false; desenhar(); }
}

function desenhar() {
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, larg, alt);
  ctx.imageSmoothingQuality = "high";
  const alcance = 210, desenhos = [];
  for (const i of itens.values()) {
    i.tela = null;
    if (i.a < 0.02) continue;
    const m = medida(i.dados, CELULA.lado * i.s);
    let w = m.w * cam.z, h = m.h * cam.z, x = (i.x - cam.x) * cam.z + larg / 2, y = (i.y - cam.y) * cam.z + alt / 2, perto = 0;
    if (mouse.forca > 0) {
      const dx = x - mouse.x, dy = y - mouse.y, d = Math.hypot(dx, dy);
      if (d < alcance) {
        // Efeito de lupa: quem está perto do mouse cresce e empurra os vizinhos.
        const f = 1 - d / alcance;
        const teto = Math.max(1, 170 / Math.max(w, h));
        perto = f * f * mouse.forca;
        const cresce = 1 + (Math.min(teto, 3) - 1) * perto;
        const empurra = d > 0 ? 1 + 0.9 * f * f * mouse.forca * Math.min(1, teto - 1) : 1;
        w *= cresce; h *= cresce; x = mouse.x + dx * empurra; y = mouse.y + dy * empurra;
      }
    }
    if (x + w / 2 < -40 || x - w / 2 > larg + 40 || y + h / 2 < -40 || y - h / 2 > alt + 40) continue;
    i.tela = { x: x - w / 2, y: y - h / 2, w, h };
    desenhos.push([i, perto + (i.dados.id === foco ? 9 : 0)]);
  }
  desenhos.sort((a, b) => a[1] - b[1]);
  // Os títulos ficam atrás, para não cobrir a imagem ampliada.
  ctx.textAlign = "center"; ctx.textBaseline = "alphabetic";
  for (const ilha of ilhas) {
    const x = (ilha.x - cam.x) * cam.z + larg / 2, y = (ilha.y - ilha.ry - cam.y) * cam.z + alt / 2 - 12;
    ctx.font = "14px -apple-system, system-ui";
    const w = ctx.measureText(ilha.nome).width, n = String(ilha.imagens.length);
    ilha.tela = { x: x - w / 2 - 10, y: y - 20, w: w + 40, h: 30 };
    ctx.fillStyle = estilo.texto; ctx.fillText(ilha.nome, x, y);
    ctx.font = "12px -apple-system, system-ui"; ctx.fillStyle = estilo.fraco; ctx.textAlign = "left"; ctx.fillText(n, x + w / 2 + 6, y); ctx.textAlign = "center";
  }
  for (const [i] of desenhos) {
    const { x, y, w, h } = i.tela, maior = Math.max(w, h) * dpr;
    ctx.globalAlpha = Math.min(i.a, 1);
    const p = pequena(i.dados.id), g = maior > 280 ? grande(i.dados.id) : null, raio = Math.max(w, h) * 0.07;
    if (g) { ctx.save(); ctx.beginPath(); ctx.roundRect(x, y, w, h, Math.min(raio, 22)); ctx.clip(); if (fundos.has(i.dados.id)) { ctx.fillStyle = fundos.get(i.dados.id); ctx.fillRect(x, y, w, h); } cobrir(g, x, y, w, h); ctx.restore(); }
    else if (p) cobrir(p, x, y, w, h);
    else { ctx.fillStyle = estilo.toque; ctx.beginPath(); ctx.roundRect(x, y, w, h, raio); ctx.fill(); }
    if (escolhidas.has(i.dados.id)) { ctx.strokeStyle = estilo.link; ctx.lineWidth = 3; ctx.beginPath(); ctx.roundRect(x - 3, y - 3, w + 6, h + 6, raio + 3); ctx.stroke(); }
  }
  ctx.globalAlpha = 1;
  $("nivel").textContent = Math.round(cam.tz * 100) + "%";
}

function cobrir(img, x, y, w, h) {
  const iw = img.naturalWidth || img.width, ih = img.naturalHeight || img.height, e = Math.max(w / iw, h / ih), sw = w / e, sh = h / e;
  ctx.drawImage(img, (iw - sw) / 2, (ih - sh) / 2, sw, sh, x, y, w, h);
}

function tamanhoDaTela() {
  larg = innerWidth; alt = innerHeight; dpr = Math.min(devicePixelRatio || 1, 2);
  palco.width = larg * dpr; palco.height = alt * dpr;
  sujo = true;
}

// ---------- Mouse e teclado ----------

let arrasto = null;
const velocidade = { x: 0, y: 0 };
const dentro = (r, x, y) => r && x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h;
function embaixo(x, y) {
  let melhor = null, d0 = Infinity;
  for (const i of itens.values()) if (i.ta > 0 && dentro(i.tela, x, y)) {
    const d = Math.hypot(i.tela.x + i.tela.w / 2 - x, i.tela.y + i.tela.h / 2 - y);
    if (d < d0) { melhor = i; d0 = d; }
  }
  return melhor;
}
const rotulo = (x, y) => ilhas.find(i => dentro(i.tela, x, y));

palco.addEventListener("pointerdown", e => {
  if (e.button) return;
  document.activeElement?.blur();
  palco.setPointerCapture(e.pointerId);
  arrasto = { x: e.clientX, y: e.clientY, x0: e.clientX, y0: e.clientY, t: e.timeStamp, andou: false };
  velocidade.x = velocidade.y = 0;
});
palco.addEventListener("pointermove", e => {
  Object.assign(mouse, { x: e.clientX, y: e.clientY, dentro: true });
  sujo = true;
  if (!arrasto) { palco.style.cursor = embaixo(e.clientX, e.clientY) || rotulo(e.clientX, e.clientY) ? "pointer" : "default"; return; }
  if (!arrasto.andou && Math.hypot(e.clientX - arrasto.x0, e.clientY - arrasto.y0) < 4) return;
  arrasto.andou = true;
  palco.style.cursor = "grabbing";
  const dx = e.clientX - arrasto.x, dy = e.clientY - arrasto.y, dt = Math.max(e.timeStamp - arrasto.t, 1) / 1000;
  irPara(cam.x - dx / cam.z, cam.y - dy / cam.z, cam.z, true);
  velocidade.x = 0; velocidade.y = 0;
  arrasto = { ...arrasto, x: e.clientX, y: e.clientY, t: e.timeStamp, vx: dx / dt, vy: dy / dt };
});
palco.addEventListener("pointerup", e => {
  const fim = arrasto; arrasto = null;
  palco.style.cursor = "default";
  if (!fim) return;
  if (fim.andou) { if (e.timeStamp - fim.t < 60 && !parado.matches) { velocidade.x = fim.vx || 0; velocidade.y = fim.vy || 0; } return; }
  const item = embaixo(e.clientX, e.clientY);
  if (item && e.shiftKey) return escolher(item.dados.id);
  if (item) return item.dados.id === foco ? ampliar() : focar(item.dados.id);
  const ilha = rotulo(e.clientX, e.clientY);
  if (ilha) return abrirIlha(ilha);
  if (foco) sairDoFoco(); else if (escolhidas.size) limparEscolha();
});
palco.addEventListener("pointercancel", () => { arrasto = null; });
palco.addEventListener("pointerleave", () => { mouse.dentro = false; });
palco.addEventListener("wheel", e => {
  e.preventDefault();
  velocidade.x = velocidade.y = 0;
  const passo = e.deltaMode ? 16 : 1;
  if (e.ctrlKey || e.metaKey) aproximar(Math.exp(-e.deltaY * passo * 0.01), e.clientX, e.clientY, true);
  else irPara(cam.x + e.deltaX * passo / cam.z, cam.y + e.deltaY * passo / cam.z, cam.z, true);
}, { passive: false });
let pinca = 1;
addEventListener("gesturestart", e => { e.preventDefault(); pinca = 1; });
addEventListener("gesturechange", e => { e.preventDefault(); aproximar(e.scale / pinca, e.clientX, e.clientY, true); pinca = e.scale; });
document.addEventListener("wheel", e => { if (e.ctrlKey) e.preventDefault(); }, { passive: false });

addEventListener("keydown", e => {
  if ($("grande").open) return;
  const escrevendo = /INPUT|TEXTAREA/.test(document.activeElement?.tagName);
  if (e.key === "Escape") {
    if (escrevendo) document.activeElement.blur();
    else if (foco) sairDoFoco(); else if (escolhidas.size) limparEscolha(); else voltar();
  } else if (!escrevendo && !e.metaKey && !e.ctrlKey && !e.altKey) {
    if (e.key === "/") { e.preventDefault(); $("campo").focus(); }
    else if (e.key === "+" || e.key === "=") aproximar(1.4);
    else if (e.key === "-") aproximar(1 / 1.4);
    else if (e.key === "0") enquadrar();
    else if (e.key === " " && foco && document.activeElement.tagName !== "BUTTON") { e.preventDefault(); ampliar(); }
  }
});

// ---------- Navegar ----------

function abrirIlha(ilha) {
  if (modo === "tema" && !tag && !busca && !conjunto && !["Sem tema", "Novas"].includes(ilha.nome)) return filtrar(ilha.nome);
  irPara(ilha.x, ilha.y, Math.min((larg - 160) / (ilha.rx * 2), (alt - 260) / (ilha.ry * 2), 2));
}
function filtrar(nova) { tag = nova; conjunto = null; limparBusca(); fecharFoco(); arrumar(true); }
function voltar() {
  if (busca || conjunto) { conjunto = null; limparBusca(); }
  else if (tag) tag = tag.includes("/") ? principal(tag) : null;
  else soFavoritas = false;
  arrumar(true);
}
function verTudo() { tag = conjunto = null; soFavoritas = false; limparBusca(); fecharFoco(); arrumar(true); }

function desenharTemas() {
  const nav = $("temas"), contagem = new Map(), pai = tag && principal(tag);
  for (const i of lista) for (const t of new Set(i.tags.map(t => pai ? (t.startsWith(pai + "/") ? t : null) : principal(t)))) if (t) contar(contagem, t);
  const botao = (texto, alvo, ativo) => {
    const b = document.createElement("button");
    b.textContent = texto; b.setAttribute("aria-pressed", ativo); b.onclick = () => filtrar(alvo);
    return b;
  };
  const nomes = [...contagem].sort((a, b) => b[1] - a[1]).map(([t]) => t);
  nav.replaceChildren(...(pai ? [botao("‹ Todos", null, false), botao(pai, pai, tag === pai)] : []), ...nomes.map(t => botao(pai ? t.split("/")[1] : t, t, tag === t)));
  $("favoritas").setAttribute("aria-pressed", soFavoritas);
  for (const b of $("modos").children) b.setAttribute("aria-checked", b.dataset.modo === modo);
}

async function focar(id) {
  const ids = (await tentar(() => api("parecidas/" + id)))?.ids;
  if (!ids || !itens.has(id)) return;
  if (!foco) camAntes = { ...cam };
  foco = id;
  parecidas = ids.filter(p => itens.has(p));
  history.replaceState(null, "", "#" + id);
  limparEscolha();
  arrumar(true);
  mostrarFicha();
}
function fecharFoco() {
  if (!foco) return;
  document.activeElement?.blur();
  foco = null; parecidas = [];
  $("ficha").hidden = true;
  history.replaceState(null, "", "/");
}
function sairDoFoco() {
  fecharFoco();
  arrumar(!camAntes);
  if (camAntes) irPara(camAntes.tx, camAntes.ty, camAntes.tz);
  camAntes = null;
}
function abrirPeloEndereco() { const id = location.hash.slice(1); if (itens.has(id) && id !== foco) focar(id); }
addEventListener("hashchange", abrirPeloEndereco);

function ampliar() {
  const item = itens.get(foco); if (!item) return;
  const img = $("grande").firstElementChild;
  img.src = "/imagem/" + foco; img.alt = item.dados.title; img.style.background = fundos.get(foco) || "";
  $("grande").showModal();
}
$("grande").onclick = () => $("grande").close();
$("grande").onclose = () => { $("grande").firstElementChild.removeAttribute("src"); };
$("grande").onkeydown = e => { if (e.key === " ") { e.preventDefault(); $("grande").close(); } };

// ---------- Ficha ----------

function ficha(texto, aoAbrir, aoTirar, cor) {
  const caixa = document.createElement("span"), abrir = document.createElement("button");
  if (cor) { const bola = document.createElement("i"); bola.style.background = cor; abrir.append(bola); }
  abrir.append(texto); abrir.onclick = aoAbrir; caixa.append(abrir);
  if (aoTirar) { const x = document.createElement("button"); x.textContent = "×"; x.setAttribute("aria-label", "Tirar " + texto); x.onclick = aoTirar; caixa.append(x); }
  return caixa;
}

function mostrarFicha() {
  const d = itens.get(foco)?.dados; if (!d) return;
  $("ficha").hidden = false;
  $("lendo").hidden = d.analyzed || !pendentes;
  $("titulo").value = d.title; $("descricao").value = d.description; $("nota").value = d.note;
  $("tags").replaceChildren(...d.tags.map(t => ficha(t.replace("/", " › "), () => filtrar(t), () => mudar({ tags: d.tags.filter(o => o !== t) }))));
  $("cores").replaceChildren(...d.colors.map(c => ficha(c, () => { $("campo").value = c.toLowerCase(); fecharFoco(); procurar(true); }, null, CORES[c])));
  $("sugestoes").replaceChildren(...temas.map(t => new Option(t)));
  $("favoritar").setAttribute("aria-pressed", d.favorite); $("favoritar").textContent = d.favorite ? "Favorita" : "Favoritar";
  $("baixar").href = "/imagem/" + d.id + "?baixar=1";
  const partes = [`${d.width} × ${d.height}`];
  if (d.source && /^https?:/.test(d.source)) { const a = document.createElement("a"); a.href = d.source; a.target = "_blank"; a.rel = "noreferrer"; a.textContent = new URL(d.source).host.replace("www.", ""); partes.push(a); }
  const irmas = d.group ? lista.filter(i => i.group === d.group) : [];
  if (irmas.length > 1) { const b = document.createElement("button"); b.textContent = `Conjunto de ${irmas.length}`; b.onclick = () => { conjunto = d.group; tag = null; limparBusca(); fecharFoco(); arrumar(true); }; partes.push(b); }
  $("origem").replaceChildren(...partes.flatMap((p, n) => n ? [" · ", p] : [p]));
}

async function mudar(edicao, id = foco) {
  await tentar(async () => { await enviar("imagens/" + id, "PATCH", edicao); await atualizar(); });
  if (id === foco) mostrarFicha();
}
for (const [campo, nome] of [["titulo", "title"], ["descricao", "description"], ["nota", "note"]]) {
  let dono = null;
  $(campo).onfocus = () => { dono = foco; };
  $(campo).onchange = () => { if (dono) mudar({ [nome]: $(campo).value }, dono); };
  if (campo === "titulo") $(campo).onkeydown = e => { if (e.key === "Enter") e.target.blur(); };
}
const somarTag = () => {
  const nova = $("nova").value.trim(), d = itens.get(foco)?.dados;
  $("nova").value = "";
  if (nova && d) mudar({ tags: [...d.tags, nova] });
};
$("nova").onkeydown = e => { if (e.key === "Enter") { e.preventDefault(); somarTag(); } };
$("favoritar").onclick = () => mudar({ favorite: !itens.get(foco).dados.favorite });
$("ampliar").onclick = ampliar;
$("fechar").onclick = sairDoFoco;
$("reler").onclick = () => tentar(async () => { await enviar(`imagens/${foco}/ler`, "POST"); await atualizar(); mostrarFicha(); });
$("excluir").onclick = () => excluir([foco]);

async function excluir(ids) {
  await tentar(async () => {
    for (const id of ids) await enviar("imagens/" + id, "DELETE");
    limparEscolha();
    await atualizar();
    avisar(ids.length > 1 ? `${ids.length} imagens foram para a lixeira por 30 dias.` : "A imagem foi para a lixeira por 30 dias.", ["Desfazer", async () => {
      for (const id of ids) await enviar(`imagens/${id}/voltar`, "POST");
      await atualizar();
    }]);
  });
}

// ---------- Escolher várias ----------

function escolher(id) {
  if (!escolhidas.delete(id)) escolhidas.add(id);
  sujo = true;
  if (!escolhidas.size) return fecharAviso();
  const ids = [...escolhidas], botoes = [];
  if (ids.length > 1) botoes.push(["Agrupar", () => juntar(ids)]);
  botoes.push(["Favoritar", async () => { for (const i of ids) await enviar("imagens/" + i, "PATCH", { favorite: true }); limparEscolha(); await atualizar(); }], ["Excluir", () => excluir(ids)]);
  avisar(ids.length > 1 ? `${ids.length} escolhidas` : "1 escolhida", botoes, true);
}
function limparEscolha() { if (escolhidas.size) { escolhidas.clear(); fecharAviso(); sujo = true; } }
async function juntar(ids) {
  await enviar("conjunto", "POST", { ids, juntas: true });
  limparEscolha();
  await atualizar();
  avisar("Pronto, elas agora são um conjunto.", ["Desfazer", async () => { await enviar("conjunto", "POST", { ids, juntas: false }); await atualizar(); }]);
}

// ---------- Buscar e salvar ----------

const ehLink = t => /^(https?:\/\/)?[^\s/]+\.[a-z]{2,}(\/\S*)?$/i.test(t);
let relogio;
function limparBusca() { clearTimeout(relogio); busca = null; $("campo").value = ""; $("limpar").hidden = true; }
async function procurar(ja) {
  clearTimeout(relogio);
  const texto = $("campo").value.trim();
  $("limpar").hidden = !texto;
  if (!texto || ehLink(texto)) { if (busca) { busca = null; arrumar(true); } return; }
  relogio = setTimeout(() => tentar(async () => {
    const { ids } = await api("busca?q=" + encodeURIComponent(texto));
    if ($("campo").value.trim() !== texto) return;
    busca = { texto, ids }; tag = conjunto = null;
    fecharFoco();
    arrumar(true);
  }), ja ? 0 : 220);
}
$("campo").oninput = () => procurar();
$("limpar").onclick = () => { limparBusca(); arrumar(true); $("campo").focus(); };
$("barra").onsubmit = e => {
  e.preventDefault();
  const texto = $("campo").value.trim();
  if (ehLink(texto)) { limparBusca(); salvarLink(texto); } else procurar(true);
};

async function salvarLink(url) {
  avisar("Buscando as imagens do link", null, true);
  await tentar(async () => {
    const { ids } = await enviar("link", "POST", { url });
    await atualizar();
    avisar(ids.length > 1 ? `${ids.length} imagens salvas como um conjunto.` : "Imagem salva.", ids.length > 1
      ? ["Separar", async () => { await enviar("conjunto", "POST", { ids, juntas: false }); await atualizar(); }] : ["Ver", () => focar(ids[0])]);
  });
}

async function salvarArquivos(arquivos) {
  const ids = [], erros = [];
  let n = 0;
  for (const arquivo of arquivos) {
    n++;
    avisar(arquivos.length > 1 ? `Salvando ${n} de ${arquivos.length}` : "Salvando", null, true);
    try { ids.push(...(await api("imagens", { method: "POST", body: arquivo })).ids); } catch (erro) { erros.push(erro.message); }
  }
  await tentar(atualizar);
  const unicas = [...new Set(ids)];
  if (!unicas.length) return avisar(erros[0] || "Nada para salvar.");
  const falha = erros.length ? ` ${erros.length} não ${erros.length > 1 ? "abriram" : "abriu"}.` : "";
  // Imagens que chegam juntas nem sempre têm relação; quem decide é a pessoa.
  if (unicas.length > 1) avisar(`${unicas.length} imagens salvas.${falha}`, ["Agrupar como conjunto", () => juntar(unicas)]);
  else avisar("Imagem salva." + falha, ["Ver", () => focar(unicas[0])]);
}

$("subir").onclick = () => $("arquivos").click();
$("arquivos").onchange = e => { const a = [...e.target.files]; e.target.value = ""; if (a.length) salvarArquivos(a); };
addEventListener("paste", e => {
  const arquivos = [...e.clipboardData.files].filter(f => f.type.startsWith("image/"));
  if (arquivos.length) { e.preventDefault(); return salvarArquivos(arquivos); }
  if (/INPUT|TEXTAREA/.test(document.activeElement?.tagName)) return;
  const texto = e.clipboardData.getData("text").trim();
  if (ehLink(texto)) salvarLink(texto);
});
let camadas = 0;
addEventListener("dragenter", e => { e.preventDefault(); camadas++; $("solte").hidden = false; });
addEventListener("dragleave", () => { if (--camadas <= 0) { camadas = 0; $("solte").hidden = true; } });
addEventListener("dragover", e => e.preventDefault());
addEventListener("drop", e => {
  e.preventDefault(); camadas = 0; $("solte").hidden = true;
  const arquivos = [...e.dataTransfer.files].filter(f => f.type.startsWith("image/"));
  if (arquivos.length) return salvarArquivos(arquivos);
  const link = e.dataTransfer.getData("text/uri-list").split("\n").find(l => l && !l.startsWith("#"))?.trim();
  if (link && /^https?:/.test(link)) salvarLink(link); else avisar("Não encontrei imagens no que você soltou.");
});

// ---------- Avisos e botões ----------

let avisoFixo = false, avisoFim;
function avisar(texto, botoes, fixo = false) {
  clearTimeout(avisoFim);
  avisoFixo = fixo && !botoes;
  const partes = (botoes ? Array.isArray(botoes[0]) ? botoes : [botoes] : []).map(([nome, acao]) => {
    const b = document.createElement("button");
    b.textContent = nome; b.onclick = () => { fecharAviso(); tentar(acao); };
    return b;
  });
  const t = document.createElement("span"); t.textContent = texto;
  $("aviso").replaceChildren(t, ...partes);
  $("aviso").hidden = false;
  if (!fixo) avisoFim = setTimeout(fecharAviso, botoes ? 9000 : 5000);
}
function fecharAviso() { clearTimeout(avisoFim); avisoFixo = false; $("aviso").hidden = true; }

$("inicio").onclick = verTudo;
$("favoritas").onclick = () => { soFavoritas = !soFavoritas; fecharFoco(); arrumar(true); };
$("modos").onclick = e => { const m = e.target.dataset.modo; if (!m) return; modo = localStorage.modo = m; conjunto = null; limparBusca(); fecharFoco(); arrumar(true); };
$("mais").onclick = () => aproximar(1.4);
$("menos").onclick = () => aproximar(1 / 1.4);
$("nivel").onclick = () => enquadrar();
addEventListener("resize", tamanhoDaTela);
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", lerEstilo);

if (!["tema", "cor", "conjunto", "tudo"].includes(modo)) modo = "tema";
tamanhoDaTela();
lerEstilo();
desenharTemas();
requestAnimationFrame(quadro);
vigiar();
