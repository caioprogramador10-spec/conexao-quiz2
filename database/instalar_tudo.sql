-- =============================================================================
-- CONEXÃO QUIZ — instalar_tudo.sql
-- Migrations 001 a 009 + configuração inicial, em um único arquivo.
-- Para um projeto NOVO: cole TUDO no SQL Editor do Supabase e clique em Run.
-- (Se você já instalou antes, rode só as migrations que ainda não rodou: 007, 008, 009.)
-- =============================================================================

-- >>>>>>>>>>>>>>>>>>>> 001_schema.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 001_schema.sql
-- Estrutura de tabelas, tipos, constraints e índices.
-- Execute as migrations em ordem (001 → 006) no SQL Editor do Supabase.
-- =============================================================================

create extension if not exists pgcrypto;

-- -----------------------------------------------------------------------------
-- Tipos enumerados
-- -----------------------------------------------------------------------------
do $$ begin
  create type public.app_role as enum ('admin', 'presenter', 'participant');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.quiz_status as enum ('draft', 'published', 'archived');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.question_type as enum ('multiple_choice', 'true_false', 'image');
exception when duplicate_object then null; end $$;

do $$ begin
  -- lobby → question → reveal → leaderboard → question ... → finished
  create type public.room_status as enum ('lobby', 'question', 'reveal', 'leaderboard', 'finished', 'cancelled');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.attempt_status as enum ('in_progress', 'completed', 'abandoned');
exception when duplicate_object then null; end $$;

-- -----------------------------------------------------------------------------
-- Domínios de e-mail autorizados
-- -----------------------------------------------------------------------------
create table if not exists public.allowed_email_domains (
  id          uuid primary key default gen_random_uuid(),
  domain      text not null,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid references auth.users(id) on delete set null,
  constraint allowed_email_domains_domain_format
    check (domain ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
);
create unique index if not exists allowed_email_domains_domain_uq
  on public.allowed_email_domains (lower(domain));

-- -----------------------------------------------------------------------------
-- Configurações gerais da plataforma (chave/valor)
-- -----------------------------------------------------------------------------
create table if not exists public.app_settings (
  key         text primary key,
  value       jsonb not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users(id) on delete set null
);

-- -----------------------------------------------------------------------------
-- Perfis (1:1 com auth.users)
-- -----------------------------------------------------------------------------
create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  email         text not null unique,
  full_name     text not null default '',
  display_name  text not null default '',
  avatar_url    text,
  role          public.app_role not null default 'participant',
  active        boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  last_seen_at  timestamptz,
  constraint profiles_display_name_len check (char_length(display_name) <= 40),
  constraint profiles_full_name_len check (char_length(full_name) <= 120)
);
create index if not exists profiles_role_idx on public.profiles (role);

-- -----------------------------------------------------------------------------
-- Quizzes
-- -----------------------------------------------------------------------------
create table if not exists public.quizzes (
  id              uuid primary key default gen_random_uuid(),
  title           text not null,
  description     text not null default '',
  cover_url       text,
  status          public.quiz_status not null default 'draft',
  allow_review    boolean not null default true,
  question_count  integer not null default 0,
  created_by      uuid not null references public.profiles(id) on delete restrict,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  published_at    timestamptz,
  constraint quizzes_title_len check (char_length(title) between 3 and 120),
  constraint quizzes_description_len check (char_length(description) <= 1000)
);
create index if not exists quizzes_status_idx on public.quizzes (status);
create index if not exists quizzes_created_by_idx on public.quizzes (created_by);

-- -----------------------------------------------------------------------------
-- Perguntas
-- -----------------------------------------------------------------------------
create table if not exists public.questions (
  id          uuid primary key default gen_random_uuid(),
  quiz_id     uuid not null references public.quizzes(id) on delete cascade,
  position    integer not null,
  type        public.question_type not null default 'multiple_choice',
  prompt      text not null,
  image_url   text,
  time_limit  integer not null default 20,
  points      integer not null default 1000,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint questions_time_limit_chk check (time_limit in (5, 10, 15, 20, 30, 45, 60)),
  constraint questions_points_chk check (points between 0 and 2000),
  constraint questions_prompt_len check (char_length(prompt) between 1 and 300),
  constraint questions_position_chk check (position >= 0),
  constraint questions_quiz_position_uq unique (quiz_id, position) deferrable initially deferred
);
create index if not exists questions_quiz_idx on public.questions (quiz_id, position);

-- -----------------------------------------------------------------------------
-- Alternativas (SEM a indicação de correta — ela fica em question_answer_keys)
-- -----------------------------------------------------------------------------
create table if not exists public.alternatives (
  id           uuid primary key default gen_random_uuid(),
  question_id  uuid not null references public.questions(id) on delete cascade,
  position     integer not null,
  text         text not null,
  constraint alternatives_text_len check (char_length(text) between 1 and 120),
  constraint alternatives_position_chk check (position between 0 and 5),
  constraint alternatives_question_position_uq unique (question_id, position) deferrable initially deferred
);
create index if not exists alternatives_question_idx on public.alternatives (question_id);

-- -----------------------------------------------------------------------------
-- Gabarito (protegido por RLS: somente editores do quiz)
-- -----------------------------------------------------------------------------
create table if not exists public.question_answer_keys (
  question_id     uuid primary key references public.questions(id) on delete cascade,
  alternative_id  uuid not null references public.alternatives(id) on delete cascade
);

-- -----------------------------------------------------------------------------
-- Salas (partidas ao vivo)
-- -----------------------------------------------------------------------------
create table if not exists public.rooms (
  id                      uuid primary key default gen_random_uuid(),
  quiz_id                 uuid not null references public.quizzes(id) on delete restrict,
  quiz_title              text not null,
  host_id                 uuid not null references public.profiles(id) on delete restrict,
  pin                     char(6) not null,
  status                  public.room_status not null default 'lobby',
  current_question_index  integer not null default -1,
  total_questions         integer not null default 0,
  question_started_at     timestamptz,
  question_ends_at        timestamptz,
  created_at              timestamptz not null default now(),
  started_at              timestamptz,
  finished_at             timestamptz,
  updated_at              timestamptz not null default now(),
  constraint rooms_pin_format check (pin ~ '^[0-9]{6}$')
);
-- PIN único apenas entre salas ainda abertas
create unique index if not exists rooms_open_pin_uq
  on public.rooms (pin) where status not in ('finished', 'cancelled');
create index if not exists rooms_host_idx on public.rooms (host_id, created_at desc);
create index if not exists rooms_quiz_idx on public.rooms (quiz_id);

-- -----------------------------------------------------------------------------
-- Participantes de uma sala
-- -----------------------------------------------------------------------------
create table if not exists public.participants (
  id                 uuid primary key default gen_random_uuid(),
  room_id            uuid not null references public.rooms(id) on delete cascade,
  user_id            uuid not null references public.profiles(id) on delete cascade,
  display_name       text not null,
  score              integer not null default 0,
  correct_count      integer not null default 0,
  total_response_ms  bigint not null default 0,
  last_points        integer not null default 0,
  last_correct       boolean,
  joined_at          timestamptz not null default now(),
  last_seen_at       timestamptz not null default now(),
  constraint participants_room_user_uq unique (room_id, user_id),
  constraint participants_display_name_len check (char_length(display_name) between 2 and 24)
);
create index if not exists participants_room_idx on public.participants (room_id);
create index if not exists participants_user_idx on public.participants (user_id);

-- -----------------------------------------------------------------------------
-- Respostas das partidas ao vivo (uma por participante por pergunta)
-- -----------------------------------------------------------------------------
create table if not exists public.answers (
  id              uuid primary key default gen_random_uuid(),
  room_id         uuid not null references public.rooms(id) on delete cascade,
  participant_id  uuid not null references public.participants(id) on delete cascade,
  question_id     uuid not null references public.questions(id) on delete cascade,
  alternative_id  uuid references public.alternatives(id) on delete set null,
  is_correct      boolean not null,
  points          integer not null default 0,
  response_ms     integer not null,
  answered_at     timestamptz not null default now(),
  constraint answers_participant_question_uq unique (participant_id, question_id)
);
create index if not exists answers_room_question_idx on public.answers (room_id, question_id);

-- -----------------------------------------------------------------------------
-- Tentativas do modo individual
-- -----------------------------------------------------------------------------
create table if not exists public.quiz_attempts (
  id                           uuid primary key default gen_random_uuid(),
  quiz_id                      uuid not null references public.quizzes(id) on delete cascade,
  quiz_title                   text not null,
  user_id                      uuid not null references public.profiles(id) on delete cascade,
  status                       public.attempt_status not null default 'in_progress',
  current_index                integer not null default 0,
  current_question_started_at  timestamptz,
  total_questions              integer not null default 0,
  score                        integer not null default 0,
  correct_count                integer not null default 0,
  total_response_ms            bigint not null default 0,
  started_at                   timestamptz not null default now(),
  finished_at                  timestamptz
);
create index if not exists quiz_attempts_user_idx on public.quiz_attempts (user_id, started_at desc);
create index if not exists quiz_attempts_quiz_idx on public.quiz_attempts (quiz_id);
-- No máximo uma tentativa em andamento por usuário/quiz
create unique index if not exists quiz_attempts_one_open_uq
  on public.quiz_attempts (user_id, quiz_id) where status = 'in_progress';

create table if not exists public.quiz_attempt_answers (
  id              uuid primary key default gen_random_uuid(),
  attempt_id      uuid not null references public.quiz_attempts(id) on delete cascade,
  question_id     uuid not null references public.questions(id) on delete cascade,
  alternative_id  uuid references public.alternatives(id) on delete set null,
  is_correct      boolean not null,
  points          integer not null default 0,
  response_ms     integer not null,
  timed_out       boolean not null default false,
  answered_at     timestamptz not null default now(),
  constraint quiz_attempt_answers_uq unique (attempt_id, question_id)
);
create index if not exists quiz_attempt_answers_attempt_idx on public.quiz_attempt_answers (attempt_id);

-- -----------------------------------------------------------------------------
-- Pontuações consolidadas (uma linha por jogo concluído) — base dos rankings
-- -----------------------------------------------------------------------------
create table if not exists public.user_scores (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles(id) on delete cascade,
  source          text not null check (source in ('live', 'solo')),
  quiz_id         uuid references public.quizzes(id) on delete set null,
  quiz_title      text not null,
  room_id         uuid references public.rooms(id) on delete set null,
  attempt_id      uuid references public.quiz_attempts(id) on delete set null,
  points          integer not null default 0,
  correct_count   integer not null default 0,
  question_count  integer not null default 0,
  final_position  integer,
  counts_for_ranking boolean not null default true,
  created_at      timestamptz not null default now(),
  constraint user_scores_room_uq unique (user_id, room_id),
  constraint user_scores_attempt_uq unique (attempt_id)
);
create index if not exists user_scores_user_idx on public.user_scores (user_id, created_at desc);
create index if not exists user_scores_created_idx on public.user_scores (created_at);
create index if not exists user_scores_quiz_idx on public.user_scores (quiz_id);

-- -----------------------------------------------------------------------------
-- Log de atividades (auditoria)
-- -----------------------------------------------------------------------------
create table if not exists public.activity_logs (
  id           bigint generated always as identity primary key,
  user_id      uuid references public.profiles(id) on delete set null,
  action       text not null,
  entity_type  text,
  entity_id    uuid,
  metadata     jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now()
);
create index if not exists activity_logs_user_idx on public.activity_logs (user_id, created_at desc);
create index if not exists activity_logs_created_idx on public.activity_logs (created_at desc);


