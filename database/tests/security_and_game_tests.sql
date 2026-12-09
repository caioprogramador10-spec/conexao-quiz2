-- =============================================================================
-- QUIZ CORPORATIVO — Testes automatizados de segurança e regras de jogo
--
-- Como executar: cole TODO o arquivo no SQL Editor do Supabase e rode.
-- Tudo acontece dentro de uma transação que termina em ROLLBACK:
-- nenhum dado de teste permanece no banco.
--
-- Resultado esperado: várias mensagens "OK - ..." (aba de mensagens/notices)
-- e nenhuma linha "FALHOU". Qualquer falha aborta o script com o motivo.
--
-- Cobertura: bloqueio de domínio, autoproteção de permissões, RLS de perfis,
-- gabarito, salas, respostas e pontuações; controle de partida só pelo
-- anfitrião; tempo e pontos calculados no servidor; resposta duplicada;
-- modo individual; ranking; administração; usuário desativado; role anon.
-- Duração: ~7 segundos (há pg_sleep para respeitar o "prepare-se" de 3s).
-- =============================================================================
begin;

-- ---------------------------------------------------------------------------
-- Preparação (como postgres)
-- ---------------------------------------------------------------------------
insert into public.allowed_email_domains (domain) values ('quiz-teste.com.br') on conflict do nothing;

insert into auth.users (id, email, aud, role, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@quiz-teste.com.br', 'authenticated', 'authenticated', '{"full_name":"Admin Teste"}', now(), now()),
  ('00000000-0000-0000-0000-0000000000a2', 'apresentador@quiz-teste.com.br', 'authenticated', 'authenticated', '{}', now(), now()),
  ('00000000-0000-0000-0000-0000000000a3', 'ana@quiz-teste.com.br', 'authenticated', 'authenticated', '{}', now(), now()),
  ('00000000-0000-0000-0000-0000000000a4', 'beto@quiz-teste.com.br', 'authenticated', 'authenticated', '{}', now(), now());

update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-0000000000a1';
update public.profiles set role = 'presenter' where id = '00000000-0000-0000-0000-0000000000a2';

do $$ begin
  if (select count(*) from public.profiles where email like '%@quiz-teste.com.br') <> 4 then
    raise exception 'FALHOU: perfis não foram criados automaticamente';
  end if;
  raise notice 'OK - perfis criados automaticamente pelo trigger';
end $$;

-- Domínio não autorizado é barrado NO BANCO
do $$ begin
  insert into auth.users (id, email, aud, role, created_at, updated_at)
  values (gen_random_uuid(), 'intruso@gmail.com', 'authenticated', 'authenticated', now(), now());
  raise exception 'FALHOU: e-mail de outro domínio foi aceito';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - domínio externo bloqueado (%)', sqlerrm;
end $$;

-- Entrada só com o nome (conta anônima): aceita, vira participante sem e-mail
insert into auth.users (id, email, aud, role, is_anonymous, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000000a5', null, 'authenticated', 'authenticated', true, '{"full_name":"  Carla   Lima "}', now(), now());
do $$
declare v public.profiles;
begin
  select * into v from public.profiles where id = '00000000-0000-0000-0000-0000000000a5';
  if v.id is null then raise exception 'FALHOU: perfil da conta por nome não foi criado'; end if;
  if v.display_name <> 'Carla Lima' or v.email is not null or v.role <> 'participant' then
    raise exception 'FALHOU: perfil por nome incorreto (%, %, %)', v.display_name, v.email, v.role;
  end if;
  raise notice 'OK - entrada só com o nome cria participante';
end $$;

-- Conta não anônima sem e-mail continua barrada
do $$ begin
  insert into auth.users (id, email, aud, role, is_anonymous, created_at, updated_at)
  values (gen_random_uuid(), null, 'authenticated', 'authenticated', false, now(), now());
  raise exception 'FALHOU: conta sem e-mail e não anônima foi aceita';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - conta sem e-mail e não anônima bloqueada (%)', sqlerrm;
end $$;

-- Participante por nome não se promove a admin
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a5","role":"authenticated","is_anonymous":true}', true);
do $$ begin
  update public.profiles set role = 'admin' where id = auth.uid();
  raise exception 'FALHOU: participante por nome virou admin';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - participante por nome não altera a própria permissão (%)', sqlerrm;
end $$;
do $$ begin
  update public.profiles set display_name = 'X' where id = auth.uid();
  raise exception 'FALHOU: nome de 1 letra aceito';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - nome muito curto recusado (%)', sqlerrm;
end $$;
reset role;

-- ---------------------------------------------------------------------------
-- Role anon não lê nada
-- ---------------------------------------------------------------------------
set local role anon;
do $$ begin
  perform 1 from public.quizzes limit 1;
  raise exception 'FALHOU: anon leu quizzes';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - anon sem acesso às tabelas (%)', sqlerrm;
end $$;
reset role;

-- ---------------------------------------------------------------------------
-- PARTICIPANTE (Ana): não altera a própria permissão; vê só o próprio perfil
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}', true);

do $$ begin
  update public.profiles set role = 'admin' where id = auth.uid();
  raise exception 'FALHOU: participante alterou o próprio papel';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - participante não altera o próprio papel (%)', sqlerrm;
end $$;

do $$ begin
  update public.profiles set display_name = 'Aninha' where id = auth.uid();
  if (select display_name from public.profiles where id = auth.uid()) <> 'Aninha' then
    raise exception 'FALHOU: participante não conseguiu alterar o nome';
  end if;
  if (select count(*) from public.profiles) <> 1 then
    raise exception 'FALHOU: participante enxerga perfis de outros usuários';
  end if;
  raise notice 'OK - participante edita o nome e vê apenas o próprio perfil';
end $$;

do $$ begin
  perform public.save_quiz('{"title":"Quiz pirata","questions":[]}'::jsonb);
  raise exception 'FALHOU: participante criou quiz';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - participante não cria quiz (%)', sqlerrm;
end $$;

-- ---------------------------------------------------------------------------
-- APRESENTADOR: cria, publica quiz e abre sala
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);

