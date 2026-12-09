# Roteiro de testes manuais (front-end)

Pré-requisitos: migrations + seed aplicados, `config.js` preenchido, acesso anônimo ligado no Supabase, conta do admin criada, 1 apresentador e 2+ participantes. Use navegadores/perfis diferentes (ou janelas anônimas) para cada usuário.

## 1. Acesso
- [ ] Entrar só com o nome → abre o início com o nome digitado.
- [ ] Nome com menos de 2 letras → mensagem de erro.
- [ ] Fechar e reabrir o navegador → continua logado com o mesmo nome, pontos e histórico.
- [ ] “Sou administrador” + senha errada → “Senha incorreta”; senha certa → entra com o menu Administração.
- [ ] “Sair” de um participante por nome mostra o aviso de que o próximo acesso será um novo participante.
- [ ] Abrir `dashboard.html` sem sessão → redireciona ao login e volta à página após entrar.
- [ ] Usuário desativado pelo admin → ao abrir qualquer página, volta ao login com aviso.

## 2. Permissões
- [ ] Participante não vê “Criar quiz” nem “Administração”; acessar `editor-quiz.html` ou `administracao.html` pela URL redireciona ao início com aviso.
- [ ] Apresentador vê “Criar quiz”, não vê “Administração”; não consegue editar quiz de outro autor.
- [ ] Admin altera o papel de outro usuário; não consegue alterar o próprio.

## 3. Editor
- [ ] Criar quiz com os 3 tipos de pergunta, tempos 5–60 s, pontos 0/500/1000/2000.
- [ ] Reordenar (arrastar e setas), duplicar e excluir perguntas.
- [ ] Upload de capa e de imagem da pergunta; tipo “imagem” sem imagem mostra pendência.
- [ ] Prévia navega entre perguntas e mostra a correta.
- [ ] Salvar rascunho, recarregar a página e conferir que tudo persistiu.
- [ ] Publicar; duplicar pela biblioteca; arquivar; excluir quiz (inclusive publicado e já jogado), mantendo ou apagando os pontos dos rankings.

## 4. Partida ao vivo (repita com 2 salas simultâneas, apresentadores diferentes)
- [ ] Criar sala → PIN exibido; participantes entram por `entrar.html` e aparecem no lobby em tempo real (ponto verde = conectado).
- [ ] QR Code do lobby: escanear com o celular (sem estar logado) abre a entrada com o PIN preenchido; digitar o nome entra direto na sala.
- [ ] Clicar no QR Code amplia para projetar no telão.
- [ ] Nome duplicado na mesma sala é recusado.
- [ ] Remover participante no lobby → a tela dele informa que não está mais na sala.
- [ ] Iniciar → todos veem “Prepare-se” e depois as alternativas ao mesmo tempo.
- [ ] Contador de respostas sobe no telão; ao todos responderem, a pergunta encerra sozinha.
- [ ] Participante que não responde vê “Tempo esgotado”.
- [ ] Resultado: telão mostra distribuição e a correta; celular mostra “Correto! +pts” ou a resposta certa.
- [ ] Placar intermediário e pódio final com confete; posição do participante exibida.
- [ ] As duas salas simultâneas não interferem entre si.

## 5. Reconexão
- [ ] Participante desliga o Wi-Fi durante uma pergunta → aparece a faixa “Conexão perdida”; ao religar, a tela volta ao estado correto sem perder pontos.
- [ ] Participante recarrega a página no meio da partida → volta direto ao estado atual.
- [ ] Participante fecha a aba e entra de novo com o mesmo PIN → mantém a pontuação.
- [ ] Apresentador recarrega `apresentar.html` → retoma o controle no mesmo ponto.
- [ ] Respostas enviadas depois do tempo (ex.: rede lenta) são recusadas com aviso.

## 6. Modo individual
- [ ] Instruções → perguntas com cronômetro e barra de progresso → feedback a cada resposta.
- [ ] Recarregar durante uma pergunta não reinicia o tempo.
- [ ] Resultado com taxa de acerto e revisão (quando o quiz permite).
- [ ] Jogar novamente: segunda tentativa aparece no histórico como “fora do ranking”.

## 7. Ranking, histórico e admin
- [ ] Ranking geral/mensal/semanal/por quiz com pódio e linha “Você”.
- [ ] Histórico lista partidas ao vivo (com link para a partida) e desafios (com link de revisão).
- [ ] Admin: indicadores, usuários (busca, papel, ativar/desativar), quizzes, partidas, resultados, auditoria, domínios e fuso horário.
- [ ] Admin: Editar e Excluir em Usuários, Quizzes, Partidas, Resultados e Domínios; cada ação aparece na Auditoria.
- [ ] Admin não consegue excluir a própria conta nem mudar a própria permissão.

## 8. Responsividade e temas
- [ ] Testar em 375 px (celular), 768 px (tablet) e ≥1280 px (desktop): menu lateral vira gaveta no celular; alternativas ficam grandes e tocáveis.
- [ ] Alternar tema claro/escuro (topo e Configurações); preferência persiste ao recarregar.