-- >>>>>>>>>>>>>>>>>>>> 002_auth_and_helpers.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 002_auth_and_helpers.sql
-- Funções auxiliares de autorização, bloqueio de domínio no backend,
-- criação automática de perfil e proteção de campos sensíveis.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Utilitários
-- -----------------------------------------------------------------------------
create or replace function public.email_domain(p_email text)
returns text
language sql
immutable
set search_path = ''
as $$
  select lower(split_part(trim(coalesce(p_email, '')), '@', 2))
$$;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- Autorização (SECURITY DEFINER para não depender das policies de profiles
-- e evitar recursão em RLS)
-- -----------------------------------------------------------------------------
create or replace function public.current_app_role()
returns public.app_role
language sql
stable
security definer
set search_path = ''
as $$
  select p.role from public.profiles p where p.id = auth.uid() and p.active
$$;

create or replace function public.is_active_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.active)
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_app_role() = 'admin', false)
$$;

create or replace function public.is_presenter()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_app_role() in ('admin', 'presenter'), false)
$$;

-- Pode editar o quiz: admin ou apresentador autor
create or replace function public.can_edit_quiz(p_quiz_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_admin()
      or (public.is_presenter() and exists (
            select 1 from public.quizzes q where q.id = p_quiz_id and q.created_by = auth.uid()))
$$;

-- Pode ver os dados da sala: anfitrião, admin ou participante
create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_active_user() and (
       public.is_admin()
    or exists (select 1 from public.rooms r where r.id = p_room_id and r.host_id = auth.uid())
    or exists (select 1 from public.participants pa where pa.room_id = p_room_id and pa.user_id = auth.uid())
  )
$$;

-- Lança erro se o usuário não estiver autenticado/ativo
create or replace function public.assert_active_user()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Não autenticado.' using errcode = '28000';
  end if;
  if not public.is_active_user() then
    raise exception 'Usuário inativo ou sem perfil.' using errcode = '42501';
  end if;
end;
$$;

-- Registro interno de auditoria (não exposto aos clientes)
create or replace function public.log_activity(
  p_action text, p_entity_type text default null, p_entity_id uuid default null, p_metadata jsonb default '{}'::jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.activity_logs (user_id, action, entity_type, entity_id, metadata)
  values (auth.uid(), p_action, p_entity_type, p_entity_id, coalesce(p_metadata, '{}'::jsonb));
$$;

-- -----------------------------------------------------------------------------
-- Verificação de domínio (pública, usada pela tela de login apenas para UX;
-- a regra efetiva é aplicada pelo trigger em auth.users)
-- -----------------------------------------------------------------------------
create or replace function public.is_email_domain_allowed(p_email text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.allowed_email_domains d
    where d.active and lower(d.domain) = public.email_domain(p_email)
  )
$$;

-- -----------------------------------------------------------------------------
-- BACKEND: bloqueia criação/alteração de usuários fora do domínio permitido.
-- Como o trigger roda dentro do Postgres, nenhuma chamada da API de Auth
-- consegue criar conta com e-mail de outro domínio.
-- -----------------------------------------------------------------------------
create or replace function public.enforce_corporate_domain()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.email is null or not public.is_email_domain_allowed(new.email) then
    raise exception 'E-mail fora do domínio corporativo autorizado.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists enforce_corporate_domain_on_insert on auth.users;
create trigger enforce_corporate_domain_on_insert
  before insert on auth.users
  for each row execute function public.enforce_corporate_domain();

drop trigger if exists enforce_corporate_domain_on_email_change on auth.users;
create trigger enforce_corporate_domain_on_email_change
  before update of email on auth.users
  for each row when (new.email is distinct from old.email)
  execute function public.enforce_corporate_domain();

-- -----------------------------------------------------------------------------
-- Cadastro automático do perfil
-- -----------------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local text := split_part(new.email, '@', 1);
  v_name  text;
begin
  v_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
    initcap(regexp_replace(v_local, '[._-]+', ' ', 'g'))
  );
  insert into public.profiles (id, email, full_name, display_name, role)
  values (new.id, lower(new.email), left(v_name, 120), left(split_part(v_name, ' ', 1), 24), 'participant')
  on conflict (id) do nothing;

  insert into public.activity_logs (user_id, action, entity_type, entity_id)
  values (new.id, 'user.signup', 'profile', new.id);
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Mantém e-mail do perfil sincronizado
create or replace function public.handle_user_email_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;
  return new;
end;
$$;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (new.email is distinct from old.email)
  execute function public.handle_user_email_change();

-- -----------------------------------------------------------------------------
-- Proteção de campos sensíveis do perfil:
-- usuários comuns NÃO podem alterar role, active, email ou id.
-- (auth.uid() nulo = SQL Editor / service_role / triggers internos)
-- -----------------------------------------------------------------------------
create or replace function public.protect_profile_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.role is distinct from old.role
       or new.active is distinct from old.active
       or (new.email is distinct from old.email
           and new.email is distinct from (select lower(u.email) from auth.users u where u.id = new.id))
       or new.id is distinct from old.id
       or new.created_at is distinct from old.created_at then
      raise exception 'Você não tem permissão para alterar estes campos.' using errcode = '42501';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists protect_profile_fields on public.profiles;
create trigger protect_profile_fields
  before update on public.profiles
  for each row execute function public.protect_profile_fields();

-- -----------------------------------------------------------------------------
-- updated_at e contadores
-- -----------------------------------------------------------------------------
drop trigger if exists quizzes_updated_at on public.quizzes;
create trigger quizzes_updated_at before update on public.quizzes
  for each row execute function public.set_updated_at();

drop trigger if exists questions_updated_at on public.questions;
create trigger questions_updated_at before update on public.questions
  for each row execute function public.set_updated_at();

drop trigger if exists rooms_updated_at on public.rooms;
create trigger rooms_updated_at before update on public.rooms
  for each row execute function public.set_updated_at();

create or replace function public.refresh_question_count()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz uuid := coalesce(new.quiz_id, old.quiz_id);
begin
  update public.quizzes
     set question_count = (select count(*) from public.questions where quiz_id = v_quiz)
   where id = v_quiz;
  return null;
end;
$$;

drop trigger if exists questions_count_trg on public.questions;
create trigger questions_count_trg
  after insert or delete on public.questions
  for each row execute function public.refresh_question_count();

-- -----------------------------------------------------------------------------
-- Permissões de execução: funções internas não podem ser chamadas pela API
-- -----------------------------------------------------------------------------
revoke execute on function public.log_activity(text, text, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.enforce_corporate_domain() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.handle_user_email_change() from public, anon, authenticated;
revoke execute on function public.protect_profile_fields() from public, anon, authenticated;
revoke execute on function public.refresh_question_count() from public, anon, authenticated;
revoke execute on function public.assert_active_user() from public, anon;

-- Funções de checagem usadas pelas policies (somente usuários autenticados)
revoke execute on function public.current_app_role() from public, anon;
revoke execute on function public.is_active_user() from public, anon;
revoke execute on function public.is_admin() from public, anon;
revoke execute on function public.is_presenter() from public, anon;
revoke execute on function public.can_edit_quiz(uuid) from public, anon;
revoke execute on function public.is_room_member(uuid) from public, anon;
grant execute on function public.current_app_role() to authenticated;
grant execute on function public.is_active_user() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_presenter() to authenticated;
grant execute on function public.can_edit_quiz(uuid) to authenticated;
grant execute on function public.is_room_member(uuid) to authenticated;

-- A checagem de domínio pode ser chamada antes do login (somente retorna boolean)
grant execute on function public.is_email_domain_allowed(text) to anon, authenticated;


-- >>>>>>>>>>>>>>>>>>>> 003_quiz_functions.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 003_quiz_functions.sql
-- RPCs do editor de quizzes. Toda escrita em quizzes/questions/alternatives/
-- question_answer_keys passa por estas funções (não há policies de escrita
-- direta), garantindo validação e autorização no backend.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Impede edição de quizzes que estão em uma partida em andamento
-- -----------------------------------------------------------------------------
create or replace function public.assert_quiz_not_in_live_room(p_quiz_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.rooms r
              where r.quiz_id = p_quiz_id
                and r.status not in ('finished', 'cancelled')) then
    raise exception 'Este quiz está em uma partida aberta. Encerre a sala antes de editá-lo.'
      using errcode = 'P0001';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Leitura completa para o editor (inclui gabarito — somente editores)
-- -----------------------------------------------------------------------------
create or replace function public.get_quiz_for_editor(p_quiz_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para editar este quiz.' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', q.id, 'title', q.title, 'description', q.description, 'cover_url', q.cover_url,
    'status', q.status, 'allow_review', q.allow_review, 'created_by', q.created_by,
    'updated_at', q.updated_at,
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', qs.id, 'type', qs.type, 'prompt', qs.prompt, 'image_url', qs.image_url,
        'time_limit', qs.time_limit, 'points', qs.points,
        'correct_index', (select a.position from public.question_answer_keys k
                            join public.alternatives a on a.id = k.alternative_id
                           where k.question_id = qs.id),
        'alternatives', coalesce((
          select jsonb_agg(jsonb_build_object('id', a.id, 'text', a.text) order by a.position)
            from public.alternatives a where a.question_id = qs.id), '[]'::jsonb)
      ) order by qs.position)
      from public.questions qs where qs.quiz_id = q.id), '[]'::jsonb)
  ) into v_result
  from public.quizzes q where q.id = p_quiz_id;

  if v_result is null then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  return v_result;
end;
$$;

