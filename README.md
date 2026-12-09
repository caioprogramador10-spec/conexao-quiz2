# Conexão Quiz — Plataforma corporativa de quizzes

Plataforma de aprendizagem gamificada com **partidas ao vivo por PIN**, **desafios individuais**, **rankings** e **administração**, feita com **HTML5 + CSS3 + JavaScript puro (ES modules)** e **Supabase** (Auth, PostgreSQL, Realtime e Storage). Sem frameworks e sem etapa de build.

---

## 1. Estrutura de pastas

```
quiz-corporativo/
├── index.html              Página inicial (apresentação + atalhos)
├── login.html              Entrada só com o nome (participantes) ou senha (administrador)
├── dashboard.html          Início: saudação, indicadores, ações rápidas
├── biblioteca.html         Biblioteca de quizzes (busca, filtros, ações)
├── editor-quiz.html        Editor completo de quizzes
├── criar-sala.html         Apresentador escolhe o quiz e gera o PIN
├── apresentar.html         Tela do apresentador: lobby → perguntas → placar → pódio
├── entrar.html             Entrada por PIN ou QR Code + nome (cria o acesso de quem ainda não entrou)
├── jogar.html              Tela do participante: espera → resposta → resultado → pódio
├── desafio.html            Modo individual (instruções + perguntas)
├── resultado.html          Resultado e revisão de uma tentativa individual
├── partidas.html           Lista de partidas + ranking/relatório por partida
├── ranking.html            Ranking geral, mensal, semanal e por quiz (com pódio)
├── historico.html          Histórico e indicadores individuais
├── administracao.html      Painel administrativo
├── configuracoes.html      Perfil, foto, tema e sessão
├── assets/logo.png          Logo (cabeçalhos e ícone de atalho)
├── assets/favicon.png       Favicon das abas
├── css/
│   ├── global.css          Tokens (tema escuro/claro), layout, componentes
│   ├── auth.css  dashboard.css  quiz.css  game.css  ranking.css  admin.css
├── js/
│   ├── config/config.js    ← URL, chave pública do Supabase e e-mail da conta admin
│   ├── services/           Supabase, auth, quizzes, jogo, realtime, solo, ranking, admin, storage
│   ├── components/         Layout (sidebar/topbar), ícones, card de quiz, pódio
│   ├── utils/              DOM/escape, formatação pt-BR, toasts/modais/loading, tema
│   ├── auth/  dashboard/  quiz/  game/  ranking/  admin/  settings/   (um módulo por tela)
└── database/
    ├── migrations/
    │   ├── 001_schema.sql                 Tabelas, tipos, constraints e índices
    │   ├── 002_auth_and_helpers.sql       Bloqueio de domínio, perfil automático, proteção de papel
    │   ├── 003_quiz_functions.sql         RPCs do editor (salvar, publicar, duplicar, excluir)
    │   ├── 004_live_game_functions.sql    Motor do jogo ao vivo (estado, tempo e pontos no servidor)
    │   ├── 005_solo_ranking_admin.sql     Modo individual, rankings, estatísticas, admin
    │   ├── 006_rls_storage_realtime.sql   RLS, privilégios, buckets e Realtime
    │   ├── 007_acesso_por_nome.sql        Entrada só com o nome (login anônimo)
    │   ├── 008_admin_editar_excluir.sql   Admin edita/exclui usuários, quizzes, partidas e resultados
    │   └── 009_excluir_quiz_publicado.sql Excluir quiz já publicado/jogado (com opção de manter os pontos)
    ├── seed.sql                           Domínio autorizado e configurações iniciais
    ├── instalar_tudo.sql                  001 → 009 + seed em um único arquivo
    └── tests/security_and_game_tests.sql  Testes automatizados (rodam e fazem ROLLBACK)
```

> A tela de **lobby** existe nos dois lados da partida: no `apresentar.html` (PIN grande, participantes conectados, remover, iniciar) e no `jogar.html` (tela de espera do participante). Por isso não há um `lobby.html` separado.

---

## 2. Configuração do Supabase (passo a passo)