do $$
declare v_id uuid; v_room jsonb;
begin
  v_id := public.save_quiz('{
    "title": "Quiz de Teste",
    "description": "Gerado pelos testes",
    "questions": [
      {"type":"multiple_choice","prompt":"2 + 2 = ?","time_limit":20,"points":1000,"correct_index":1,
       "alternatives":[{"text":"3"},{"text":"4"},{"text":"5"},{"text":"22"}]},
      {"type":"true_false","prompt":"O céu é verde.","time_limit":10,"points":2000,"correct_index":1,
       "alternatives":[{"text":"Verdadeiro"},{"text":"Falso"}]}
    ]}'::jsonb);
  perform public.set_quiz_status(v_id, 'published');
  v_room := public.create_room(v_id);
  perform set_config('test.quiz_id', v_id::text, false);
  perform set_config('test.room_id', v_room ->> 'id', false);
  perform set_config('test.pin', v_room ->> 'pin', false);
  if (v_room ->> 'pin') !~ '^[0-9]{6}$' then raise exception 'FALHOU: PIN inválido'; end if;
  raise notice 'OK - quiz criado/publicado e sala aberta com PIN %', v_room ->> 'pin';
end $$;

-- Validação do backend: tempo inválido é rejeitado
do $$ begin
  perform public.save_quiz('{"title":"Tempo errado","questions":[{"type":"multiple_choice","prompt":"x","time_limit":7,"points":1000,"correct_index":0,"alternatives":[{"text":"a"},{"text":"b"}]}]}'::jsonb);
  raise exception 'FALHOU: tempo inválido aceito';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - tempo fora da lista é rejeitado (%)', sqlerrm;
end $$;

-- ---------------------------------------------------------------------------
-- PARTICIPANTES entram; não leem gabarito nem perguntas diretamente
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}', true);
do $$ begin
  perform public.join_room(current_setting('test.pin'), 'Ana');
  if exists (select 1 from public.question_answer_keys) then raise exception 'FALHOU: participante leu o gabarito'; end if;
  if exists (select 1 from public.questions) then raise exception 'FALHOU: participante leu perguntas diretamente'; end if;
  if (select count(*) from public.quizzes where id = current_setting('test.quiz_id')::uuid) <> 1 then
    raise exception 'FALHOU: participante não vê quiz publicado';
  end if;
  raise notice 'OK - participante entrou na sala e não acessa gabarito/perguntas';
end $$;

do $$ begin
  perform public.host_start_game(current_setting('test.room_id')::uuid);
  raise exception 'FALHOU: participante iniciou a partida';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - participante não controla a partida (%)', sqlerrm;
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}', true);
do $$ begin
  perform public.join_room(current_setting('test.pin'), 'ana');
  raise exception 'FALHOU: nome duplicado aceito';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - nome duplicado na sala é recusado (%)', sqlerrm;
end $$;
select public.join_room(current_setting('test.pin'), 'Beto');