-- -----------------------------------------------------------------------------
-- Salva (cria ou atualiza) o quiz completo de forma atômica.
-- Payload:
-- { id?, title, description, cover_url, allow_review,
--   questions: [{ id?, type, prompt, image_url, time_limit, points, correct_index,
--                 alternatives: [{ id?, text }] }] }
-- -----------------------------------------------------------------------------
create or replace function public.save_quiz(p_quiz jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := auth.uid();
  v_quiz_id    uuid := nullif(p_quiz ->> 'id', '')::uuid;
  v_title      text := trim(coalesce(p_quiz ->> 'title', ''));
  v_desc       text := trim(coalesce(p_quiz ->> 'description', ''));
  v_cover      text := nullif(trim(coalesce(p_quiz ->> 'cover_url', '')), '');
  v_review     boolean := coalesce((p_quiz ->> 'allow_review')::boolean, true);
  v_questions  jsonb := coalesce(p_quiz -> 'questions', '[]'::jsonb);
  v_status     public.quiz_status;
  v_q          jsonb;
  v_q_id       uuid;
  v_q_idx      integer := 0;
  v_type       public.question_type;
  v_alts       jsonb;
  v_alt        jsonb;
  v_alt_id     uuid;
  v_alt_idx    integer;
  v_correct    integer;
  v_correct_id uuid;
  v_keep_q     uuid[] := '{}';
  v_keep_a     uuid[];
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Somente administradores e apresentadores podem criar quizzes.' using errcode = '42501';
  end if;

  -- Validações gerais
  if char_length(v_title) < 3 or char_length(v_title) > 120 then
    raise exception 'O título deve ter entre 3 e 120 caracteres.';
  end if;
  if char_length(v_desc) > 1000 then
    raise exception 'A descrição deve ter no máximo 1000 caracteres.';
  end if;
  if jsonb_typeof(v_questions) <> 'array' then
    raise exception 'Formato de perguntas inválido.';
  end if;
  if jsonb_array_length(v_questions) > 100 then
    raise exception 'Um quiz pode ter no máximo 100 perguntas.';
  end if;

  if v_quiz_id is null then
    insert into public.quizzes (title, description, cover_url, allow_review, created_by)
    values (v_title, v_desc, v_cover, v_review, v_uid)
    returning id, status into v_quiz_id, v_status;
    perform public.log_activity('quiz.create', 'quiz', v_quiz_id, jsonb_build_object('title', v_title));
  else
    if not public.can_edit_quiz(v_quiz_id) then
      raise exception 'Você não tem permissão para editar este quiz.' using errcode = '42501';
    end if;
    perform public.assert_quiz_not_in_live_room(v_quiz_id);
    update public.quizzes
       set title = v_title, description = v_desc, cover_url = v_cover, allow_review = v_review
     where id = v_quiz_id
    returning status into v_status;
    perform public.log_activity('quiz.update', 'quiz', v_quiz_id, jsonb_build_object('title', v_title));
  end if;

  -- Ids de perguntas existentes que serão mantidas
  select coalesce(array_agg((e ->> 'id')::uuid), '{}')
    into v_keep_q
    from jsonb_array_elements(v_questions) e
   where nullif(e ->> 'id', '') is not null
     and exists (select 1 from public.questions q
                  where q.id = (e ->> 'id')::uuid and q.quiz_id = v_quiz_id);

  delete from public.questions where quiz_id = v_quiz_id and not (id = any (v_keep_q));

  for v_q in select value from jsonb_array_elements(v_questions)
  loop
    v_type := coalesce(nullif(v_q ->> 'type', ''), 'multiple_choice')::public.question_type;
    v_alts := coalesce(v_q -> 'alternatives', '[]'::jsonb);
    v_correct := (v_q ->> 'correct_index')::integer;

    if char_length(trim(coalesce(v_q ->> 'prompt', ''))) < 1 then
      raise exception 'A pergunta % está sem enunciado.', v_q_idx + 1;
    end if;
    if char_length(trim(v_q ->> 'prompt')) > 300 then
      raise exception 'A pergunta % excede 300 caracteres.', v_q_idx + 1;
    end if;
    if coalesce((v_q ->> 'time_limit')::integer, 20) not in (5, 10, 15, 20, 30, 45, 60) then
      raise exception 'Tempo inválido na pergunta %.', v_q_idx + 1;
    end if;
    if coalesce((v_q ->> 'points')::integer, 1000) not between 0 and 2000 then
      raise exception 'Pontuação inválida na pergunta %.', v_q_idx + 1;
    end if;
    if v_type = 'image' and nullif(trim(coalesce(v_q ->> 'image_url', '')), '') is null then
      raise exception 'A pergunta % é do tipo imagem e precisa de uma imagem.', v_q_idx + 1;
    end if;
    if v_type = 'true_false' then
      if jsonb_array_length(v_alts) <> 2 then
        raise exception 'A pergunta % (verdadeiro ou falso) deve ter 2 alternativas.', v_q_idx + 1;
      end if;
    elsif jsonb_array_length(v_alts) not between 2 and 6 then
      raise exception 'A pergunta % deve ter entre 2 e 6 alternativas.', v_q_idx + 1;
    end if;
    if v_correct is null or v_correct < 0 or v_correct >= jsonb_array_length(v_alts) then
      raise exception 'Defina a resposta correta da pergunta %.', v_q_idx + 1;
    end if;

    v_q_id := nullif(v_q ->> 'id', '')::uuid;
    if v_q_id is not null and v_q_id = any (v_keep_q) then
      update public.questions
         set position = v_q_idx, type = v_type, prompt = trim(v_q ->> 'prompt'),
             image_url = nullif(trim(coalesce(v_q ->> 'image_url', '')), ''),
             time_limit = coalesce((v_q ->> 'time_limit')::integer, 20),
             points = coalesce((v_q ->> 'points')::integer, 1000)
       where id = v_q_id;
    else
      insert into public.questions (quiz_id, position, type, prompt, image_url, time_limit, points)
      values (v_quiz_id, v_q_idx, v_type, trim(v_q ->> 'prompt'),
              nullif(trim(coalesce(v_q ->> 'image_url', '')), ''),
              coalesce((v_q ->> 'time_limit')::integer, 20),
              coalesce((v_q ->> 'points')::integer, 1000))
      returning id into v_q_id;
    end if;

    -- Alternativas: mantém ids existentes desta pergunta, remove as demais
    select coalesce(array_agg((e ->> 'id')::uuid), '{}')
      into v_keep_a
      from jsonb_array_elements(v_alts) e
     where nullif(e ->> 'id', '') is not null
       and exists (select 1 from public.alternatives a
                    where a.id = (e ->> 'id')::uuid and a.question_id = v_q_id);

    delete from public.alternatives where question_id = v_q_id and not (id = any (v_keep_a));

    v_alt_idx := 0;
    v_correct_id := null;
    for v_alt in select value from jsonb_array_elements(v_alts)
    loop
      if char_length(trim(coalesce(v_alt ->> 'text', ''))) not between 1 and 120 then
        raise exception 'Alternativa % da pergunta % deve ter entre 1 e 120 caracteres.', v_alt_idx + 1, v_q_idx + 1;
      end if;
      v_alt_id := nullif(v_alt ->> 'id', '')::uuid;
      if v_alt_id is not null and v_alt_id = any (v_keep_a) then
        update public.alternatives set position = v_alt_idx, text = trim(v_alt ->> 'text') where id = v_alt_id;
      else
        insert into public.alternatives (question_id, position, text)
        values (v_q_id, v_alt_idx, trim(v_alt ->> 'text'))
        returning id into v_alt_id;
      end if;
      if v_alt_idx = v_correct then
        v_correct_id := v_alt_id;
      end if;
      v_alt_idx := v_alt_idx + 1;
    end loop;

    insert into public.question_answer_keys (question_id, alternative_id)
    values (v_q_id, v_correct_id)
    on conflict (question_id) do update set alternative_id = excluded.alternative_id;

    v_q_idx := v_q_idx + 1;
  end loop;

  -- Um quiz publicado não pode ficar sem perguntas
  if v_status = 'published' and v_q_idx = 0 then
    raise exception 'Um quiz publicado precisa ter ao menos uma pergunta.';
  end if;

  return v_quiz_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Publicar / arquivar / voltar para rascunho
-- -----------------------------------------------------------------------------
create or replace function public.set_quiz_status(p_quiz_id uuid, p_status public.quiz_status)
returns public.quiz_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_missing integer;
  v_count   integer;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para alterar este quiz.' using errcode = '42501';
  end if;
  perform public.assert_quiz_not_in_live_room(p_quiz_id);

  if p_status = 'published' then
    select count(*) into v_count from public.questions where quiz_id = p_quiz_id;
    if v_count = 0 then
      raise exception 'Adicione ao menos uma pergunta antes de publicar.';
    end if;
    select count(*) into v_missing
      from public.questions q
     where q.quiz_id = p_quiz_id
       and (not exists (select 1 from public.question_answer_keys k where k.question_id = q.id)
            or (select count(*) from public.alternatives a where a.question_id = q.id) < 2);
    if v_missing > 0 then
      raise exception 'Existem % pergunta(s) sem alternativas suficientes ou sem resposta correta.', v_missing;
    end if;
  end if;

  update public.quizzes
     set status = p_status,
         published_at = case when p_status = 'published' then coalesce(published_at, now()) else published_at end
   where id = p_quiz_id;

  perform public.log_activity('quiz.status.' || p_status::text, 'quiz', p_quiz_id);
  return p_status;
end;
$$;

-- -----------------------------------------------------------------------------
-- Duplicar quiz (autor/admin, ou qualquer apresentador para quizzes publicados)
-- -----------------------------------------------------------------------------
create or replace function public.duplicate_quiz(p_quiz_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_src     public.quizzes;
  v_new_id  uuid;
  v_q       public.questions;
  v_new_q   uuid;
  v_a       public.alternatives;
  v_new_a   uuid;
  v_key     uuid;
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Sem permissão para duplicar quizzes.' using errcode = '42501';
  end if;
  select * into v_src from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if not (public.can_edit_quiz(p_quiz_id) or v_src.status = 'published') then
    raise exception 'Sem permissão para duplicar este quiz.' using errcode = '42501';
  end if;

  insert into public.quizzes (title, description, cover_url, allow_review, created_by)
  values (left(v_src.title || ' (cópia)', 120), v_src.description, v_src.cover_url, v_src.allow_review, auth.uid())
  returning id into v_new_id;

  for v_q in select * from public.questions where quiz_id = p_quiz_id order by position
  loop
    insert into public.questions (quiz_id, position, type, prompt, image_url, time_limit, points)
    values (v_new_id, v_q.position, v_q.type, v_q.prompt, v_q.image_url, v_q.time_limit, v_q.points)
    returning id into v_new_q;

    select alternative_id into v_key from public.question_answer_keys where question_id = v_q.id;

    for v_a in select * from public.alternatives where question_id = v_q.id order by position
    loop
      insert into public.alternatives (question_id, position, text)
      values (v_new_q, v_a.position, v_a.text)
      returning id into v_new_a;
      if v_a.id = v_key then
        insert into public.question_answer_keys (question_id, alternative_id) values (v_new_q, v_new_a);
      end if;
    end loop;
  end loop;

  perform public.log_activity('quiz.duplicate', 'quiz', v_new_id, jsonb_build_object('source', p_quiz_id));
  return v_new_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Excluir quiz (somente se nunca foi jogado ao vivo; caso contrário, arquive)
-- -----------------------------------------------------------------------------
create or replace function public.delete_quiz(p_quiz_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para excluir este quiz.' using errcode = '42501';
  end if;
  if exists (select 1 from public.rooms where quiz_id = p_quiz_id) then
    raise exception 'Este quiz já foi usado em partidas. Arquive-o em vez de excluir.';
  end if;
  delete from public.quizzes where id = p_quiz_id;
  perform public.log_activity('quiz.delete', 'quiz', p_quiz_id);
end;
$$;

revoke execute on function public.assert_quiz_not_in_live_room(uuid) from public, anon, authenticated;
revoke execute on function public.get_quiz_for_editor(uuid) from public, anon;
revoke execute on function public.save_quiz(jsonb) from public, anon;
revoke execute on function public.set_quiz_status(uuid, public.quiz_status) from public, anon;
revoke execute on function public.duplicate_quiz(uuid) from public, anon;
revoke execute on function public.delete_quiz(uuid) from public, anon;
grant execute on function public.get_quiz_for_editor(uuid) to authenticated;
grant execute on function public.save_quiz(jsonb) to authenticated;
grant execute on function public.set_quiz_status(uuid, public.quiz_status) to authenticated;
grant execute on function public.duplicate_quiz(uuid) to authenticated;
grant execute on function public.delete_quiz(uuid) to authenticated;


-- >>>>>>>>>>>>>>>>>>>> 004_live_game_functions.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 004_live_game_functions.sql
-- Motor das partidas ao vivo. O SERVIDOR controla:
--   * o estado da sala (máquina de estados)
--   * o início/fim de cada pergunta (relógio do Postgres: now())
--   * o cálculo dos pontos
-- O navegador apenas envia "qual alternativa escolhi".
--
-- Fórmula de pontos (resposta correta):
--   pontos = round(pontos_max * (1 - (tempo_resposta / tempo_limite) / 2))
--   → resposta instantânea = 100%, no último instante = 50%. Errada = 0.
-- Desempate (ranking da partida):
--   1) maior pontuação  2) mais acertos  3) menor tempo total de resposta
--   4) quem entrou primeiro na sala
-- =============================================================================

-- Tempo de "prepare-se" antes de liberar as respostas (igual para todos)
create or replace function public.live_lead_seconds()
returns integer language sql immutable set search_path = '' as $$ select 3 $$;

-- Tolerância de rede (ms) após o fim do tempo
create or replace function public.live_grace_ms()
returns integer language sql immutable set search_path = '' as $$ select 300 $$;