**Como funciona o acesso**
- **Participantes** entram só com o nome. Por baixo, o Supabase cria uma conta anônima guardada naquele navegador: pontos e histórico ficam ligados a ela enquanto a pessoa usar o mesmo navegador.
- **Administrador** entra clicando em *Sou administrador* e digitando a senha. É uma conta normal do Supabase (e-mail + senha); o e-mail fica em `ADMIN_EMAIL` no `config.js` e a **senha fica só no Supabase**, nunca no código.
- Papéis e permissões continuam no banco: ninguém se promove sozinho, e o admin pode tornar alguém *Apresentador* na tela **Administração**.

1. **Crie um projeto** em <https://supabase.com> (use um projeto só para o quiz).
2. **SQL Editor**: rode `database/instalar_tudo.sql` inteiro (ou as migrations 001 → 009 em ordem e depois o `seed.sql`, com o domínio da empresa).
3. **Authentication → Sign In / Providers**: ligue **Allow anonymous sign-ins** e clique em *Save*. Sem isso a entrada por nome não funciona.
4. **Authentication → Users → Add user → Create new user**: e-mail igual ao `ADMIN_EMAIL` do `config.js` (ex.: `admin@conexaorastreadores.com.br`, não precisa ser uma caixa de e-mail real), a senha do administrador e **Auto Confirm User** marcado. O domínio do e-mail precisa estar na lista de domínios autorizados (o `seed.sql` já cadastra).
5. **SQL Editor**: transforme essa conta em administrador:
   ```sql
   update public.profiles set role = 'admin' where email = 'admin@conexaorastreadores.com.br';
   ```
6. **Authentication → URL Configuration**: *Site URL* = endereço do site (ex.: `https://usuario.github.io/conexao-quiz/`); em *Redirect URLs* adicione o mesmo endereço com `**` no final e `http://localhost:5500/**` para testes.
7. **Project Settings → API**: copie *Project URL* e a chave pública (**anon** / **publishable**) para `js/config/config.js`. **Nunca** use a chave `service_role` / `secret` no front-end.
8. **Recomendado**: em *Authentication → Attack Protection*, ative o CAPTCHA se o link do site for divulgado fora da empresa, e use uma senha forte para o administrador.

Storage (buckets `quiz-media` e `avatars`) e Realtime (tabelas `rooms`, `participants`, `answers`) são configurados pela migration 006 — não é preciso fazer nada no painel.

---

## 3. Executar localmente

Os módulos ES exigem um servidor HTTP (não abra pelo `file://`). Na pasta `quiz-corporativo`:

```powershell
python -m http.server 5500
```

Acesse <http://localhost:5500>. (Também funciona com a extensão *Live Server* do VS Code ou `npx serve`.)

## 4. Publicar

É um site estático: publique a pasta `quiz-corporativo/` em Netlify, Vercel, Cloudflare Pages, GitHub Pages, Azure Static Web Apps ou qualquer servidor web (IIS/Nginx/Apache). Depois:

- adicione o domínio final em *Site URL* e *Redirect URLs* (passo 6);
- use HTTPS (obrigatório para câmera/área de transferência e recomendado para sessões).

---

## 5. Segurança — o que é garantido no backend

| Regra | Onde é aplicada |
|---|---|
| Contas com e-mail só de domínios autorizados; contas por nome são anônimas e entram como participante | Trigger `enforce_corporate_domain` **antes** do insert em `auth.users` |
| Usuário não altera o próprio papel/status/e-mail | GRANT por coluna + trigger `protect_profile_fields` + RLS |
| Gabarito nunca vai ao navegador do participante | `question_answer_keys` só é legível por editores; RPCs revelam a correta apenas após a pergunta |
| Participante não controla a partida | `lock_room_as_host` em todas as RPCs `host_*` |
| Tempo e pontos calculados no servidor | `submit_live_answer` / `solo_submit_answer` usam o relógio do Postgres |
| Sem resposta após o tempo / sem resposta dupla | Checagem de horário + `unique (participant_id, question_id)` |
| Pontuação não pode ser alterada pelo cliente | Sem INSERT/UPDATE para `authenticated` nas tabelas de jogo; só RPCs |
| Dados de outros usuários protegidos | RLS em **todas** as tabelas; nomes de terceiros só via RPCs de ranking |
| Funções internas não expostas | `REVOKE EXECUTE` das funções auxiliares |
| Uploads restritos | Policies no Storage: pasta `<uid>/`, tipos e tamanho limitados |