-- ---------------------------------------------------------------------------
-- Partida: início, "prepare-se", respostas, pontuação no servidor
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);
select public.host_start_game(current_setting('test.room_id')::uuid);

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}', true);
do $$
declare v_state jsonb; v_alt uuid;
begin
  v_state := public.get_room_state(current_setting('test.room_id')::uuid);
  if v_state -> 'correct_alternative_id' <> 'null'::jsonb then
    raise exception 'FALHOU: gabarito exposto durante a pergunta';
  end if;
  select (a ->> 'id')::uuid into v_alt from jsonb_array_elements(v_state -> 'question' -> 'alternatives') a where a ->> 'text' = '4';
  perform set_config('test.alt_right', v_alt::text, false);
  select (a ->> 'id')::uuid into v_alt from jsonb_array_elements(v_state -> 'question' -> 'alternatives') a where a ->> 'text' = '3';
  perform set_config('test.alt_wrong', v_alt::text, false);
  -- Antes de liberar (prepare-se de 3s) a resposta é recusada
  begin
    perform public.submit_live_answer(current_setting('test.room_id')::uuid, current_setting('test.alt_right')::uuid);
    raise exception 'FALHOU: resposta aceita antes da liberação';
  exception when others then
    if sqlerrm like 'FALHOU%' then raise; end if;
    raise notice 'OK - resposta antes do tempo recusada (%)', sqlerrm;
  end;
  raise notice 'OK - gabarito oculto durante a pergunta';
end $$;

select pg_sleep(3.2);

do $$ begin
  perform public.submit_live_answer(current_setting('test.room_id')::uuid, current_setting('test.alt_right')::uuid);
  begin
    perform public.submit_live_answer(current_setting('test.room_id')::uuid, current_setting('test.alt_wrong')::uuid);
    raise exception 'FALHOU: segunda resposta aceita';
  exception when others then
    if sqlerrm like 'FALHOU%' then raise; end if;
    raise notice 'OK - resposta duplicada recusada (%)', sqlerrm;
  end;
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}', true);
select public.submit_live_answer(current_setting('test.room_id')::uuid, current_setting('test.alt_wrong')::uuid);

-- Participante não consegue gravar pontos diretamente
do $$ begin
  update public.participants set score = 999999 where user_id = auth.uid();
  raise exception 'FALHOU: participante alterou a própria pontuação';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - pontuação não pode ser alterada pelo cliente (%)', sqlerrm;
end $$;

do $$ begin
  insert into public.answers (room_id, participant_id, question_id, alternative_id, is_correct, points, response_ms)
  select room_id, id, (select id from public.questions limit 1), null, true, 1000, 0 from public.participants where user_id = auth.uid();
  raise exception 'FALHOU: participante inseriu resposta diretamente';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - inserção direta de resposta bloqueada (%)', sqlerrm;
end $$;

-- Anfitrião encerra a pergunta → servidor pontua
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);
do $$
declare v_ana integer; v_beto integer; v_state jsonb;
begin
  perform public.host_advance(current_setting('test.room_id')::uuid, 'question');
  -- chamada repetida com estado antigo é ignorada (idempotência)
  if public.host_advance(current_setting('test.room_id')::uuid, 'question') <> 'reveal' then
    raise exception 'FALHOU: avanço duplicado alterou o estado';
  end if;
  select score into v_ana from public.participants where display_name = 'Ana' and room_id = current_setting('test.room_id')::uuid;
  select score into v_beto from public.participants where display_name = 'Beto' and room_id = current_setting('test.room_id')::uuid;
  if v_ana < 500 or v_ana > 1000 then raise exception 'FALHOU: pontuação correta fora de 500..1000 (%)', v_ana; end if;
  if v_beto <> 0 then raise exception 'FALHOU: resposta errada pontuou (%)', v_beto; end if;
  v_state := public.get_room_state(current_setting('test.room_id')::uuid);
  if (v_state ->> 'correct_alternative_id') <> current_setting('test.alt_right') then
    raise exception 'FALHOU: gabarito não revelado após a pergunta';
  end if;
  raise notice 'OK - servidor pontuou: Ana=% (correta), Beto=% (errada); avanço idempotente', v_ana, v_beto;
end $$;

-- Após o fim da pergunta, resposta é recusada
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}', true);
do $$ begin
  perform public.submit_live_answer(current_setting('test.room_id')::uuid, current_setting('test.alt_right')::uuid);
  raise exception 'FALHOU: resposta aceita após encerramento';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - resposta após o encerramento recusada (%)', sqlerrm;
end $$;

