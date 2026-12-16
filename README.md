# ProcergCast

Portal de jogos do ProcergCast, com login. Jogos (modo local, um celular passando de mão em mão):

- **Cidade Dorme** → `/cidade-dorme` (sala local ou **sala online**: cada um no seu celular, entra pelo código ou pelo link `/cidade-dorme?sala=ABCD`; dá pra jogar a partida inteira online, com chat, votação e tempo)
- **Impostor** → `/impostor`
- **Palavra Proibida** → `/palavra-proibida` (times, descreva a palavra sem falar as proibidas)

Site estático (HTML + JS puro, sem build), login com **Supabase Auth**, hospedagem na **Vercel**.

## Estrutura

```
index.html              → login, cadastro, esqueci a senha e a lista de jogos
cidade-dorme/index.html → Cidade Dorme (só abre com login)
impostor/index.html     → Impostor (só abre com login)
palavra-proibida/index.html → Palavra Proibida (só abre com login)
supabase/               → SQL das tabelas
assets/js/config.js     → URL e anon key do Supabase  ← preencher
assets/js/auth.js       → cliente Supabase e funções de login
assets/js/palavras.js   → lista de palavras + dicas (Impostor e Palavra Proibida)
assets/js/musica.js     → música de fundo das partidas (arquivos em assets/musica/)
assets/                 → logo e ícones
vercel.json             → URLs limpas (/cidade-dorme)
```

## 1. Supabase

1. Crie um projeto em https://supabase.com.
2. Em **Project Settings → API**, copie a **Project URL** e a **anon public key** para `assets/js/config.js`.
   (Nunca use a `service_role` key no site.)
3. Em **Authentication → URL Configuration**:
   - **Site URL**: o endereço da Vercel, ex.: `https://procergcast.vercel.app`
   - **Redirect URLs**: adicione o mesmo endereço com `/**` no fim, e `http://localhost:3000/**` se for testar no PC.
4. Em **Authentication → Providers → Email**: deixe **Confirm email** ligado se quiser que cada conta confirme o e-mail
   (desligue para testar mais rápido).

### Banco de dados

Rode os arquivos da pasta `supabase/` em ordem no **SQL Editor** do Supabase (New query → colar → Run):

- `01_grupos.sql` → grupos de jogadores salvos (usados em todos os jogos).
- `02_categorias.sql` → categorias de palavras da galera (Impostor e Palavra Proibida).
- `03_salas_online.sql` → salas online do Cidade Dorme. O sorteio roda no servidor (função `sortear`): cada jogador só consegue ler a própria carta, e só o narrador da rodada lê todas. Salas paradas há 2 dias são apagadas sozinhas.
- `04_chat_sala.sql` → chat da sala online (só quem está na sala lê e escreve, com o próprio nome). Reações e cutucadas vão direto pelo tempo real, sem salvar.
- `05_partida_online.sql` → partida online completa do Cidade Dorme: o app é o narrador (noite → dia → votação, com tempo), tudo decidido no servidor. Funções principais: `iniciar_partida`, `acao_noite`, `votar`, `avancar`.
- `06_pronto_voto_anonimo.sql` → botão "pronto pra votar" para todos (quando todo mundo marca, começa a votação) e voto anônimo (só aparece quantos votaram e o placar sem nomes).
- `07_ranking.sql` → ranking da sala (`ranking_sala`): começa zerado em cada sala e soma as partidas online jogadas nela (vitórias como assassino, primeiro voto num assassino e salvamentos do médico). Some junto com a sala. Quem pontua é o servidor (`_pontua`), chamado por `_checa_fim` e `_tenta_avancar` do 05: reaplique essas duas funções depois de rodar o 07.

Cada usuário só vê e altera os próprios dados.

## 2. GitHub

Suba esta pasta para um repositório (ex.: `procergcast`).

## 3. Vercel

1. Em https://vercel.com → **Add New → Project** → importe o repositório do GitHub.
2. Framework Preset: **Other**. Sem build command, sem output directory.
3. **Deploy**. A cada push no GitHub, a Vercel publica sozinha.

## Testar no computador

```bash
npx serve .
```

Abra http://localhost:3000.

## Adicionar um jogo novo

Crie uma pasta (ex.: `/quiz/index.html`), coloque no fim da página:

```html
<script type="module">
import { requireUser } from '/assets/js/auth.js';
await requireUser();
</script>
```

e adicione um cartão do jogo em `index.html`, dentro de `<div class="games">`.