**Pontuação**: resposta correta = `pontos_max × (1 − (tempo_resposta / tempo_limite) / 2)` (100% instantâneo, 50% no último instante); errada ou sem resposta = 0.
**Desempate (partida)**: pontos ↓ → acertos ↓ → tempo total de resposta ↑ → ordem de entrada.
**Desempate (rankings)**: pontos ↓ → acertos ↓ → menos jogos ↑ → primeiro jogo ↑.
**Modo individual**: só a **primeira** tentativa concluída de cada quiz conta para o ranking (as demais ficam no histórico).

---

## 6. Jogo ao vivo — como a sincronização funciona

1. O apresentador cria a sala (`create_room`) → PIN de 6 dígitos único entre salas abertas e um **QR Code** no lobby (gerado no navegador por `js/utils/qrcode.js`, sem serviço externo) que abre `entrar.html?pin=…`: o participante só digita o nome.
2. Participantes entram com `join_room(pin, nome)` (a mesma chamada serve para **reconectar** sem perder pontos).
3. Todas as telas assinam *Postgres Changes* de `rooms`, `participants` e `answers` (respeitando RLS). Cada evento apenas dispara `get_room_state`, que é a **fonte única da verdade** — por isso todos veem o mesmo estado.
4. O cliente estima a diferença entre seu relógio e o do servidor só para **exibir** o cronômetro; quem decide se a resposta vale é o servidor.
5. Há 3 s de “Prepare-se” antes de liberar as respostas e 300 ms de tolerância de rede no final.
6. Quando o tempo acaba (ou todos respondem) a tela do apresentador chama `host_advance`, que é **idempotente** (recebe o estado esperado). Se a tela do apresentador cair, nenhuma resposta é aceita após o tempo e ele retoma a partida ao reabrir a página.
7. Reconexão: ressincronização ao voltar a ficar online, ao reabrir a aba, ao reinscrever o canal e a cada 8 s como rede de segurança.

---

## 7. Testes

- **Automatizados (banco)**: rode `database/tests/security_and_game_tests.sql` no SQL Editor. Ele cria usuários de teste, valida domínio, RLS, permissões, partida completa, pontuação, resposta duplicada/atrasada, modo individual, ranking, admin e usuário desativado — e termina com `ROLLBACK` (nada fica gravado). Sucesso = `=== TODOS OS TESTES PASSARAM ===` nas mensagens.
- **Manuais (front-end)**: siga o roteiro em [`docs/TESTES.md`](docs/TESTES.md) (partidas simultâneas, reconexão, responsividade).

---

## 8. Perfis de acesso

| Recurso | Participante | Apresentador | Administrador |
|---|:-:|:-:|:-:|
| Entrar em salas, jogar, ranking, histórico | ✔ | ✔ | ✔ |
| Criar/editar os próprios quizzes, publicar, duplicar | | ✔ | ✔ |
| Criar e controlar salas | | ✔ | ✔ |
| Editar quizzes de qualquer autor | | | ✔ |
| Usuários, permissões, domínios, indicadores, auditoria | | | ✔ |
| Editar/excluir usuários, quizzes de qualquer autor, partidas e resultados | | | ✔ |

---

## 9. Observações

- Imagens de capas/perguntas ficam em bucket **público** (URL não listável, mas acessível a quem tiver o link). Não use imagens com informação sensível.
- O canal de *presença* do lobby (indicador “online”) transmite apenas o nome de exibição.
- O `index.html` usa a fonte *Plus Jakarta Sans* (Google Fonts) e o `supabase-js` via CDN jsDelivr; para ambientes sem internet externa, baixe ambos e ajuste os caminhos em `css/global.css` e `js/services/supabase.js`.