-- Encerrar partida → resultados consolidados
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);
do $$ begin
  if public.host_end_game(current_setting('test.room_id')::uuid) <> 'finished' then
    raise exception 'FALHOU: partida não finalizada';
  end if;
  raise notice 'OK - partida finalizada pelo anfitrião';
end $$;

reset role;
do $$ begin
  if (select count(*) from public.user_scores where room_id = current_setting('test.room_id')::uuid) <> 2 then
    raise exception 'FALHOU: resultados não consolidados em user_scores';
  end if;
  if (select final_position from public.user_scores us join public.profiles p on p.id = us.user_id
       where p.email = 'ana@quiz-teste.com.br' and us.room_id = current_setting('test.room_id')::uuid) <> 1 then
    raise exception 'FALHOU: desempate/posição final incorreta';
  end if;
  raise notice 'OK - resultados consolidados com posição final';
end $$;
set local role authenticated;

-- Beto vê somente os próprios resultados; ranking agrega todos
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}', true);
do $$ begin
  if exists (select 1 from public.user_scores where user_id <> auth.uid()) then
    raise exception 'FALHOU: participante vê pontuação de outros';
  end if;
  if (select r.display_name from public.get_ranking('all', null, 10) r where r.position = 1) is null then
    raise exception 'FALHOU: ranking vazio';
  end if;
  raise notice 'OK - RLS em user_scores e ranking agregado funcionando';
end $$;

-- ---------------------------------------------------------------------------
-- MODO INDIVIDUAL
-- ---------------------------------------------------------------------------
do $$
declare v_att uuid; v_q jsonb; v_res jsonb; v_alt uuid; v_second jsonb;
begin
  v_att := (public.solo_start_attempt(current_setting('test.quiz_id')::uuid) ->> 'attempt_id')::uuid;
  -- Retomar devolve a mesma tentativa
  if (public.solo_start_attempt(current_setting('test.quiz_id')::uuid) ->> 'attempt_id')::uuid <> v_att then
    raise exception 'FALHOU: tentativa em andamento não foi retomada';
  end if;
  loop
    v_q := public.solo_get_question(v_att);
    exit when v_q ->> 'status' <> 'in_progress';
    select (a ->> 'id')::uuid into v_alt from jsonb_array_elements(v_q -> 'question' -> 'alternatives') a
     where a ->> 'text' in ('4', 'Falso') limit 1;
    v_res := public.solo_submit_answer(v_att, v_alt);
    if not (v_res ->> 'is_correct')::boolean then raise exception 'FALHOU: resposta correta não reconhecida'; end if;
    exit when (v_res ->> 'finished')::boolean;
  end loop;
  if (public.solo_get_result(v_att) -> 'attempt' ->> 'correct_count')::int <> 2 then
    raise exception 'FALHOU: resultado individual incorreto';
  end if;
  -- Segunda tentativa não conta para o ranking
  v_att := (public.solo_start_attempt(current_setting('test.quiz_id')::uuid) ->> 'attempt_id')::uuid;
  perform public.solo_get_question(v_att);
  perform public.solo_submit_answer(v_att, null);
  perform public.solo_get_question(v_att);
  v_second := public.solo_submit_answer(v_att, null);
  if (v_second ->> 'finished')::boolean is not true then raise exception 'FALHOU: segunda tentativa não terminou'; end if;
  if (select counts_for_ranking from public.user_scores where attempt_id = v_att) then
    raise exception 'FALHOU: segunda tentativa contou para o ranking';
  end if;
  raise notice 'OK - modo individual: retomada, pontuação, revisão e regra de ranking';
end $$;

-- ---------------------------------------------------------------------------
-- ADMINISTRAÇÃO
-- ---------------------------------------------------------------------------
do $$ begin
  perform public.admin_set_user_role(auth.uid(), 'admin');
  raise exception 'FALHOU: participante usou RPC de admin';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - RPC administrativa bloqueada para participante (%)', sqlerrm;
end $$;

do $$ begin
  insert into public.allowed_email_domains (domain) values ('hacker.com');
  raise exception 'FALHOU: participante cadastrou domínio';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - somente admin gerencia domínios (%)', sqlerrm;
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
do $$ begin
  perform public.admin_set_user_role('00000000-0000-0000-0000-0000000000a3', 'presenter');
  perform public.admin_set_user_active('00000000-0000-0000-0000-0000000000a4', false);
  if (select count(*) from public.profiles where email like '%@quiz-teste.com.br') <> 4 then
    raise exception 'FALHOU: admin não enxerga todos os perfis';
  end if;
  perform (public.admin_get_overview() ->> 'users_total');
  begin
    perform public.admin_set_user_role(auth.uid(), 'participant');
    raise exception 'FALHOU: admin rebaixou a si mesmo';
  exception when others then
    if sqlerrm like 'FALHOU%' then raise; end if;
    raise notice 'OK - admin não altera a própria permissão (%)', sqlerrm;
  end;
  raise notice 'OK - admin altera papéis, desativa usuários e vê indicadores';