create or replace function public.calc_points(p_max integer, p_response_ms integer, p_time_limit integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select greatest(0, round(p_max * (1 - (least(greatest(p_response_ms, 0), p_time_limit * 1000)::numeric
                                         / (p_time_limit * 1000)) / 2))::integer)
$$;

-- -----------------------------------------------------------------------------
-- Gera PIN de 6 dígitos único entre salas abertas
-- -----------------------------------------------------------------------------
create or replace function public.generate_room_pin()
returns char(6)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_pin   char(6);
  v_tries integer := 0;
begin
  loop
    v_pin := lpad((100000 + floor(random() * 900000))::integer::text, 6, '0');
    exit when not exists (select 1 from public.rooms
                           where pin = v_pin and status not in ('finished', 'cancelled'));
    v_tries := v_tries + 1;
    if v_tries > 50 then
      raise exception 'Não foi possível gerar um PIN. Tente novamente.';
    end if;
  end loop;
  return v_pin;
end;
$$;

-- -----------------------------------------------------------------------------
-- Busca a sala e garante que o chamador é o anfitrião (ou admin). Trava a linha.
-- -----------------------------------------------------------------------------
create or replace function public.lock_room_as_host(p_room_id uuid)
returns public.rooms
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if v_room.host_id <> auth.uid() and not public.is_admin() then
    raise exception 'Somente o apresentador pode controlar a partida.' using errcode = '42501';
  end if;
  return v_room;
end;
$$;

-- -----------------------------------------------------------------------------
-- Criar sala
-- -----------------------------------------------------------------------------
create or replace function public.create_room(p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz  public.quizzes;
  v_room  public.rooms;
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Somente apresentadores e administradores podem criar salas.' using errcode = '42501';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if v_quiz.status <> 'published' then
    raise exception 'Somente quizzes publicados podem ser usados em partidas.';
  end if;
  if v_quiz.question_count = 0 then
    raise exception 'Este quiz não possui perguntas.';
  end if;

  -- Limpeza: salas abandonadas há mais de 12h liberam seus PINs
  update public.rooms set status = 'cancelled', finished_at = now()
   where status not in ('finished', 'cancelled')
     and updated_at < now() - interval '12 hours';

  insert into public.rooms (quiz_id, quiz_title, host_id, pin, total_questions)
  values (v_quiz.id, v_quiz.title, auth.uid(), public.generate_room_pin(), v_quiz.question_count)
  returning * into v_room;

  perform public.log_activity('room.create', 'room', v_room.id, jsonb_build_object('quiz_id', v_quiz.id, 'pin', v_room.pin));
  return jsonb_build_object('id', v_room.id, 'pin', v_room.pin);
end;
$$;

-- -----------------------------------------------------------------------------
-- Entrar na sala pelo PIN (também usado para reconexão)
-- -----------------------------------------------------------------------------
create or replace function public.join_room(p_pin text, p_display_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room  public.rooms;
  v_name  text := regexp_replace(trim(coalesce(p_display_name, '')), '\s+', ' ', 'g');
  v_part  public.participants;
begin
  perform public.assert_active_user();

  if coalesce(p_pin, '') !~ '^[0-9]{6}$' then
    raise exception 'PIN inválido. Informe os 6 dígitos.';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 24 then
    raise exception 'O nome de exibição deve ter entre 2 e 24 caracteres.';
  end if;

  select * into v_room from public.rooms
   where pin = p_pin and status not in ('finished', 'cancelled')
   for share;
  if not found then
    raise exception 'Nenhuma sala aberta com este PIN.' using errcode = 'P0002';
  end if;
  if v_room.host_id = auth.uid() then
    raise exception 'Você é o apresentador desta sala.';
  end if;

  select * into v_part from public.participants where room_id = v_room.id and user_id = auth.uid();

  if exists (select 1 from public.participants
              where room_id = v_room.id and lower(display_name) = lower(v_name)
                and user_id <> auth.uid()) then
    raise exception 'Este nome já está em uso nesta sala. Escolha outro.';
  end if;

  if v_part.id is not null then
    -- Reconexão: mantém pontuação; o nome só pode mudar no lobby
    update public.participants
       set last_seen_at = now(),
           display_name = case when v_room.status = 'lobby' then v_name else display_name end
     where id = v_part.id;
  else
    if (select count(*) from public.participants where room_id = v_room.id) >= 500 then
      raise exception 'A sala atingiu o limite de participantes.';
    end if;
    insert into public.participants (room_id, user_id, display_name)
    values (v_room.id, auth.uid(), v_name);
    perform public.log_activity('room.join', 'room', v_room.id);
  end if;

  return v_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: inicia a pergunta de índice p_index
-- -----------------------------------------------------------------------------
create or replace function public.live_start_question(p_room public.rooms, p_index integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_q public.questions;
  v_start timestamptz := now() + make_interval(secs => public.live_lead_seconds());
begin
  select * into v_q from public.questions
   where quiz_id = p_room.quiz_id order by position offset p_index limit 1;
  if not found then
    raise exception 'Pergunta % não encontrada.', p_index + 1;
  end if;

  update public.participants set last_points = 0, last_correct = null where room_id = p_room.id;

  update public.rooms
     set status = 'question',
         current_question_index = p_index,
         question_started_at = v_start,
         question_ends_at = v_start + make_interval(secs => v_q.time_limit),
         started_at = coalesce(started_at, now())
   where id = p_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: encerra a pergunta atual e aplica a pontuação aos participantes
-- -----------------------------------------------------------------------------
create or replace function public.live_close_question(p_room public.rooms)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_q public.questions;
begin
  select * into v_q from public.questions
   where quiz_id = p_room.quiz_id order by position offset p_room.current_question_index limit 1;

  update public.participants p
     set score             = p.score + coalesce(a.points, 0),
         correct_count     = p.correct_count + case when coalesce(a.is_correct, false) then 1 else 0 end,
         total_response_ms = p.total_response_ms + coalesce(a.response_ms, v_q.time_limit * 1000),
         last_points       = coalesce(a.points, 0),
         last_correct      = coalesce(a.is_correct, false)
    from (select pa.id as participant_id, an.points, an.is_correct, an.response_ms
            from public.participants pa
            left join public.answers an
              on an.participant_id = pa.id and an.question_id = v_q.id
           where pa.room_id = p_room.id) a
   where p.id = a.participant_id;

  update public.rooms
     set status = 'reveal',
         question_ends_at = least(question_ends_at, now())
   where id = p_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: finaliza a partida e consolida os resultados em user_scores
-- -----------------------------------------------------------------------------
create or replace function public.live_finish(p_room public.rooms)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.rooms set status = 'finished', finished_at = now() where id = p_room.id;

  insert into public.user_scores
    (user_id, source, quiz_id, quiz_title, room_id, points, correct_count, question_count, final_position)
  select r.user_id, 'live', p_room.quiz_id, p_room.quiz_title, p_room.id, r.score, r.correct_count,
         greatest(p_room.current_question_index + 1, 0), r.pos
    from (select pa.*, row_number() over (
                   order by pa.score desc, pa.correct_count desc, pa.total_response_ms asc, pa.joined_at asc) as pos
            from public.participants pa where pa.room_id = p_room.id) r
  on conflict (user_id, room_id) do nothing;

  perform public.log_activity('room.finish', 'room', p_room.id,
    jsonb_build_object('participants', (select count(*) from public.participants where room_id = p_room.id)));
end;
$$;

-- -----------------------------------------------------------------------------
-- Iniciar partida (lobby → primeira pergunta)
-- -----------------------------------------------------------------------------
create or replace function public.host_start_game(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> 'lobby' then
    raise exception 'A partida já foi iniciada.';
  end if;
  if not exists (select 1 from public.participants where room_id = p_room_id) then
    raise exception 'Aguarde ao menos um participante entrar na sala.';
  end if;
  perform public.live_start_question(v_room, 0);
  perform public.log_activity('room.start', 'room', p_room_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- Avançar a partida. p_from garante idempotência: se o estado já mudou
-- (ex.: cronômetro e clique simultâneos), nada acontece.
--   question    → reveal       (encerra a pergunta e pontua)
--   reveal      → leaderboard
--   leaderboard → question (próxima) ou finished
-- -----------------------------------------------------------------------------
create or replace function public.host_advance(p_room_id uuid, p_from public.room_status)
returns public.room_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> p_from then
    return v_room.status;
  end if;

  if v_room.status = 'question' then
    perform public.live_close_question(v_room);
    return 'reveal';
  elsif v_room.status = 'reveal' then
    update public.rooms set status = 'leaderboard' where id = p_room_id;
    return 'leaderboard';
  elsif v_room.status = 'leaderboard' then
    if v_room.current_question_index + 1 < v_room.total_questions then
      perform public.live_start_question(v_room, v_room.current_question_index + 1);
      return 'question';
    else
      perform public.live_finish(v_room);
      return 'finished';
    end if;
  end if;

  raise exception 'Não é possível avançar a partida no estado atual (%).', v_room.status;
end;
$$;

-- -----------------------------------------------------------------------------
-- Encerrar partida a qualquer momento
-- -----------------------------------------------------------------------------
create or replace function public.host_end_game(p_room_id uuid)
returns public.room_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status in ('finished', 'cancelled') then
    return v_room.status;
  end if;
  if v_room.status = 'lobby' then
    update public.rooms set status = 'cancelled', finished_at = now() where id = p_room_id;
    perform public.log_activity('room.cancel', 'room', p_room_id);
    return 'cancelled';
  end if;
  if v_room.status = 'question' then
    perform public.live_close_question(v_room);
  end if;
  perform public.live_finish(v_room);
  return 'finished';
end;
$$;

-- -----------------------------------------------------------------------------
-- Remover participante (somente no lobby)
-- -----------------------------------------------------------------------------
create or replace function public.host_remove_participant(p_room_id uuid, p_participant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> 'lobby' then
    raise exception 'Participantes só podem ser removidos no lobby.';
  end if;
  delete from public.participants where id = p_participant_id and room_id = p_room_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Enviar resposta (participante)
-- -----------------------------------------------------------------------------
create or replace function public.submit_live_answer(p_room_id uuid, p_alternative_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room     public.rooms;
  v_part     public.participants;
  v_q        public.questions;
  v_correct  boolean;
  v_ms       integer;
  v_points   integer;
  v_now      timestamptz := clock_timestamp();
begin
  perform public.assert_active_user();

  select * into v_room from public.rooms where id = p_room_id for share;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  select * into v_part from public.participants where room_id = p_room_id and user_id = auth.uid();
  if not found then
    raise exception 'Você não está nesta sala.' using errcode = '42501';
  end if;
  if v_room.status <> 'question' then
    raise exception 'Esta pergunta não está aceitando respostas.';
  end if;
  if v_now < v_room.question_started_at then
    raise exception 'As respostas ainda não foram liberadas.';
  end if;
  if v_now > v_room.question_ends_at + public.live_grace_ms() * interval '1 millisecond' then
    raise exception 'Tempo esgotado.';
  end if;

  select * into v_q from public.questions
   where quiz_id = v_room.quiz_id order by position offset v_room.current_question_index limit 1;

  if not exists (select 1 from public.alternatives where id = p_alternative_id and question_id = v_q.id) then
    raise exception 'Alternativa inválida.';
  end if;

  v_correct := exists (select 1 from public.question_answer_keys
                        where question_id = v_q.id and alternative_id = p_alternative_id);
  v_ms := least(greatest((extract(epoch from (v_now - v_room.question_started_at)) * 1000)::integer, 0),
                v_q.time_limit * 1000);
  v_points := case when v_correct then public.calc_points(v_q.points, v_ms, v_q.time_limit) else 0 end;

  insert into public.answers (room_id, participant_id, question_id, alternative_id, is_correct, points, response_ms, answered_at)
  values (p_room_id, v_part.id, v_q.id, p_alternative_id, v_correct, v_points, v_ms, v_now)
  on conflict (participant_id, question_id) do nothing;

  if not found then
    raise exception 'Você já respondeu esta pergunta.';
  end if;

  update public.participants set last_seen_at = v_now where id = v_part.id;

  -- O resultado só é revelado no fim da pergunta (evita vazamento entre jogadores)
  return jsonb_build_object('accepted', true, 'response_ms', v_ms);
end;
$$;

-- -----------------------------------------------------------------------------
-- Estado completo da sala para o cliente (fonte única da verdade).
-- Chamado ao entrar, a cada evento realtime e na reconexão.
-- Nunca devolve o gabarito enquanto a pergunta está aberta.
-- -----------------------------------------------------------------------------
create or replace function public.get_room_state(p_room_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_room       public.rooms;
  v_is_host    boolean;
  v_part       public.participants;
  v_q          public.questions;
  v_show_q     boolean;
  v_reveal     boolean;
  v_question   jsonb := null;
  v_my_answer  jsonb := null;
  v_dist       jsonb := null;
  v_correct_id uuid := null;
  v_answers    integer := 0;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if not public.is_room_member(p_room_id) then
    raise exception 'Você não participa desta sala.' using errcode = '42501';
  end if;

  v_is_host := v_room.host_id = auth.uid() or public.is_admin();
  select * into v_part from public.participants where room_id = p_room_id and user_id = auth.uid();

  v_show_q := v_room.status in ('question', 'reveal', 'leaderboard') and v_room.current_question_index >= 0;
  v_reveal := v_room.status in ('reveal', 'leaderboard');

  if v_show_q then
    select * into v_q from public.questions
     where quiz_id = v_room.quiz_id order by position offset v_room.current_question_index limit 1;

    v_question := jsonb_build_object(
      'id', v_q.id, 'type', v_q.type, 'prompt', v_q.prompt, 'image_url', v_q.image_url,
      'time_limit', v_q.time_limit, 'points', v_q.points,
      'alternatives', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'position', a.position, 'text', a.text)
                                                  order by a.position)
                                  from public.alternatives a where a.question_id = v_q.id), '[]'::jsonb));

    select count(*) into v_answers from public.answers where room_id = p_room_id and question_id = v_q.id;

    if v_part.id is not null then
      select case when v_reveal
                  then jsonb_build_object('alternative_id', an.alternative_id, 'is_correct', an.is_correct,
                                          'points', an.points, 'response_ms', an.response_ms)
                  else jsonb_build_object('alternative_id', an.alternative_id) end
        into v_my_answer
        from public.answers an where an.participant_id = v_part.id and an.question_id = v_q.id;
    end if;

    if v_reveal then
      select alternative_id into v_correct_id from public.question_answer_keys where question_id = v_q.id;
      select coalesce(jsonb_object_agg(alternative_id, c), '{}'::jsonb) into v_dist
        from (select alternative_id, count(*) as c from public.answers
               where room_id = p_room_id and question_id = v_q.id and alternative_id is not null
               group by alternative_id) d;
    end if;
  end if;

  return jsonb_build_object(
    'server_now', clock_timestamp(),
    'is_host', v_is_host,
    'room', jsonb_build_object(
      'id', v_room.id, 'pin', v_room.pin, 'status', v_room.status, 'quiz_id', v_room.quiz_id,
      'quiz_title', v_room.quiz_title, 'current_question_index', v_room.current_question_index,
      'total_questions', v_room.total_questions,
      'question_started_at', v_room.question_started_at, 'question_ends_at', v_room.question_ends_at,
      'created_at', v_room.created_at, 'finished_at', v_room.finished_at),
    'participant_count', (select count(*) from public.participants where room_id = p_room_id),
    'answer_count', v_answers,
    'me', case when v_part.id is null then null else jsonb_build_object(
            'id', v_part.id, 'display_name', v_part.display_name,
            'score', v_part.score, 'correct_count', v_part.correct_count,
            'last_points', case when v_room.status = 'question' then 0 else v_part.last_points end,
            'last_correct', case when v_room.status = 'question' then null else v_part.last_correct end) end,
    'my_answer', v_my_answer,
    'question', v_question,
    'correct_alternative_id', v_correct_id,
    'distribution', v_dist
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Ranking da partida (com desempate)
-- -----------------------------------------------------------------------------
create or replace function public.get_room_leaderboard(p_room_id uuid, p_limit integer default 50)
returns table (
  "position" bigint, participant_id uuid, user_id uuid, display_name text, avatar_url text,
  score integer, correct_count integer, last_points integer, last_correct boolean, is_me boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_status public.room_status;
begin
  perform public.assert_active_user();
  if not public.is_room_member(p_room_id) then
    raise exception 'Você não participa desta sala.' using errcode = '42501';
  end if;
  select status into v_status from public.rooms where id = p_room_id;

  return query
  select row_number() over (order by pa.score desc, pa.correct_count desc, pa.total_response_ms asc, pa.joined_at asc),
         pa.id, pa.user_id, pa.display_name, pr.avatar_url, pa.score, pa.correct_count,
         case when v_status = 'question' then 0 else pa.last_points end,
         case when v_status = 'question' then null else pa.last_correct end,
         pa.user_id = auth.uid()
    from public.participants pa
    left join public.profiles pr on pr.id = pa.user_id
   where pa.room_id = p_room_id
   order by 1
   limit greatest(1, least(coalesce(p_limit, 50), 500));
end;
$$;

-- -----------------------------------------------------------------------------
-- Relatório da partida (por pergunta) — anfitrião ou admin, após o término
-- -----------------------------------------------------------------------------
create or replace function public.get_room_report(p_room_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_room public.rooms;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if v_room.host_id <> auth.uid() and not public.is_admin() then
    raise exception 'Somente o apresentador ou um administrador pode ver o relatório.' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'room', to_jsonb(v_room),
    'participants', (select count(*) from public.participants where room_id = p_room_id),
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'position', q.position, 'prompt', q.prompt,
        'answers', (select count(*) from public.answers a where a.room_id = p_room_id and a.question_id = q.id),
        'correct', (select count(*) from public.answers a where a.room_id = p_room_id and a.question_id = q.id and a.is_correct),
        'avg_ms',  (select round(avg(a.response_ms)) from public.answers a where a.room_id = p_room_id and a.question_id = q.id)
      ) order by q.position)
      from public.questions q
     where q.quiz_id = v_room.quiz_id
       and q.position <= greatest(v_room.current_question_index, 0)), '[]'::jsonb)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Permissões
-- -----------------------------------------------------------------------------
revoke execute on function public.generate_room_pin() from public, anon, authenticated;
revoke execute on function public.lock_room_as_host(uuid) from public, anon, authenticated;
revoke execute on function public.live_start_question(public.rooms, integer) from public, anon, authenticated;
revoke execute on function public.live_close_question(public.rooms) from public, anon, authenticated;
revoke execute on function public.live_finish(public.rooms) from public, anon, authenticated;

revoke execute on function public.create_room(uuid) from public, anon;
revoke execute on function public.join_room(text, text) from public, anon;
revoke execute on function public.host_start_game(uuid) from public, anon;
revoke execute on function public.host_advance(uuid, public.room_status) from public, anon;
revoke execute on function public.host_end_game(uuid) from public, anon;
revoke execute on function public.host_remove_participant(uuid, uuid) from public, anon;
revoke execute on function public.submit_live_answer(uuid, uuid) from public, anon;
revoke execute on function public.get_room_state(uuid) from public, anon;
revoke execute on function public.get_room_leaderboard(uuid, integer) from public, anon;
revoke execute on function public.get_room_report(uuid) from public, anon;

grant execute on function public.create_room(uuid) to authenticated;
grant execute on function public.join_room(text, text) to authenticated;
grant execute on function public.host_start_game(uuid) to authenticated;
grant execute on function public.host_advance(uuid, public.room_status) to authenticated;
grant execute on function public.host_end_game(uuid) to authenticated;
grant execute on function public.host_remove_participant(uuid, uuid) to authenticated;
grant execute on function public.submit_live_answer(uuid, uuid) to authenticated;
grant execute on function public.get_room_state(uuid) to authenticated;
grant execute on function public.get_room_leaderboard(uuid, integer) to authenticated;
grant execute on function public.get_room_report(uuid) to authenticated;


-- >>>>>>>>>>>>>>>>>>>> 005_solo_ranking_admin.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 005_solo_ranking_admin.sql
-- Modo individual (tempo e pontos calculados no servidor), rankings,
-- estatísticas pessoais e operações administrativas.
-- =============================================================================

-- Fuso horário usado para "semana" e "mês" do ranking
create or replace function public.app_timezone()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select value #>> '{}' from public.app_settings where key = 'timezone'), 'America/Sao_Paulo')
$$;

-- =============================================================================
-- MODO INDIVIDUAL
-- =============================================================================

-- Inicia (ou retoma) uma tentativa
create or replace function public.solo_start_attempt(p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz    public.quizzes;
  v_attempt public.quiz_attempts;
  v_resumed boolean := true;
begin
  perform public.assert_active_user();
  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found or v_quiz.status <> 'published' then
    raise exception 'Quiz indisponível.' using errcode = 'P0002';
  end if;
  if v_quiz.question_count = 0 then
    raise exception 'Este quiz não possui perguntas.';
  end if;

  select * into v_attempt from public.quiz_attempts
   where user_id = auth.uid() and quiz_id = p_quiz_id and status = 'in_progress';

  if v_attempt.id is null then
    v_resumed := false;
    insert into public.quiz_attempts (quiz_id, quiz_title, user_id, total_questions)
    values (v_quiz.id, v_quiz.title, auth.uid(), v_quiz.question_count)
    returning * into v_attempt;
    perform public.log_activity('solo.start', 'quiz_attempt', v_attempt.id, jsonb_build_object('quiz_id', p_quiz_id));
  end if;

  return jsonb_build_object('attempt_id', v_attempt.id, 'resumed', v_resumed,
                            'current_index', v_attempt.current_index,
                            'total_questions', v_attempt.total_questions);
end;
$$;

-- Pergunta atual da tentativa. O cronômetro começa no servidor na primeira
-- leitura e NÃO reinicia ao recarregar a página.
create or replace function public.solo_get_question(p_attempt_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_att public.quiz_attempts;
  v_q   public.questions;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;
  if v_att.status <> 'in_progress' then
    return jsonb_build_object('status', v_att.status, 'score', v_att.score);
  end if;

  select * into v_q from public.questions
   where quiz_id = v_att.quiz_id order by position offset v_att.current_index limit 1;
  if not found then
    raise exception 'O quiz foi alterado e esta tentativa não pode continuar.';
  end if;

  if v_att.current_question_started_at is null then
    update public.quiz_attempts set current_question_started_at = now()
     where id = v_att.id returning * into v_att;
  end if;

  return jsonb_build_object(
    'status', v_att.status,
    'index', v_att.current_index,
    'total', v_att.total_questions,
    'score', v_att.score,
    'server_now', clock_timestamp(),
    'started_at', v_att.current_question_started_at,
    'ends_at', v_att.current_question_started_at + make_interval(secs => v_q.time_limit),
    'question', jsonb_build_object(
      'id', v_q.id, 'type', v_q.type, 'prompt', v_q.prompt, 'image_url', v_q.image_url,
      'time_limit', v_q.time_limit, 'points', v_q.points,
      'alternatives', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'position', a.position, 'text', a.text)
                                                  order by a.position)
                                  from public.alternatives a where a.question_id = v_q.id), '[]'::jsonb)));
end;
$$;

-- Responde a pergunta atual (p_alternative_id nulo = tempo esgotado)
create or replace function public.solo_submit_answer(p_attempt_id uuid, p_alternative_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_att       public.quiz_attempts;
  v_q         public.questions;
  v_now       timestamptz := clock_timestamp();
  v_ms        integer;
  v_timeout   boolean;
  v_correct   boolean := false;
  v_points    integer := 0;
  v_key       uuid;
  v_finished  boolean := false;
  v_counts    boolean;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;
  if v_att.status <> 'in_progress' then
    raise exception 'Esta tentativa já foi concluída.';
  end if;
  if v_att.current_question_started_at is null then
    raise exception 'A pergunta ainda não foi exibida.';
  end if;

  select * into v_q from public.questions
   where quiz_id = v_att.quiz_id order by position offset v_att.current_index limit 1;
  if not found then
    raise exception 'Pergunta não encontrada.';
  end if;

  if p_alternative_id is not null
     and not exists (select 1 from public.alternatives where id = p_alternative_id and question_id = v_q.id) then
    raise exception 'Alternativa inválida.';
  end if;

  v_ms := (extract(epoch from (v_now - v_att.current_question_started_at)) * 1000)::integer;
  v_timeout := p_alternative_id is null
               or v_ms > v_q.time_limit * 1000 + public.live_grace_ms();
  v_ms := least(greatest(v_ms, 0), v_q.time_limit * 1000);

  select alternative_id into v_key from public.question_answer_keys where question_id = v_q.id;
  if not v_timeout then
    v_correct := p_alternative_id = v_key;
    v_points := case when v_correct then public.calc_points(v_q.points, v_ms, v_q.time_limit) else 0 end;
  end if;

  insert into public.quiz_attempt_answers (attempt_id, question_id, alternative_id, is_correct, points, response_ms, timed_out, answered_at)
  values (v_att.id, v_q.id, case when v_timeout then null else p_alternative_id end, v_correct, v_points, v_ms, v_timeout, v_now)
  on conflict (attempt_id, question_id) do nothing;
  if not found then
    raise exception 'Você já respondeu esta pergunta.';
  end if;

  v_finished := v_att.current_index + 1 >= v_att.total_questions;

  update public.quiz_attempts
     set score = score + v_points,
         correct_count = correct_count + case when v_correct then 1 else 0 end,
         total_response_ms = total_response_ms + v_ms,
         current_index = current_index + 1,
         current_question_started_at = null,
         status = case when v_finished then 'completed'::public.attempt_status else status end,
         finished_at = case when v_finished then v_now else null end
   where id = v_att.id
  returning * into v_att;

  if v_finished then
    -- Somente a primeira tentativa concluída de cada quiz conta para o ranking
    v_counts := not exists (select 1 from public.user_scores
                             where user_id = auth.uid() and quiz_id = v_att.quiz_id
                               and source = 'solo' and counts_for_ranking);
    insert into public.user_scores
      (user_id, source, quiz_id, quiz_title, attempt_id, points, correct_count, question_count, counts_for_ranking)
    values (auth.uid(), 'solo', v_att.quiz_id, v_att.quiz_title, v_att.id, v_att.score,
            v_att.correct_count, v_att.total_questions, v_counts);
    perform public.log_activity('solo.finish', 'quiz_attempt', v_att.id,
      jsonb_build_object('score', v_att.score, 'counts_for_ranking', v_counts));
  end if;

  return jsonb_build_object(
    'is_correct', v_correct, 'timed_out', v_timeout, 'points', v_points,
    'correct_alternative_id', v_key, 'score', v_att.score,
    'finished', v_finished, 'index', v_att.current_index, 'total', v_att.total_questions);
end;
$$;

-- Resultado e revisão (revisão somente se o quiz permitir; admin sempre)
create or replace function public.solo_get_result(p_attempt_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_att    public.quiz_attempts;
  v_allow  boolean;
  v_review jsonb := null;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id;
  if not found or (v_att.user_id <> auth.uid() and not public.is_admin()) then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;

  select allow_review into v_allow from public.quizzes where id = v_att.quiz_id;
  v_allow := coalesce(v_allow, false) or public.is_admin();

  if v_att.status = 'completed' and v_allow then
    select jsonb_agg(jsonb_build_object(
             'position', q.position, 'prompt', q.prompt, 'image_url', q.image_url, 'type', q.type,
             'chosen_alternative_id', aa.alternative_id, 'is_correct', aa.is_correct,
             'points', aa.points, 'response_ms', aa.response_ms, 'timed_out', aa.timed_out,
             'correct_alternative_id', k.alternative_id,
             'alternatives', (select jsonb_agg(jsonb_build_object('id', a.id, 'text', a.text) order by a.position)
                                from public.alternatives a where a.question_id = q.id))
           order by q.position)
      into v_review
      from public.quiz_attempt_answers aa
      join public.questions q on q.id = aa.question_id
      left join public.question_answer_keys k on k.question_id = q.id
     where aa.attempt_id = v_att.id;
  end if;

  return jsonb_build_object(
    'attempt', jsonb_build_object(
      'id', v_att.id, 'quiz_id', v_att.quiz_id, 'quiz_title', v_att.quiz_title, 'status', v_att.status,
      'score', v_att.score, 'correct_count', v_att.correct_count, 'total_questions', v_att.total_questions,
      'total_response_ms', v_att.total_response_ms, 'started_at', v_att.started_at, 'finished_at', v_att.finished_at),
    'review_allowed', v_allow,
    'review', v_review,
    'counts_for_ranking', (select counts_for_ranking from public.user_scores where attempt_id = v_att.id));
end;
$$;

-- =============================================================================
-- RANKINGS
-- p_period: 'all' | 'month' | 'week'    p_quiz_id: filtra por quiz (opcional)
-- Desempate: pontos ↓, acertos ↓, jogos ↑, primeiro jogo ↑
-- =============================================================================
create or replace function public.get_ranking(p_period text default 'all', p_quiz_id uuid default null, p_limit integer default 50)
returns table ("position" bigint, user_id uuid, display_name text, avatar_url text,
               points bigint, games bigint, correct bigint, questions bigint, accuracy numeric, is_me boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tz    text := public.app_timezone();
  v_since timestamptz;
begin
  perform public.assert_active_user();
  v_since := case lower(coalesce(p_period, 'all'))
               when 'week'  then date_trunc('week',  now() at time zone v_tz) at time zone v_tz
               when 'month' then date_trunc('month', now() at time zone v_tz) at time zone v_tz
               else '-infinity'::timestamptz end;

  return query
  with agg as (
    select s.user_id as uid,
           sum(s.points)::bigint as pts,
           count(*)::bigint as g,
           sum(s.correct_count)::bigint as c,
           sum(s.question_count)::bigint as qn,
           min(s.created_at) as first_at
      from public.user_scores s
      join public.profiles p on p.id = s.user_id and p.active
     where s.counts_for_ranking
       and s.created_at >= v_since
       and (p_quiz_id is null or s.quiz_id = p_quiz_id)
     group by s.user_id
  )
  select row_number() over (order by a.pts desc, a.c desc, a.g asc, a.first_at asc),
         a.uid, coalesce(nullif(p.display_name, ''), split_part(p.email, '@', 1)), p.avatar_url,
         a.pts, a.g, a.c, a.qn,
         case when a.qn > 0 then round(a.c * 100.0 / a.qn, 1) else 0 end,
         a.uid = auth.uid()
    from agg a
    join public.profiles p on p.id = a.uid
   order by 1
   limit greatest(1, least(coalesce(p_limit, 50), 500));
end;
$$;

-- Estatísticas pessoais para dashboard e histórico
create or replace function public.get_my_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_rank bigint;
  v_rank_month bigint;
begin
  perform public.assert_active_user();
  select r.position into v_rank from public.get_ranking('all', null, 500) r where r.user_id = v_uid;
  select r.position into v_rank_month from public.get_ranking('month', null, 500) r where r.user_id = v_uid;

  return jsonb_build_object(
    'available_quizzes', (select count(*) from public.quizzes where status = 'published'),
    'games', (select count(*) from public.user_scores where user_id = v_uid),
    'live_games', (select count(*) from public.user_scores where user_id = v_uid and source = 'live'),
    'solo_games', (select count(*) from public.user_scores where user_id = v_uid and source = 'solo'),
    'points', (select coalesce(sum(points), 0) from public.user_scores where user_id = v_uid and counts_for_ranking),
    'correct', (select coalesce(sum(correct_count), 0) from public.user_scores where user_id = v_uid),
    'questions', (select coalesce(sum(question_count), 0) from public.user_scores where user_id = v_uid),
    'podiums', (select count(*) from public.user_scores where user_id = v_uid and source = 'live' and final_position <= 3),
    'wins', (select count(*) from public.user_scores where user_id = v_uid and source = 'live' and final_position = 1),
    'rank_position', v_rank,
    'rank_month_position', v_rank_month,
    'ranked_players', (select count(distinct user_id) from public.user_scores where counts_for_ranking)
  );
end;
$$;

-- =============================================================================
-- ADMINISTRAÇÃO
-- =============================================================================
create or replace function public.admin_set_user_role(p_user_id uuid, p_role public.app_role)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem alterar permissões.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Você não pode alterar a sua própria permissão.';
  end if;
  update public.profiles set role = p_role where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity('admin.set_role', 'profile', p_user_id, jsonb_build_object('role', p_role));
end;
$$;

create or replace function public.admin_set_user_active(p_user_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem desativar usuários.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Você não pode desativar a sua própria conta.';
  end if;
  update public.profiles set active = p_active where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity(case when p_active then 'admin.activate_user' else 'admin.deactivate_user' end,
                              'profile', p_user_id);
end;
$$;

create or replace function public.admin_get_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Acesso restrito a administradores.' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'users_total', (select count(*) from public.profiles),
    'users_active', (select count(*) from public.profiles where active),
    'users_by_role', (select coalesce(jsonb_object_agg(role, c), '{}'::jsonb)
                        from (select role, count(*) c from public.profiles group by role) r),
    'new_users_30d', (select count(*) from public.profiles where created_at >= now() - interval '30 days'),
    'quizzes_by_status', (select coalesce(jsonb_object_agg(status, c), '{}'::jsonb)
                            from (select status, count(*) c from public.quizzes group by status) q),
    'rooms_total', (select count(*) from public.rooms where status = 'finished'),
    'rooms_live', (select count(*) from public.rooms where status not in ('finished', 'cancelled')),
    'games_30d', (select count(*) from public.user_scores where created_at >= now() - interval '30 days'),
    'answers_total', (select (select count(*) from public.answers) + (select count(*) from public.quiz_attempt_answers)),
    'accuracy', (select case when sum(question_count) > 0
                             then round(sum(correct_count) * 100.0 / sum(question_count), 1) else 0 end
                   from public.user_scores),
    'top_quizzes', (select coalesce(jsonb_agg(t), '[]'::jsonb) from (
                      select s.quiz_title as title, count(*) as plays,
                             round(avg(case when s.question_count > 0 then s.correct_count * 100.0 / s.question_count end), 1) as accuracy
                        from public.user_scores s
                       group by s.quiz_title order by count(*) desc limit 5) t),
    'daily_games', (select coalesce(jsonb_agg(d order by d.day), '[]'::jsonb) from (
                      select gs::date as day,
                             (select count(*) from public.user_scores s
                               where (s.created_at at time zone public.app_timezone())::date = gs::date) as games
                        from generate_series(((now() at time zone public.app_timezone())::date - 13)::timestamp,
                                             ((now() at time zone public.app_timezone())::date)::timestamp,
                                             interval '1 day') gs) d)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Permissões
-- -----------------------------------------------------------------------------
revoke execute on function public.app_timezone() from public, anon;
grant execute on function public.app_timezone() to authenticated;

revoke execute on function public.solo_start_attempt(uuid) from public, anon;
revoke execute on function public.solo_get_question(uuid) from public, anon;
revoke execute on function public.solo_submit_answer(uuid, uuid) from public, anon;
revoke execute on function public.solo_get_result(uuid) from public, anon;
revoke execute on function public.get_ranking(text, uuid, integer) from public, anon;
revoke execute on function public.get_my_stats() from public, anon;
revoke execute on function public.admin_set_user_role(uuid, public.app_role) from public, anon;
revoke execute on function public.admin_set_user_active(uuid, boolean) from public, anon;
revoke execute on function public.admin_get_overview() from public, anon;

grant execute on function public.solo_start_attempt(uuid) to authenticated;
grant execute on function public.solo_get_question(uuid) to authenticated;
grant execute on function public.solo_submit_answer(uuid, uuid) to authenticated;
grant execute on function public.solo_get_result(uuid) to authenticated;
grant execute on function public.get_ranking(text, uuid, integer) to authenticated;
grant execute on function public.get_my_stats() to authenticated;
grant execute on function public.admin_set_user_role(uuid, public.app_role) to authenticated;
grant execute on function public.admin_set_user_active(uuid, boolean) to authenticated;
grant execute on function public.admin_get_overview() to authenticated;


-- >>>>>>>>>>>>>>>>>>>> 006_rls_storage_realtime.sql
-- =============================================================================
-- QUIZ CORPORATIVO — 006_rls_storage_realtime.sql
-- Row Level Security em TODAS as tabelas expostas, privilégios mínimos,
-- buckets do Storage e publicação Realtime.
--
-- Estratégia:
--   * Leitura: policies de SELECT restritivas.
--   * Escrita: quase tudo passa por RPCs SECURITY DEFINER (validadas).
--     Os papéis anon/authenticated NÃO recebem INSERT/UPDATE/DELETE nessas
--     tabelas — mesmo que uma policy fosse criada por engano, o GRANT barra.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Habilita RLS
-- -----------------------------------------------------------------------------
alter table public.allowed_email_domains enable row level security;
alter table public.app_settings          enable row level security;
alter table public.profiles              enable row level security;
alter table public.quizzes               enable row level security;
alter table public.questions             enable row level security;
alter table public.alternatives          enable row level security;
alter table public.question_answer_keys  enable row level security;
alter table public.rooms                 enable row level security;
alter table public.participants          enable row level security;
alter table public.answers               enable row level security;
alter table public.quiz_attempts         enable row level security;
alter table public.quiz_attempt_answers  enable row level security;
alter table public.user_scores           enable row level security;
alter table public.activity_logs         enable row level security;

-- -----------------------------------------------------------------------------
-- Privilégios mínimos
-- -----------------------------------------------------------------------------
revoke all on all tables in schema public from anon;
revoke insert, update, delete, truncate, references, trigger on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;

-- Exceções de escrita direta (protegidas por RLS + triggers)
grant update (display_name, full_name, avatar_url, last_seen_at) on public.profiles to authenticated;
grant insert, update, delete on public.allowed_email_domains to authenticated; -- somente admin via RLS
grant insert, update, delete on public.app_settings to authenticated;          -- somente admin via RLS

-- -----------------------------------------------------------------------------
-- Helper: anfitrião da sala
-- -----------------------------------------------------------------------------
create or replace function public.is_room_host(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_admin()
      or exists (select 1 from public.rooms r where r.id = p_room_id and r.host_id = auth.uid())
$$;
revoke execute on function public.is_room_host(uuid) from public, anon;
grant execute on function public.is_room_host(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- allowed_email_domains — somente administradores
-- -----------------------------------------------------------------------------
drop policy if exists "domains_admin_all" on public.allowed_email_domains;
create policy "domains_admin_all" on public.allowed_email_domains
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- -----------------------------------------------------------------------------
-- app_settings — leitura para usuários ativos, escrita para admin
-- -----------------------------------------------------------------------------
drop policy if exists "settings_read" on public.app_settings;
create policy "settings_read" on public.app_settings
  for select to authenticated
  using (public.is_active_user());

drop policy if exists "settings_admin_insert" on public.app_settings;
create policy "settings_admin_insert" on public.app_settings
  for insert to authenticated with check (public.is_admin());
drop policy if exists "settings_admin_update" on public.app_settings;
create policy "settings_admin_update" on public.app_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "settings_admin_delete" on public.app_settings;
create policy "settings_admin_delete" on public.app_settings
  for delete to authenticated using (public.is_admin());

-- -----------------------------------------------------------------------------
-- profiles — cada um vê o próprio; admin vê todos.
-- Nomes de outros usuários aparecem apenas via RPCs de ranking.
-- UPDATE: só colunas liberadas pelo GRANT; role/active protegidos por trigger.
-- -----------------------------------------------------------------------------
drop policy if exists "profiles_select_self_or_admin" on public.profiles;
create policy "profiles_select_self_or_admin" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists "profiles_update_self" on public.profiles;
create policy "profiles_update_self" on public.profiles
  for update to authenticated
  using (id = auth.uid() and active)
  with check (id = auth.uid());

-- -----------------------------------------------------------------------------
-- quizzes — publicados para todos os ativos; rascunhos/arquivados só autor/admin
-- -----------------------------------------------------------------------------
drop policy if exists "quizzes_select" on public.quizzes;
create policy "quizzes_select" on public.quizzes
  for select to authenticated
  using (public.is_active_user()
         and (status = 'published' or created_by = auth.uid() or public.is_admin()));

-- -----------------------------------------------------------------------------
-- questions / alternatives / question_answer_keys — somente editores.
-- Participantes recebem perguntas apenas pelas RPCs de jogo, uma por vez,
-- e nunca recebem o gabarito antes da hora.
-- -----------------------------------------------------------------------------
drop policy if exists "questions_select_editors" on public.questions;
create policy "questions_select_editors" on public.questions
  for select to authenticated
  using (public.can_edit_quiz(quiz_id));

drop policy if exists "alternatives_select_editors" on public.alternatives;
create policy "alternatives_select_editors" on public.alternatives
  for select to authenticated
  using (exists (select 1 from public.questions q
                  where q.id = question_id and public.can_edit_quiz(q.quiz_id)));

drop policy if exists "answer_keys_select_editors" on public.question_answer_keys;
create policy "answer_keys_select_editors" on public.question_answer_keys
  for select to authenticated
  using (exists (select 1 from public.questions q
                  where q.id = question_id and public.can_edit_quiz(q.quiz_id)));

-- -----------------------------------------------------------------------------
-- rooms / participants — membros da sala (anfitrião, participantes, admin)
-- -----------------------------------------------------------------------------
drop policy if exists "rooms_select_members" on public.rooms;
create policy "rooms_select_members" on public.rooms
  for select to authenticated
  using (public.is_room_member(id));

drop policy if exists "participants_select_members" on public.participants;
create policy "participants_select_members" on public.participants
  for select to authenticated
  using (public.is_room_member(room_id));

-- -----------------------------------------------------------------------------
-- answers — a própria resposta, ou anfitrião/admin
-- -----------------------------------------------------------------------------
drop policy if exists "answers_select_own_or_host" on public.answers;
create policy "answers_select_own_or_host" on public.answers
  for select to authenticated
  using (public.is_room_host(room_id)
         or exists (select 1 from public.participants p
                     where p.id = participant_id and p.user_id = auth.uid()));

-- -----------------------------------------------------------------------------
-- quiz_attempts / quiz_attempt_answers — dono ou admin
-- -----------------------------------------------------------------------------
drop policy if exists "attempts_select_own_or_admin" on public.quiz_attempts;
create policy "attempts_select_own_or_admin" on public.quiz_attempts
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists "attempt_answers_select_own_or_admin" on public.quiz_attempt_answers;
create policy "attempt_answers_select_own_or_admin" on public.quiz_attempt_answers
  for select to authenticated
  using (public.is_admin()
         or exists (select 1 from public.quiz_attempts a where a.id = attempt_id and a.user_id = auth.uid()));

-- -----------------------------------------------------------------------------
-- user_scores — dono ou admin (rankings agregados vêm da RPC get_ranking)
-- -----------------------------------------------------------------------------
drop policy if exists "scores_select_own_or_admin" on public.user_scores;
create policy "scores_select_own_or_admin" on public.user_scores
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- -----------------------------------------------------------------------------
-- activity_logs — próprio histórico ou admin
-- -----------------------------------------------------------------------------
drop policy if exists "logs_select_own_or_admin" on public.activity_logs;
create policy "logs_select_own_or_admin" on public.activity_logs
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- =============================================================================
-- STORAGE
--   quiz-media: capas e imagens de perguntas (escrita: apresentadores/admin)
--   avatars:    fotos de perfil (escrita: o próprio usuário)
-- Arquivos são gravados em <uid>/<arquivo>. Leitura pública via URL.
-- =============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('quiz-media', 'quiz-media', true, 5242880, array['image/png', 'image/jpeg', 'image/webp', 'image/gif']),
  ('avatars',    'avatars',    true, 2097152, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "quiz_media_insert" on storage.objects;
create policy "quiz_media_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'quiz-media'
              and public.is_presenter()
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "quiz_media_select_own" on storage.objects;
create policy "quiz_media_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'quiz-media'
         and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

drop policy if exists "quiz_media_delete" on storage.objects;
create policy "quiz_media_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'quiz-media'
         and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

drop policy if exists "avatars_insert" on storage.objects;
create policy "avatars_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars'
              and public.is_active_user()
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "avatars_select_own" on storage.objects;
create policy "avatars_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "avatars_delete_own" on storage.objects;
create policy "avatars_delete_own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- =============================================================================
-- REALTIME (Postgres Changes respeita as policies de SELECT acima)
-- =============================================================================
do $$
begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'rooms') then
    alter publication supabase_realtime add table public.rooms;
  end if;
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'participants') then
    alter publication supabase_realtime add table public.participants;
  end if;
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'answers') then
    alter publication supabase_realtime add table public.answers;
  end if;
end $$;

-- DELETE de participantes (remoção no lobby) precisa da linha antiga completa
alter table public.participants replica identity full;


-- >>>>>>>>>>>>>>>>>>>> 007_acesso_por_nome.sql
-- =============================================================================
-- CONEXÃO QUIZ — 007_acesso_por_nome.sql
-- Participantes entram só com o nome (login anônimo do Supabase Auth).
-- O administrador continua sendo uma conta com e-mail + senha, criada no painel.
--
-- Execute DEPOIS das migrations 001 a 006. Pode ser executado mais de uma vez.
-- Requer: Authentication → Sign In / Providers → "Allow anonymous sign-ins" LIGADO.
-- =============================================================================

-- 1) Perfis de quem entra só com o nome não têm e-mail
alter table public.profiles alter column email drop not null;

-- 2) Domínio: contas anônimas são permitidas; contas com e-mail continuam
--    restritas aos domínios autorizados (ex.: a conta do administrador).
create or replace function public.enforce_corporate_domain()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Conta anônima (entrada só com o nome) sem e-mail: permitida
  if coalesce(new.is_anonymous, false) and new.email is null then
    return new;
  end if;
  if new.email is null or not public.is_email_domain_allowed(new.email) then
    raise exception 'E-mail fora do domínio corporativo autorizado.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

-- 3) Perfil automático: usa o nome informado na entrada
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_meta  text := regexp_replace(trim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '\s+', ' ', 'g');
  v_local text := split_part(coalesce(new.email, ''), '@', 1);
  v_name  text;
begin
  v_name := coalesce(
    nullif(v_meta, ''),
    nullif(initcap(regexp_replace(v_local, '[._-]+', ' ', 'g')), ''),
    'Participante'
  );
  if char_length(v_name) < 2 then v_name := 'Participante'; end if;
  insert into public.profiles (id, email, full_name, display_name, role)
  values (new.id, lower(new.email), left(v_name, 120), left(v_name, 40), 'participant')
  on conflict (id) do nothing;

  insert into public.activity_logs (user_id, action, entity_type, entity_id, metadata)
  values (new.id, 'user.signup', 'profile', new.id,
          jsonb_build_object('anonymous', coalesce(new.is_anonymous, false)));
  return new;
end;
$$;

-- 4) Nome obrigatório e com tamanho razoável (também vale para edições)
create or replace function public.validate_profile_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.display_name := regexp_replace(trim(coalesce(new.display_name, '')), '\s+', ' ', 'g');
  new.full_name := regexp_replace(trim(coalesce(new.full_name, '')), '\s+', ' ', 'g');
  if char_length(new.display_name) < 2 then
    raise exception 'Informe um nome com pelo menos 2 letras.' using errcode = '22023';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_profile_name on public.profiles;
create trigger validate_profile_name
  before insert or update of display_name, full_name on public.profiles
  for each row execute function public.validate_profile_name();


-- >>>>>>>>>>>>>>>>>>>> 008_admin_editar_excluir.sql
-- =============================================================================
-- CONEXÃO QUIZ — 008_admin_editar_excluir.sql
-- Funções de administrador para EDITAR e EXCLUIR usuários, quizzes, partidas,
-- resultados e domínios. Todas checam is_admin() no banco e ficam registradas
-- na auditoria. Execute DEPOIS da 007. Pode ser executado mais de uma vez.
-- =============================================================================

-- Garante que quem chama é um administrador ativo
create or replace function public.assert_admin()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem fazer isso.' using errcode = '42501';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Usuários
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_user(
  p_user_id uuid, p_display_name text, p_role public.app_role, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.profiles;
begin
  perform public.assert_admin();
  select * into v_old from public.profiles where id = p_user_id for update;
  if v_old.id is null then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  if p_user_id = auth.uid() and (p_role is distinct from v_old.role or p_active is distinct from v_old.active) then
    raise exception 'Você não pode alterar a sua própria permissão ou status.';
  end if;

  update public.profiles
     set display_name = left(coalesce(p_display_name, ''), 40),
         full_name    = left(coalesce(p_display_name, ''), 120),
         role         = coalesce(p_role, v_old.role),
         active       = coalesce(p_active, v_old.active)
   where id = p_user_id;

  perform public.log_activity('admin.update_user', 'profile', p_user_id, jsonb_build_object(
    'nome_antes', v_old.display_name, 'nome', p_display_name,
    'papel_antes', v_old.role, 'papel', coalesce(p_role, v_old.role),
    'ativo', coalesce(p_active, v_old.active)));
end;
$$;

-- Exclui o usuário e todos os dados de jogo dele. Quizzes e salas que ele criou
-- passam para o administrador que fez a exclusão (para não perder conteúdo).
create or replace function public.admin_delete_user(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_name text;
begin
  perform public.assert_admin();
  if p_user_id = auth.uid() then
    raise exception 'Você não pode excluir a sua própria conta.';
  end if;
  select display_name into v_name from public.profiles where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;

  update public.quizzes set created_by = auth.uid() where created_by = p_user_id;
  update public.rooms   set host_id    = auth.uid() where host_id    = p_user_id;

  -- Apaga a conta de acesso; o perfil e os dados de jogo saem em cascata
  delete from auth.users where id = p_user_id;
  delete from public.profiles where id = p_user_id;

  perform public.log_activity('admin.delete_user', 'profile', p_user_id, jsonb_build_object('nome', v_name));
end;
$$;

-- -----------------------------------------------------------------------------
-- Quizzes: exclusão definitiva (inclui partidas e resultados desse quiz)
-- -----------------------------------------------------------------------------
create or replace function public.admin_delete_quiz(p_quiz_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_title text;
begin
  perform public.assert_admin();
  select title into v_title from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.rooms
             where quiz_id = p_quiz_id and status not in ('lobby', 'finished', 'cancelled')) then
    raise exception 'Há uma partida deste quiz acontecendo agora. Encerre-a antes de excluir.';
  end if;

  delete from public.user_scores where quiz_id = p_quiz_id
     or room_id in (select id from public.rooms where quiz_id = p_quiz_id);
  delete from public.rooms where quiz_id = p_quiz_id;
  delete from public.quizzes where id = p_quiz_id;

  perform public.log_activity('admin.delete_quiz', 'quiz', p_quiz_id, jsonb_build_object('titulo', v_title));
end;
$$;

-- -----------------------------------------------------------------------------
-- Partidas
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_room(p_room_id uuid, p_title text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old text; v_title text := trim(coalesce(p_title, ''));
begin
  perform public.assert_admin();
  if char_length(v_title) < 2 or char_length(v_title) > 120 then
    raise exception 'O título deve ter entre 2 e 120 caracteres.' using errcode = '22023';
  end if;
  select quiz_title into v_old from public.rooms where id = p_room_id for update;
  if not found then
    raise exception 'Partida não encontrada.' using errcode = 'P0002';
  end if;
  update public.rooms set quiz_title = v_title where id = p_room_id;
  update public.user_scores set quiz_title = v_title where room_id = p_room_id;
  perform public.log_activity('admin.update_room', 'room', p_room_id,
    jsonb_build_object('titulo_antes', v_old, 'titulo', v_title));
end;
$$;

-- Exclui a partida, os participantes, as respostas e os pontos dela no ranking
create or replace function public.admin_delete_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_room public.rooms;
begin
  perform public.assert_admin();
  select * into v_room from public.rooms where id = p_room_id for update;
  if v_room.id is null then
    raise exception 'Partida não encontrada.' using errcode = 'P0002';
  end if;
  delete from public.user_scores where room_id = p_room_id;
  delete from public.rooms where id = p_room_id;
  perform public.log_activity('admin.delete_room', 'room', p_room_id,
    jsonb_build_object('titulo', v_room.quiz_title, 'pin', v_room.pin));
end;
$$;

-- -----------------------------------------------------------------------------
-- Resultados (pontuações dos rankings)
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_score(p_score_id uuid, p_points integer, p_correct integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.user_scores;
begin
  perform public.assert_admin();
  select * into v_old from public.user_scores where id = p_score_id for update;
  if v_old.id is null then
    raise exception 'Resultado não encontrado.' using errcode = 'P0002';
  end if;
  if p_points is null or p_points < 0 or p_points > 1000000 then
    raise exception 'Pontuação inválida.' using errcode = '22023';
  end if;
  if p_correct is null or p_correct < 0 or p_correct > v_old.question_count then
    raise exception 'Acertos devem ficar entre 0 e %.', v_old.question_count using errcode = '22023';
  end if;
  update public.user_scores set points = p_points, correct_count = p_correct where id = p_score_id;
  perform public.log_activity('admin.update_score', 'score', p_score_id, jsonb_build_object(
    'pontos_antes', v_old.points, 'pontos', p_points,
    'acertos_antes', v_old.correct_count, 'acertos', p_correct));
end;
$$;

create or replace function public.admin_delete_score(p_score_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.user_scores;
begin
  perform public.assert_admin();
  delete from public.user_scores where id = p_score_id returning * into v_old;
  if v_old.id is null then
    raise exception 'Resultado não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity('admin.delete_score', 'score', p_score_id, jsonb_build_object(
    'usuario', v_old.user_id, 'quiz', v_old.quiz_title, 'pontos', v_old.points));
end;
$$;

-- -----------------------------------------------------------------------------
-- Privilégios
-- -----------------------------------------------------------------------------
revoke execute on function public.assert_admin() from public, anon, authenticated;
revoke execute on function public.admin_update_user(uuid, text, public.app_role, boolean) from public, anon;
revoke execute on function public.admin_delete_user(uuid) from public, anon;
revoke execute on function public.admin_delete_quiz(uuid) from public, anon;
revoke execute on function public.admin_update_room(uuid, text) from public, anon;
revoke execute on function public.admin_delete_room(uuid) from public, anon;
revoke execute on function public.admin_update_score(uuid, integer, integer) from public, anon;
revoke execute on function public.admin_delete_score(uuid) from public, anon;
grant execute on function public.admin_update_user(uuid, text, public.app_role, boolean) to authenticated;
grant execute on function public.admin_delete_user(uuid) to authenticated;
grant execute on function public.admin_delete_quiz(uuid) to authenticated;
grant execute on function public.admin_update_room(uuid, text) to authenticated;
grant execute on function public.admin_delete_room(uuid) to authenticated;
grant execute on function public.admin_update_score(uuid, integer, integer) to authenticated;
grant execute on function public.admin_delete_score(uuid) to authenticated;


-- >>>>>>>>>>>>>>>>>>>> 009_excluir_quiz_publicado.sql
-- =============================================================================
-- CONEXÃO QUIZ — 009_excluir_quiz_publicado.sql
-- Permite excluir quizzes já publicados e já jogados (autor ou administrador).
-- A exclusão apaga o quiz, as perguntas, as partidas e as tentativas.
-- Os pontos já conquistados podem ser mantidos nos rankings (padrão) ou apagados.
-- Execute DEPOIS da 008. Pode ser executado mais de uma vez.
-- =============================================================================

drop function if exists public.delete_quiz(uuid);

create or replace function public.delete_quiz(p_quiz_id uuid, p_keep_scores boolean default true)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_title text;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para excluir este quiz.' using errcode = '42501';
  end if;
  select title into v_title from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.rooms
             where quiz_id = p_quiz_id and status in ('question', 'reveal', 'leaderboard')) then
    raise exception 'Há uma partida deste quiz acontecendo agora. Encerre-a antes de excluir.';
  end if;

  if not coalesce(p_keep_scores, true) then
    delete from public.user_scores where quiz_id = p_quiz_id
       or room_id in (select id from public.rooms where quiz_id = p_quiz_id);
  end if;
  -- Com p_keep_scores, os resultados ficam no ranking e no histórico
  -- (quiz_id/room_id/attempt_id viram nulos; o título fica guardado no resultado).
  delete from public.rooms where quiz_id = p_quiz_id;
  delete from public.quizzes where id = p_quiz_id;

  perform public.log_activity('quiz.delete', 'quiz', p_quiz_id,
    jsonb_build_object('titulo', v_title, 'manteve_pontos', coalesce(p_keep_scores, true)));
end;
$$;

revoke execute on function public.delete_quiz(uuid, boolean) from public, anon;
grant execute on function public.delete_quiz(uuid, boolean) to authenticated;

-- >>>>>>>>>>>>>>>>>>>> seed
-- =============================================================================
-- QUIZ CORPORATIVO — seed.sql
-- Configuração inicial. Execute DEPOIS das migrations 001 a 006.
-- ⚠ Troque 'empresa.com.br' pelo domínio real da sua empresa ANTES de rodar.
-- Não há dados fictícios de usuários/partidas: tudo é criado pelo uso real.
-- =============================================================================

-- 1) Domínio corporativo autorizado
insert into public.allowed_email_domains (domain)
values ('conexaorastreadores.com.br')
on conflict do nothing;

-- 2) Configurações gerais
insert into public.app_settings (key, value) values
  ('org_name', to_jsonb('Conexão Rastreadores'::text)),
  ('timezone', to_jsonb('America/Sao_Paulo'::text))
on conflict (key) do nothing;

-- 3) Primeiro administrador
-- Crie a conta em Authentication → Users → Add user (e-mail = ADMIN_EMAIL do
-- js/config/config.js, senha do administrador, "Auto Confirm User" marcado).
-- Isso cria o perfil automaticamente. Depois execute, trocando o e-mail:
--
--   update public.profiles set role = 'admin' where email = 'admin@empresa.com.br';
--
-- (No SQL Editor auth.uid() é nulo, por isso o trigger de proteção permite.)
-- A partir daí, novas permissões são dadas pela tela Administração.