end $$;

-- Editar / excluir pelo admin (migration 008)
do $$
declare v_score uuid; v_room uuid := current_setting('test.room_id')::uuid;
begin
  select id into v_score from public.user_scores where room_id = v_room limit 1;
  perform public.admin_update_score(v_score, 123, 0);
  if (select points from public.user_scores where id = v_score) <> 123 then
    raise exception 'FALHOU: admin não editou o resultado';
  end if;
  begin
    perform public.admin_update_score(v_score, -5, 0);
    raise exception 'FALHOU: pontuação negativa aceita';
  exception when others then
    if sqlerrm like 'FALHOU%' then raise; end if;
  end;
  perform public.admin_update_room(v_room, 'Partida renomeada');
  if (select quiz_title from public.rooms where id = v_room) <> 'Partida renomeada' then
    raise exception 'FALHOU: admin não renomeou a partida';
  end if;
  perform public.admin_update_user('00000000-0000-0000-0000-0000000000a5', 'Carla L.', 'presenter', true);
  if (select role from public.profiles where id = '00000000-0000-0000-0000-0000000000a5') <> 'presenter' then
    raise exception 'FALHOU: admin não editou o usuário';
  end if;
  begin
    perform public.admin_delete_user(auth.uid());
    raise exception 'FALHOU: admin excluiu a si mesmo';
  exception when others then
    if sqlerrm like 'FALHOU%' then raise; end if;
  end;
  perform public.admin_delete_score(v_score);
  perform public.admin_delete_room(v_room);
  if exists (select 1 from public.rooms where id = v_room)
     or exists (select 1 from public.user_scores where room_id = v_room) then
    raise exception 'FALHOU: partida ou pontos dela não foram excluídos';
  end if;
  perform public.admin_delete_user('00000000-0000-0000-0000-0000000000a5');
  if exists (select 1 from public.profiles where id = '00000000-0000-0000-0000-0000000000a5') then
    raise exception 'FALHOU: usuário não foi excluído';
  end if;
  raise notice 'OK - admin edita e exclui usuários, partidas e resultados (com auditoria)';
end $$;

-- Quem não é admin não usa as funções de excluir
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);
do $$ begin
  perform public.admin_delete_quiz((select id from public.quizzes limit 1));
  raise exception 'FALHOU: apresentador excluiu quiz pela função de admin';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - funções de excluir restritas ao admin (%)', sqlerrm;
end $$;
-- Autor exclui quiz já publicado e jogado, mantendo os pontos nos rankings (migration 009)
reset role;
select set_config('test.scores_before',
  (select count(*) from public.user_scores where quiz_id = current_setting('test.quiz_id')::uuid)::text, false);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);
do $$ begin
  perform public.delete_quiz(current_setting('test.quiz_id')::uuid, true);
  if exists (select 1 from public.quizzes where id = current_setting('test.quiz_id')::uuid) then
    raise exception 'FALHOU: autor não excluiu o quiz publicado';
  end if;
end $$;
reset role;
do $$
declare v_before int := current_setting('test.scores_before')::int; v_after int;
begin
  select count(*) into v_after from public.user_scores where quiz_id is null and source = 'solo';
  if v_before = 0 then raise exception 'FALHOU: quiz de teste sem resultados para conferir'; end if;
  if v_after < v_before then raise exception 'FALHOU: pontos não foram mantidos (% -> %)', v_before, v_after; end if;
  raise notice 'OK - quiz publicado e jogado excluído pelo autor, pontos mantidos nos rankings';
end $$;
set local role authenticated;

-- Usuário desativado perde acesso
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}', true);
do $$ begin
  if exists (select 1 from public.quizzes) then raise exception 'FALHOU: usuário desativado ainda lê quizzes'; end if;
  perform public.get_my_stats();
  raise exception 'FALHOU: usuário desativado chamou RPC';
exception when others then
  if sqlerrm like 'FALHOU%' then raise; end if;
  raise notice 'OK - usuário desativado sem acesso (%)', sqlerrm;
end $$;

reset role;
do $$ begin raise notice '=== TODOS OS TESTES PASSARAM ==='; end $$;

rollback;
